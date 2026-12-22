"""Owner gates for the Hotbar public release. Reads public run data only and never handles a secret.

Workflow commands, each ending with one PASS or FAIL line:
  facts SOURCE HEAD OUT live STATUS FILE   revision: read the project and the live feed
  facts SOURCE HEAD OUT previous BUILD     later jobs: reread the project, keep the previous build
  plan FACTS                               print the canonical plan P for review
  settings FACTS                           the release and publish environments are protected as Publish.md says
  run FACTS                                the build job belongs to this exact run, started by Rick from main
  bind FACTS RECORD ARTIFACT_ID SHA256     write the marker that ties publish to the built files, and tell Rick how to try them
  publish FACTS                            Rick approved publishing for this exact run
  candidate FACTS ARCHIVE DIR              check the downloaded artifact against the marker in MARKER
"""

import base64
import hashlib
import io
import json
import os
import re
import sys
import urllib.request
import zipfile
from pathlib import Path

OWNER = "rickbarcellos"
REPO = "rickbarcellos/hotbar"
REPO_ID = "1486946646"
REF = "refs/heads/main"
WORKFLOW = ".github/workflows/public-release.yml"
FEED = "https://updates.gethotbar.app/appcast.xml"
BUNDLE = "app.hotbar.Hotbar"
LAST_BETA = "4"
ORDER = ("revision", "build", "publish")
STEPS = {
    "revision": ["Verify release commit", "Verify environment settings"],
    "build": [
        "Verify signing source", "Verify release run", "Stage the release build",
        "Sign verify and notarize", "Retire Apple access", "Sign update archive and feed",
        "Retire update signing access", "Write release record", "Upload candidate",
        "Bind immutable artifact", "Clean signer workspace",
    ],
}
PINS = ("OWNER_ID", "RELEASE_ENVIRONMENT_ID", "TEAM", "LEAF_SHA256", "UPDATE_PUBLIC_KEY", "KEY_SHA256",
        "SPARKLE_SHA256", "SIGN_UPDATE_SHA256", "FEED")
MARKER = ("plan_sha256", "artifact_id", "artifact_sha256", "dmg_sha256", "zip_sha256", "appcast_sha256",
          "signature_sha256", "sums_sha256", "record_sha256", "app_cdhash")
FILES = {"dmg_sha256": "Hotbar.dmg", "appcast_sha256": "appcast.xml", "signature_sha256": "Hotbar.sig",
         "sums_sha256": "SHA256SUMS", "record_sha256": "record.json"}
BLOCK = re.compile(r"(?s)isa = XCBuildConfiguration;\n\t\t\tbuildSettings = \{\n(.*?)\n\t\t\t\};\n\t\t\tname = (\w+);")
SETTING = re.compile(r"(?m)^\t\t\t\t([A-Z_]+) = ([^;\n]+);$")


class Refused(Exception):
    pass


def check(ok, why):
    if not ok:
        raise Refused(why)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":")).encode()


def H(obj):
    return sha(canonical(obj))


def unique(pairs):
    result = dict(pairs)
    check(len(result) == len(pairs), "duplicate field")
    return result


def parse(raw):
    return json.loads(raw, object_pairs_hook=unique, parse_constant=lambda _: check(False, "number"))


def pin(value, width=64):
    check(type(value) is str and re.fullmatch(f"[0-9a-f]{{{width}}}", value) and value != "0" * width, "pin")
    return value


def ident(value):
    text = str(value) if type(value) is int else value
    check(type(text) is str and re.fullmatch("[1-9][0-9]{0,19}", text), "identifier")
    return text


def version_ok(version):
    check(type(version) is str and re.fullmatch(r"[1-9][0-9]{0,2}\.[0-9]{1,3}(\.[0-9]{1,3})?", version), "version")
    return version


def build_ok(build):
    check(type(build) is str and re.fullmatch("[1-9][0-9]{1,3}", build) and int(build) > 20, "build")
    return build


def previous_ok(f):
    previous = f["previous"]
    check(type(previous) is str and re.fullmatch("[1-9][0-9]{0,3}", previous)
          and int(LAST_BETA) <= int(previous) < int(build_ok(f["build"])), "previous")
    return previous


def project_version(text):
    found = []
    for body, name in BLOCK.findall(text):
        settings = dict(SETTING.findall(body))
        if name == "Release" and settings.get("PRODUCT_BUNDLE_IDENTIFIER") == BUNDLE:
            found.append((settings.get("MARKETING_VERSION"), settings.get("CURRENT_PROJECT_VERSION")))
    check(len(found) == 1, "one release configuration")
    return found[0]


def live_previous(status, body, version):
    if status == "404":
        check(version == "1.0", "feed missing after the first release")
        return LAST_BETA
    check(status == "200", "live feed status")
    builds = re.findall(rb"<sparkle:version>([1-9][0-9]{0,3})</sparkle:version>", body)
    check(len(builds) == 1, "live feed item")
    return builds[0].decode()


def facts(source, head, previous):
    version, build = project_version((source / "Hotbar.xcodeproj/project.pbxproj").read_text())
    version_ok(version)
    build_ok(build)
    f = {"head": pin(head, 40), "workflow_sha256": sha((source / WORKFLOW).read_bytes()),
         "version": version, "build": build, "previous": previous}
    previous_ok(f)
    return f


def pins(env):
    values = {name: env[name] for name in PINS}
    for name in ("OWNER_ID", "RELEASE_ENVIRONMENT_ID"):
        ident(values[name])
    for name in ("LEAF_SHA256", "KEY_SHA256", "SPARKLE_SHA256", "SIGN_UPDATE_SHA256"):
        pin(values[name])
    check(values["FEED"] == FEED, "feed")
    check(re.fullmatch("[A-Z0-9]{10}", values["TEAM"]), "team")
    key = values["UPDATE_PUBLIC_KEY"]
    check(re.fullmatch("[A-Za-z0-9+/]{43}=", key), "public key")
    raw = base64.b64decode(key, validate=True)
    check(len(raw) == 32 and len(set(raw)) > 1 and base64.b64encode(raw).decode() == key
          and sha(raw) == values["KEY_SHA256"], "public key fingerprint")
    return values


def plan(env, f, run_id):
    p = pins(env)
    check(set(f) == {"head", "workflow_sha256", "version", "build", "previous"}, "facts")
    return {
        "scope": {"repository": REPO, "repository_id": REPO_ID, "ref": REF, "workflow_path": WORKFLOW,
                  "release_environment": "release"},
        "owner_id": p["OWNER_ID"], "release_environment_id": p["RELEASE_ENVIRONMENT_ID"], "run_id": ident(run_id),
        "head": pin(f["head"], 40), "workflow_sha256": pin(f["workflow_sha256"]),
        "version": version_ok(f["version"]), "build": build_ok(f["build"]), "previous": previous_ok(f),
        "feed": p["FEED"], "team": p["TEAM"], "leaf_sha256": p["LEAF_SHA256"],
        "update_public_key": p["UPDATE_PUBLIC_KEY"], "key_sha256": p["KEY_SHA256"],
        "sparkle_sha256": p["SPARKLE_SHA256"], "sign_update_sha256": p["SIGN_UPDATE_SHA256"],
    }


def settings(p, environments, policies):
    for name in ("release", "publish"):
        env = environments[name]
        check(env["name"] == name and env["can_admins_bypass"] is False
              and env["deployment_branch_policy"] == {"protected_branches": False, "custom_branch_policies": True}
              and [(b["type"], b["name"]) for b in policies[name]["branch_policies"]] == [("branch", "main")],
              name + " environment")
    check(ident(environments["release"]["id"]) == p["release_environment_id"], "release environment")
    rules = [r for r in environments["publish"]["protection_rules"] if r["type"] == "required_reviewers"]
    check(len(rules) == 1 and rules[0]["prevent_self_review"] is False
          and [(r["type"], ident(r["reviewer"]["id"])) for r in rules[0]["reviewers"]] == [("User", p["owner_id"])],
          "publish reviewer")


def identify(p, run, listing, role, current_check):
    check(role in ("build", "publish"), "role")
    check(ident(run["id"]) == p["run_id"] and ident(run["run_attempt"]) == "1"
          and run["event"] == "workflow_dispatch" and run["status"] == "in_progress"
          and run["head_branch"] == "main" and run["head_sha"] == p["head"] and run["path"] == WORKFLOW, "linked run")
    for actor in (run["actor"], run["triggering_actor"]):
        check(actor["login"] == OWNER and ident(actor["id"]) == p["owner_id"], "actor")
    for repo in (run["repository"], run["head_repository"]):
        check(ident(repo["id"]) == REPO_ID and repo["full_name"] == REPO and repo["private"] is False, "origin")
    rows = listing["jobs"]
    indexed = {row["name"]: row for row in rows}
    position = ORDER.index(role)
    check(len(rows) == len(indexed) == listing["total_count"]
          and set(ORDER[:position + 1]) <= indexed.keys() <= set(ORDER), "job inventory")
    prefix = f"https://api.github.com/repos/{REPO}/check-runs/"
    for name, row in indexed.items():
        check(ident(row["run_id"]) == p["run_id"] and row["head_sha"] == p["head"]
              and ident(row["run_attempt"]) == "1", "job source")
        if ORDER.index(name) < position:
            check(row["status"] == "completed" and row["conclusion"] == "success", "earlier job")
            steps = row["steps"]
            check(all(s["status"] == "completed" and s["conclusion"] == "success" for s in steps)
                  and [s["name"] for s in steps if s["name"] not in ("Set up job", "Complete job")] == STEPS[name],
                  "step sequence")
        elif name == role:
            check(row["status"] == "in_progress" and row["conclusion"] is None
                  and row["check_run_url"] == prefix + ident(current_check), "active job")
        else:
            check(row["status"] in ("waiting", "pending", "queued") and row["conclusion"] is None, "later job")


def marker(raw, p):
    check(type(raw) is bytes and 0 < len(raw) <= 2048, "marker bytes")
    m = parse(raw)
    check(type(m) is dict and canonical(m) == raw and sorted(m) == sorted(MARKER), "marker schema")
    for key, value in m.items():
        if key == "artifact_id":
            ident(value)
        else:
            pin(value, 40 if key == "app_cdhash" else 64)
    check(m["plan_sha256"] == H(p) and len(set(m.values())) == len(m), "marker identity")
    return m


def reviews(p, history):
    names = []
    for item in history:
        check(item["state"] == "approved" and item["user"]["login"] == OWNER
              and ident(item["user"]["id"]) == p["owner_id"], "owner")
        names += [env["name"] for env in item["environments"]]
    check(names.count("publish") == 1 and set(names) <= {"release", "publish"}, "one owner publish approval")


def record(p, out):
    data = parse((out / "record.json").read_bytes())
    check(canonical(data) == (out / "record.json").read_bytes(), "record encoding")
    check(data["plan_sha256"] == H(p) and data["version"] == p["version"] and data["build"] == p["build"], "record")
    return data


def bind(p, out, artifact_id, artifact_sha256):
    data = record(p, out)
    m = {"plan_sha256": H(p), "artifact_id": ident(artifact_id), "artifact_sha256": pin(artifact_sha256),
         "zip_sha256": sha((out / f"Hotbar-{p['build']}.zip").read_bytes()),
         "app_cdhash": pin(data["app_cdhash"], 40)}
    for key, name in FILES.items():
        m[key] = sha((out / name).read_bytes())
    check(m["zip_sha256"] == data["zip_sha256"] and m["dmg_sha256"] == data["dmg_sha256"]
          and m["appcast_sha256"] == data["appcast_sha256"], "record hashes")
    return marker(canonical(m), p)


def candidate(p, m, archive, destination):
    check(sha(archive) == m["artifact_sha256"], "artifact digest")
    names = {f"Hotbar-{p['build']}.zip", *FILES.values()}
    with zipfile.ZipFile(io.BytesIO(archive)) as package:
        check(sorted(package.namelist()) == sorted(names), "artifact members")
        for name in names:
            data = package.read(name)
            (destination / name).write_bytes(data)
    m2 = bind(p, destination, m["artifact_id"], m["artifact_sha256"])
    check(m2 == m, "candidate")
    sums = (destination / "SHA256SUMS").read_text()
    expected = "".join(f"{sha((destination / n).read_bytes())}  {n}\n"
                       for n in ("Hotbar.dmg", f"Hotbar-{p['build']}.zip", "appcast.xml"))
    check(sums == expected, "checksums")


def api(path):
    request = urllib.request.Request(os.environ["GITHUB_API_URL"] + path, headers={
        "Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28"})
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open(request, timeout=30) as response:
        check(response.status == 200, "api status")
        return parse(response.read(8 * 1024 * 1024))


def run_state(p):
    base = f"/repos/{REPO}/actions/runs/{p['run_id']}"
    return api(base), api(base + "/jobs?filter=all&per_page=100"), api(base + "/approvals")


def emit(name, lines):
    target = os.environ.get(name)
    if target:
        with open(target, "a") as output:
            output.write("".join(line + "\n" for line in lines))


def main(argv):
    command = argv[1] if len(argv) > 1 else ""
    try:
        env = os.environ
        if command == "facts":
            source, head, out, mode = Path(argv[2]), argv[3], Path(argv[4]), argv[5]
            version, _ = project_version((source / "Hotbar.xcodeproj/project.pbxproj").read_text())
            if mode == "live":
                previous = live_previous(argv[6], Path(argv[7]).read_bytes(), version)
            else:
                check(mode == "previous", "facts mode")
                previous = argv[6]
            f = facts(source, head, previous)
            with open(out, "xb") as output:
                output.write(canonical(f))
            emit("GITHUB_ENV", [f"VERSION={f['version']}", f"BUILD={f['build']}", f"PREVIOUS={f['previous']}"])
            emit("GITHUB_OUTPUT", [f"previous={f['previous']}"])
        else:
            f = parse(Path(argv[2]).read_bytes())
            p = plan(env, f, env["GITHUB_RUN_ID"])
            if command == "plan":
                sys.stdout.write(canonical(p).decode() + "\n")
                return 0
            if command == "settings":
                base = f"/repos/{REPO}/environments/"
                settings(p, {name: api(base + name) for name in ("release", "publish")},
                         {name: api(base + name + "/deployment-branch-policies") for name in ("release", "publish")})
            elif command == "run":
                run, listing, _ = run_state(p)
                identify(p, run, listing, "build", env["CURRENT_CHECK"])
            elif command == "bind":
                check(Path(argv[3]).name == "record.json", "record path")
                m = bind(p, Path(argv[3]).parent, argv[4], argv[5])
                emit("GITHUB_OUTPUT", ["marker=" + canonical(m).decode()])
                emit("GITHUB_STEP_SUMMARY", [
                    f"## Hotbar {p['version']} ({p['build']}) is signed and ready to try", "",
                    f"1. Download `hotbar-release-{p['run_id']}` under **Artifacts** on this page, then open `Hotbar.dmg`.",
                    "2. If it works, select **Review deployments**, tick **publish** and select **Approve and deploy**."
                    " Leave the comment empty.",
                    "3. If it doesn't, select **Reject**. Nothing is published.", "",
                    f"SHA-256 of `Hotbar.dmg`: `{m['dmg_sha256']}`", "",
                    "Marker M, which publish checks the files against:", "", "~~~json", canonical(m).decode(), "~~~"])
            elif command == "publish":
                run, listing, history = run_state(p)
                identify(p, run, listing, "publish", env["CURRENT_CHECK"])
                reviews(p, history)
            elif command == "candidate":
                m = marker(env["MARKER"].encode(), p)
                candidate(p, m, Path(argv[3]).read_bytes(), Path(argv[4]))
            else:
                check(False, "command")
        print("PASS gate:" + command)
        return 0
    except Refused as error:
        print("FAIL gate:" + error.args[0])
    except (KeyError, IndexError, TypeError, ValueError, OSError, zipfile.BadZipFile) as error:
        print("FAIL gate:" + type(error).__name__)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
