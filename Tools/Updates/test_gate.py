"""Offline tests for gate.py and the public release workflow. No network, no secrets, no live run.

Usage: python3 -IB Tools/Updates/test_gate.py
Reads the repository's project and .github/workflows/public-release.yml. Needs PyYAML and git.
"""

import base64
import contextlib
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
from unittest import mock

import yaml

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import check_release_workflow  # noqa: E402
import gate  # noqa: E402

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


def approval(env_name, comment="", user=None, state="approved"):
    return {"state": state, "comment": comment, "user": user or actor(),
            "environments": [{"id": 2000002, "name": env_name}]}


def environment(name, reviewers=()):
    rules = [{"id": 1, "type": "required_reviewers", "prevent_self_review": False,
              "reviewers": [{"type": "User", "reviewer": user} for user in reviewers]}] if reviewers else []
    return {"id": int(PINS["RELEASE_ENVIRONMENT_ID"]) if name == "release" else 2000002, "name": name,
            "can_admins_bypass": False, "protection_rules": [*rules, {"id": 2, "type": "branch_policy"}],
            "deployment_branch_policy": {"protected_branches": False, "custom_branch_policies": True}}


def policies(*names):
    return {"total_count": len(names), "branch_policies": [{"id": 1, "name": n, "type": "branch"} for n in names]}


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

    def test_publish_needs_one_plain_owner_approval(self):
        good = approval("publish")
        gate.reviews(self.p, [good])
        gate.reviews(self.p, [approval("publish", "looks good")])
        gate.reviews(self.p, [good, approval("release")])
        both = approval("publish")
        both["environments"].append({"id": 5, "name": "other"})
        for history in ([], [approval("release")], [good, good], [approval("other")], [good, approval("other")], [both],
                        [approval("publish", user={"login": "x", "id": 9})],
                        [approval("publish", user={"login": "rickbarcellos", "id": 9})],
                        [approval("publish", state="rejected")], [good, approval("release", state="rejected")]):
            self.refused(gate.reviews, self.p, history)

    def test_environment_settings(self):
        live = {"release": environment("release"), "publish": environment("publish", [actor()])}
        main = {"release": policies("main"), "publish": policies("main")}
        gate.settings(self.p, live, main)
        gate.settings(self.p, dict(live, release=environment("release", [actor()])), main)
        unprotected = {"id": 2000002, "name": "publish", "can_admins_bypass": True, "protection_rules": [],
                       "deployment_branch_policy": None}
        self_review = environment("publish", [actor()])
        self_review["protection_rules"][0]["prevent_self_review"] = True
        for publish in (unprotected, environment("publish"), self_review,
                        environment("publish", [{"login": "x", "id": 9}]),
                        environment("publish", [actor(), {"login": "x", "id": 9}]),
                        dict(live["publish"], can_admins_bypass=True),
                        dict(live["publish"], deployment_branch_policy=None)):
            self.refused(gate.settings, self.p, dict(live, publish=publish), main)
        for release in (dict(live["release"], can_admins_bypass=True), dict(live["release"], id=7),
                        dict(live["release"], deployment_branch_policy=None)):
            self.refused(gate.settings, self.p, dict(live, release=release), main)
        for name in ("release", "publish"):
            for rows in (policies(), policies("main", "x"), policies("*")):
                self.refused(gate.settings, self.p, live, dict(main, **{name: rows}))

    def test_release_run_identity(self):
        base = run(self.head)
        gate.identify(self.p, base, listing(self.head, "build"), "build", "12")
        gate.identify(self.p, base, listing(self.head, "publish"), "publish", "13")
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
        early = listing(self.head, "publish")
        early["jobs"][1]["steps"] = early["jobs"][1]["steps"][:5]
        self.refused(gate.identify, self.p, base, early, "publish", "13")

    def test_marker_and_candidate(self):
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
        self.assertIn(m["dmg_sha256"], summary.read_text())

    def test_cli_reads_the_live_run_and_settings(self):
        facts = Path(self.folder.name) / "facts.json"
        facts.write_bytes(gate.canonical(self.facts))
        runs, rows = f"/repos/{gate.REPO}/actions/runs/{RUN_ID}", "/jobs?filter=all&per_page=100"
        environments = f"/repos/{gate.REPO}/environments/"
        served = {runs: run(self.head), environments + "release": environment("release"),
                  environments + "publish": environment("publish", [actor()]),
                  environments + "release/deployment-branch-policies": policies("main"),
                  environments + "publish/deployment-branch-policies": policies("main")}

        def verdict(command, check, **changed):
            answers = dict(served, **{runs + rows: listing(self.head, "build" if command == "run" else "publish"),
                                      runs + "/approvals": changed.get("approvals", [])})
            env = dict(PINS, GITHUB_RUN_ID=RUN_ID, CURRENT_CHECK=check)
            out = io.StringIO()
            with mock.patch.object(gate, "api", answers.__getitem__), mock.patch.dict(os.environ, env), \
                    contextlib.redirect_stdout(out):
                code = gate.main(["gate.py", command, str(facts)])
            return code, out.getvalue()

        self.assertEqual(verdict("settings", ""), (0, "PASS gate:settings\n"))
        self.assertEqual(verdict("run", "12"), (0, "PASS gate:run\n"))
        self.assertEqual(verdict("publish", "13", approvals=[approval("publish")]), (0, "PASS gate:publish\n"))
        self.assertEqual(verdict("publish", "13"), (1, "FAIL gate:one owner publish approval\n"))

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
            draft.replace('gate.py" run "$root/facts.json"',
                          'gate.py" run "' + expression + ' github.event.inputs.facts }}"', 1),
            draft.replace("    - name: Retire Apple access\n      if: always()", "    - name: Retire Apple access", 1),
            draft.replace("  workflow_dispatch: {}", "  workflow_dispatch: {}\n  push:\n    branches: [main]"),
            draft.replace("    needs: [revision, build]\n    environment: publish\n",
                          "    needs: [revision, build]\n", 1),
            draft.replace("    needs: [revision, build]\n    environment: publish\n",
                          "    needs: [revision, build]\n    environment: release\n", 1),
            draft.replace("    needs: revision\n    environment: release\n",
                          "    needs: revision\n    environment: publish\n", 1),
            draft.replace("      contents: write", "      contents: write\n      id-token: write"),
        ]
        for text in mutations:
            self.assertNotEqual(text, draft)
            self.assertEqual(self.verdict(text), 1)

    def test_other_workflows_cannot_use_an_environment_or_a_secret(self):
        with tempfile.TemporaryDirectory() as folder:
            def found(text):
                (Path(folder) / "other.yml").write_text("jobs:\n  x:\n    runs-on: ubuntu-24.04\n" + text)
                return check_release_workflow.strays(Path(folder))
            self.assertEqual(found(""), [])
            self.assertEqual(found("    environment: release\n"), ["other.yml"])
            self.assertEqual(found("    secrets: inherit\n"), ["other.yml"])
            self.assertEqual(found("    env:\n      K: ${{ secrets.K }}\n"), ["other.yml"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
