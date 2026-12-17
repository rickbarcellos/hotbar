"""Offline tests for gate.py, propose.py and the public release workflow. No network, no secrets, no live run.

Usage: python3 -IB Tools/Updates/test_gate.py
Reads the repository's project and .github/workflows/public-release.yml. Needs PyYAML and git.
"""

import base64
import copy
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import check_release_workflow  # noqa: E402
import gate  # noqa: E402
import propose  # noqa: E402

PBXPROJ = (ROOT / "Hotbar.xcodeproj/project.pbxproj").read_text()
WORKFLOW = (ROOT / gate.WORKFLOW).read_text()
PINS = {name: str(yaml.safe_load(WORKFLOW)["env"][name]) for name in gate.PINS}
OWNER = PINS["OWNER_ID"]
RUN_ID = "3000003"
PREFIX = "https://api.github.com/repos/rickbarcellos/hotbar/check-runs/"


def release_project(version, build):
    text = PBXPROJ
    block = gate.BLOCK.search(text, text.index("PRODUCT_BUNDLE_IDENTIFIER = app.hotbar.Hotbar;") - 2000)
    body = block.group(1)
    new = re.sub(r"MARKETING_VERSION = [^;]+;", f"MARKETING_VERSION = {version};", body)
    new = re.sub(r"CURRENT_PROJECT_VERSION = [^;]+;", f"CURRENT_PROJECT_VERSION = {build};", new)
    return text.replace(body, new, 1)


def make_source(folder, version="1.0", build="21"):
    source = Path(folder) / "source"
    (source / "Hotbar.xcodeproj").mkdir(parents=True)
    (source / ".github/workflows").mkdir(parents=True)
    (source / "Hotbar.xcodeproj/project.pbxproj").write_text(release_project(version, build))
    (source / gate.WORKFLOW).write_text(WORKFLOW)
    git = ["git", "-C", str(source), "-c", "user.name=t", "-c", "user.email=t@example.invalid"]
    subprocess.run(git[:3] + ["init", "-q"], check=True)
    subprocess.run(git + ["add", "-A"], check=True)
    subprocess.run(git + ["commit", "-q", "-m", "fixture"], check=True)
    head = subprocess.check_output(git[:3] + ["rev-parse", "HEAD"], text=True).strip()
    return source, head


def actor():
    return {"login": "rickbarcellos", "id": int(OWNER)}


def repo():
    return {"id": 1486946646, "full_name": "rickbarcellos/hotbar", "private": False}


def run(head):
    return {"id": int(RUN_ID), "run_attempt": 1, "event": "workflow_dispatch", "status": "in_progress",
            "head_branch": "main", "head_sha": head, "path": gate.WORKFLOW, "actor": actor(),
            "triggering_actor": actor(), "repository": repo(), "head_repository": repo()}


def job(name, job_id, head, status, conclusion=None, steps=None):
    names = ["Set up job", *(steps or []), "Complete job"]
    return {"id": job_id, "name": name, "run_id": int(RUN_ID), "run_attempt": 1, "head_sha": head,
            "status": status, "conclusion": conclusion, "check_run_url": PREFIX + str(job_id),
            "steps": [{"name": n, "status": "completed", "conclusion": "success"} for n in names]
            if status == "completed" else []}


def listing(head, role):
    rows = [job("revision", 11, head, "completed", "success", gate.STEPS["revision"])]
    if role == "build":
        rows.append(job("build", 12, head, "in_progress"))
    else:
        rows.append(job("build", 12, head, "completed", "success", gate.STEPS["build"]))
        rows.append(job("publish", 13, head, "in_progress"))
    return {"total_count": len(rows), "jobs": rows}


def approval(env_id, env_name, comment, user=None, state="approved"):
    return {"state": state, "comment": comment, "user": user or actor(),
            "environments": [{"id": int(env_id), "name": env_name}]}


def candidate_files(folder, p):
    out = Path(folder) / "out"
    out.mkdir()
    files = {"Hotbar.dmg": b"dmg bytes", f"Hotbar-{p['build']}.zip": b"zip bytes",
             "appcast.xml": b"<rss/>\n", "Hotbar.sig": b"A" * 86 + b"==\n"}
    for name, data in files.items():
        (out / name).write_bytes(data)
    (out / "SHA256SUMS").write_text("".join(
        f"{gate.sha(files[n])}  {n}\n" for n in ("Hotbar.dmg", f"Hotbar-{p['build']}.zip", "appcast.xml")))
    record = {"plan_sha256": gate.H(p), "version": p["version"], "build": p["build"], "previous": p["previous"],
              "app_cdhash": "c" * 40, "zip_sha256": gate.sha(files[f"Hotbar-{p['build']}.zip"]),
              "zip_length": 9, "dmg_sha256": gate.sha(files["Hotbar.dmg"]),
              "appcast_sha256": gate.sha(files["appcast.xml"]), "app_notary_sha256": "d" * 64,
              "dmg_notary_sha256": "e" * 64}
    (out / "record.json").write_bytes(gate.canonical(record))
    return out


def archive(out, extra=None):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_STORED) as package:
        for path in sorted(out.iterdir()):
            package.write(path, path.name)
        if extra:
            package.writestr(extra, b"x")
    return buffer.getvalue()


class Gate(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.source, self.head = make_source(self.folder.name)
        self.facts = gate.facts(self.source, self.head, "4")
        self.p = gate.plan(PINS, self.facts, RUN_ID)

    def tearDown(self):
        self.folder.cleanup()

    def refused(self, fn, *args):
        with self.assertRaises((gate.Refused, KeyError, ValueError, TypeError, IndexError, zipfile.BadZipFile)):
            fn(*args)

    def test_checked_in_project_is_releasable(self):
        version, build = gate.project_version(PBXPROJ)
        self.assertEqual((gate.version_ok(version), gate.build_ok(build)), (version, build))

    def test_beta_project_reads_but_is_not_releasable(self):
        self.assertEqual(gate.project_version(release_project("0.1.0", "4")), ("0.1.0", "4"))
        with tempfile.TemporaryDirectory() as folder:
            source, head = make_source(folder, "0.1.0", "4")
            self.refused(gate.facts, source, head, "4")

    def test_release_project_and_versions(self):
        self.assertEqual(gate.project_version(release_project("1.0", "21")), ("1.0", "21"))
        self.assertEqual((self.facts["version"], self.facts["build"], self.facts["previous"]), ("1.0", "21", "4"))
        for version, build in (("1.0", "20"), ("1.0", "019"), ("01.0", "21"), ("1.0-rc1", "21"), ("1", "21")):
            with tempfile.TemporaryDirectory() as folder:
                source, head = make_source(folder, version, build)
                self.refused(gate.facts, source, head, "4")
        self.refused(gate.facts, self.source, self.head, "21")
        self.refused(gate.facts, self.source, self.head, "3")

    def test_live_feed(self):
        self.assertEqual(gate.live_previous("404", b"", "1.0"), "4")
        self.refused(gate.live_previous, "404", b"", "1.1")
        self.assertEqual(gate.live_previous("200", b"<sparkle:version>21</sparkle:version>", "1.0.1"), "21")
        self.refused(gate.live_previous, "200", b"<sparkle:version>21</sparkle:version>" * 2, "1.0.1")
        self.refused(gate.live_previous, "301", b"", "1.0")
        self.refused(gate.live_previous, "200", b"", "1.0.1")

    def test_pins(self):
        for name, value in (("FEED", "https://gethotbar.app/appcast.xml"), ("KEY_SHA256", "2" * 64),
                            ("UPDATE_PUBLIC_KEY", base64.b64encode(bytes(32)).decode()), ("TEAM", "UNBOUND"),
                            ("OWNER_ID", "UNBOUND")):
            env = dict(PINS, **{name: value})
            self.refused(gate.plan, env, self.facts, RUN_ID)

    def test_release_decision_exact(self):
        good = [approval("30176318395", "release", "HB1 release " + gate.H(self.p))]
        ids = gate.identify(self.p, run(self.head), listing(self.head, "build"), "build", "12")
        self.assertEqual(ids["revision"], "11")
        gate.reviews(self.p, good)
        other = gate.plan(PINS, dict(self.facts, previous="5"), RUN_ID)
        cases = [
            [approval("30176318395", "release", "HB1 release " + gate.H(other))],
            [approval("30176318395", "release", "HB1 release " + gate.H(self.p) + " ")],
            [approval("30176318395", "release", "HB1 release " + gate.H(self.p), {"login": "x", "id": 9})],
            [approval("30176318395", "release", "HB1 release " + gate.H(self.p), state="rejected")],
            good + good,
            good + [approval("30176318395", "release", "HB1 publish " + "0" * 64)],
            [],
        ]
        two = approval("30176318395", "release", "HB1 release " + gate.H(self.p))
        two["environments"].append({"id": 2000002, "name": "other"})
        cases.append([two])
        for history in cases:
            self.refused(gate.reviews, self.p, history)

    def test_release_run_identity(self):
        base = run(self.head)
        for change in ({"run_attempt": 2}, {"event": "push"}, {"head_sha": "f" * 40}, {"head_branch": "x"},
                       {"path": ".github/workflows/other.yml"}, {"id": 3000004},
                       {"actor": {"login": "rickbarcellos", "id": 5}},
                       {"triggering_actor": {"login": "someone", "id": int(OWNER)}},
                       {"repository": dict(repo(), private=True)}):
            self.refused(gate.identify, self.p, dict(base, **change), listing(self.head, "build"), "build", "12")
        self.refused(gate.identify, self.p, base, listing(self.head, "build"), "build", "99")
        broken = listing(self.head, "build")
        broken["jobs"][0]["steps"][1]["name"] = "Something else"
        self.refused(gate.identify, self.p, base, broken, "build", "12")
        failed = listing(self.head, "build")
        failed["jobs"][0]["conclusion"] = "failure"
        self.refused(gate.identify, self.p, base, failed, "build", "12")
        extra = listing(self.head, "build")
        extra["jobs"].append(job("qa", 14, self.head, "queued"))
        extra["total_count"] += 1
        self.refused(gate.identify, self.p, base, extra, "build", "12")

    def test_marker_candidate_and_publish_decision(self):
        out = candidate_files(self.folder.name, self.p)
        raw = archive(out)
        m = gate.bind(self.p, out, "4000004", gate.sha(raw))
        self.assertEqual(gate.marker(gate.canonical(m), self.p), m)
        self.refused(gate.marker, json.dumps(m).encode(), self.p)
        self.refused(gate.marker, gate.canonical(dict(m, plan_sha256="3" * 64)), self.p)
        self.refused(gate.marker, gate.canonical(dict(m, extra="1")), self.p)
        with tempfile.TemporaryDirectory() as folder:
            gate.candidate(self.p, m, raw, Path(folder))
        for bad in (archive(out, "extra.txt"), raw.replace(b"dmg bytes", b"dmg bytez", 1)):
            with tempfile.TemporaryDirectory() as folder:
                self.refused(gate.candidate, self.p, dict(m, artifact_sha256=gate.sha(bad)), bad, Path(folder))
        tampered = Path(self.folder.name) / "tampered"
        tampered.mkdir()
        for path in out.iterdir():
            (tampered / path.name).write_bytes(path.read_bytes())
        (tampered / "appcast.xml").write_bytes(b"<rss>evil</rss>\n")
        bad = archive(tampered)
        with tempfile.TemporaryDirectory() as folder:
            self.refused(gate.candidate, self.p, dict(m, artifact_sha256=gate.sha(bad)), bad, Path(folder))
        ids = gate.identify(self.p, run(self.head), listing(self.head, "publish"), "publish", "13")
        q = gate.decision(self.p, ids["build"], m)
        good = [approval("30176318395", "release", "HB1 release " + gate.H(self.p)),
                approval("30176318395", "release", "HB1 publish " + gate.H(q))]
        gate.reviews(self.p, good, q)
        self.refused(gate.reviews, self.p, good[1:], q)
        self.refused(gate.reviews, self.p, good, gate.decision(self.p, "99", m))
        self.refused(gate.reviews, self.p, [good[0], approval("2000002", "publish", good[1]["comment"])], q)
        self.refused(gate.reviews, self.p, [good[0], good[0]], q)
        self.refused(gate.reviews, self.p, good + good[1:], q)
        early = listing(self.head, "publish")
        early["jobs"][1]["steps"] = early["jobs"][1]["steps"][:5]
        self.refused(gate.identify, self.p, run(self.head), early, "publish", "13")

    def test_propose_matches_gate(self):
        proposed = propose.plan(self.source, RUN_ID, "4")
        self.assertEqual(proposed, self.p)
        out = candidate_files(self.folder.name, self.p)
        raw = archive(out)
        m = gate.bind(self.p, out, "4000004", gate.sha(raw))
        self.assertEqual(propose.marker(self.p, "4000004", raw), m)
        self.refused(propose.marker, self.p, "4000004", archive(out, "extra.txt"))
        zip_file = Path(self.folder.name) / "candidate.zip"
        zip_file.write_bytes(raw)
        result = subprocess.run([sys.executable, "-IB", str(HERE / "propose.py"), "publish", str(self.source),
                                 RUN_ID, "4", "12", "4000004", str(zip_file)],
                                check=True, capture_output=True, text=True).stdout
        self.assertTrue(result.endswith(gate.canonical(m).decode() + "\n"
                                        + "HB1 publish " + gate.H(gate.decision(self.p, "12", m)) + "\n"))

    def test_bind_shows_the_marker(self):
        out = candidate_files(self.folder.name, self.p)
        raw = archive(out)
        m = gate.bind(self.p, out, "4000004", gate.sha(raw))
        facts = Path(self.folder.name) / "facts.json"
        facts.write_bytes(gate.canonical(self.facts))
        summary = Path(self.folder.name) / "summary"
        output = Path(self.folder.name) / "output"
        env = dict(os.environ, **PINS, GITHUB_RUN_ID=RUN_ID, GITHUB_STEP_SUMMARY=str(summary),
                   GITHUB_OUTPUT=str(output))
        done = subprocess.run([sys.executable, "-IB", str(HERE / "gate.py"), "bind", str(facts),
                               str(out / "record.json"), "4000004", gate.sha(raw)],
                              env=env, capture_output=True, text=True)
        self.assertEqual((done.returncode, done.stdout), (0, "PASS gate:bind\n"))
        self.assertEqual(output.read_text(), "marker=" + gate.canonical(m).decode() + "\n")
        self.assertIn("\n~~~json\n" + gate.canonical(m).decode() + "\n~~~\n", summary.read_text())

    def test_cli_facts_and_failure_labels(self):
        env = dict(os.environ, **PINS, GITHUB_RUN_ID=RUN_ID)
        with tempfile.TemporaryDirectory() as folder:
            live = Path(folder) / "live.xml"
            live.write_bytes(b"")
            out = Path(folder) / "facts.json"
            github_env = Path(folder) / "env"
            github_out = Path(folder) / "out"
            env.update(GITHUB_ENV=str(github_env), GITHUB_OUTPUT=str(github_out))
            cmd = [sys.executable, "-IB", str(HERE / "gate.py")]
            done = subprocess.run(cmd + ["facts", str(self.source), self.head, str(out), "live", "404", str(live)],
                                  env=env, capture_output=True, text=True)
            self.assertEqual((done.returncode, done.stdout), (0, "PASS gate:facts\n"))
            self.assertEqual(github_env.read_text(), "VERSION=1.0\nBUILD=21\nPREVIOUS=4\n")
            self.assertEqual(github_out.read_text(), "previous=4\n")
            self.assertEqual(json.loads(out.read_bytes()), self.facts)
            shown = subprocess.run(cmd + ["plan", str(out)], env=env, capture_output=True, text=True, check=True)
            self.assertEqual(shown.stdout.strip().encode(), gate.canonical(self.p))
            again = subprocess.run(cmd + ["facts", str(self.source), self.head, str(out), "live", "302", str(live)],
                                   env=env, capture_output=True, text=True)
            self.assertEqual((again.returncode, again.stdout), (1, "FAIL gate:live feed status\n"))
            unbound = subprocess.run(cmd + ["plan", str(out)], env=dict(env, OWNER_ID="UNBOUND"),
                                     capture_output=True, text=True)
            self.assertEqual((unbound.returncode, unbound.stdout), (1, "FAIL gate:identifier\n"))

    def test_unbound_pins_cannot_plan(self):
        env = {k: "UNBOUND" for k in PINS}
        env.update(FEED=gate.FEED, RELEASE_ENVIRONMENT_ID="30176318395",
                   SPARKLE_SHA256=PINS["SPARKLE_SHA256"], SIGN_UPDATE_SHA256=PINS["SIGN_UPDATE_SHA256"])
        self.refused(gate.plan, env, self.facts, RUN_ID)

    def test_hash_is_trial_canonical_form(self):
        self.assertEqual(gate.canonical({"b": [1, "x"], "a": None}), b'{"a":null,"b":[1,"x"]}')
        self.assertEqual(gate.H({}), hashlib.sha256(b"{}").hexdigest())
        self.assertNotEqual(gate.H(self.p), gate.H(copy.deepcopy(dict(self.p, build="22"))))



class Workflow(unittest.TestCase):
    def verdict(self, text):
        import contextlib
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "workflow.yml"
            path.write_text(text)
            with contextlib.redirect_stdout(io.StringIO()):
                return check_release_workflow.guarded(path, HERE / "gate.py")

    def test_bound_workflow_passes_and_mutations_fail(self):
        draft = WORKFLOW
        self.assertEqual(self.verdict(draft), 0)
        expression = "$" + "{{"
        other_key = base64.b64encode(bytes(range(1, 33))).decode()
        mutations = [
            draft.replace("    if: github.event_name", "    if: false && github.event_name", 1),
            draft.replace("  TEAM: '4GZLSRFBZ9'", "  TEAM: UNBOUND", 1),
            draft.replace("github.actor_id == '223900509'", "github.actor_id == '223900510'", 1),
            draft.replace(PINS["UPDATE_PUBLIC_KEY"], other_key, 1),
            draft.replace(PINS["UPDATE_PUBLIC_KEY"], other_key, 1).replace(
                PINS["KEY_SHA256"], hashlib.sha256(base64.b64decode(other_key)).hexdigest(), 1),
            draft.replace(PINS["LEAF_SHA256"], "1" * 64, 1),
            draft.replace(PINS["SIGN_UPDATE_SHA256"], "2" * 64, 1),
            draft.replace('"$root/image-copy/Hotbar.app" release\n', '"$root/image-copy/Hotbar.app"\n', 1),
            draft.replace("updates.gethotbar.app/appcast.xml", "127.0.0.1:41738/appcast.xml", 1),
            draft.replace("HOTBAR_UPDATE_KEY: " + expression + " secrets.HOTBAR_UPDATE_KEY }}",
                          "HOTBAR_TEST_SEED: " + expression + " secrets.HOTBAR_TEST_SEED }}"),
            draft.replace("cf430e030ddbb5b0abf93d22962f4752f3646cd9", "v4"),
            draft.replace('gate.py" release "$root/facts.json"',
                          'gate.py" release "' + expression + ' github.event.inputs.facts }}"', 1),
            draft.replace("    - name: Retire Apple access\n      if: always()", "    - name: Retire Apple access", 1),
            draft.replace("  workflow_dispatch: {}", "  workflow_dispatch: {}\n  push:\n    branches: [main]"),
            draft.replace("    needs: [revision, build]\n    environment: release\n",
                          "    needs: [revision, build]\n", 1),
            draft.replace("    needs: [revision, build]\n    environment: release\n",
                          "    needs: [revision, build]\n    environment: publish\n", 1),
            draft.replace("      contents: write", "      contents: write\n      id-token: write"),
        ]
        for text in mutations:
            self.assertNotEqual(text, draft)
            self.assertEqual(self.verdict(text), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
