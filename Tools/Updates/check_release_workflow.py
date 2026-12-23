"""Offline checks that the public release workflow is bound to its owner and pins and has no test-only path.

Usage: python3 -IB Tools/Updates/check_release_workflow.py [WORKFLOW GATE]
Defaults to the repository's .github/workflows/public-release.yml and Tools/Updates/gate.py.
Prints one line per check and exits nonzero if any fails. Needs PyYAML.
"""

import re
import sys
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gate  # noqa: E402

FORBIDDEN = [
    "HOTBAR_UPDATE_REHEARSAL", "HotbarUpdateRehearsal", "rehearsal.py", "127.0.0.1", "41738", "localhost",
    "HOTBAR_TEST", "TEST_SEED", "TEST_PUBLIC", "QA_CERT", "QA_ONLY", "qa-hotbar", "HB1 qa", "native-upgrade",
    "19-20", ".cms", "recipient", "SPARKLE_ED_PRIVATE_KEY", "pull_request", "workflow_run", "self-hosted",
    "continue-on-error", "inputs.", "ACTIONS_STEP_DEBUG", "ACTIONS_RUNNER_DEBUG", "http://", "--insecure",
]
SECRETS = {
    ("build", "Sign verify and notarize"):
        {"DEVELOPER_ID_P12", "DEVELOPER_ID_P12_PASSWORD", "ASC_KEY_P8", "ASC_KEY_ID", "ASC_ISSUER_ID"},
    ("build", "Sign update archive and feed"): {"HOTBAR_UPDATE_KEY"},
    ("publish", "Publish hosted files"): {"R2_ENDPOINT", "R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY"},
}
ACTIONS = {"actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9"}
URLS = {
    "https://updates.gethotbar.app/appcast.xml",
    "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
    "https://github.com/$GITHUB_REPOSITORY.git",
    "https://api.github.com/repos/",
}
ALWAYS = [("build", "Retire Apple access"), ("build", "Retire update signing access"),
          ("build", "Clean signer workspace"), ("publish", "Retire publish access"),
          ("publish", "Clean publish workspace")]
BOUND = {
    "OWNER_ID": "223900509", "RELEASE_ENVIRONMENT_ID": "30176318395", "TEAM": "4GZLSRFBZ9",
    "LEAF_SHA256": "7081756e8a85bde4d45d8819920fc684b027e1a50f5335ad1bb2efb174f21613",
    "UPDATE_PUBLIC_KEY": "IK3OHVqYp9vKe06un71C5QWFZPHCAwGi+PZm0QIyTIo=",
    "KEY_SHA256": "197f353765b2dabe3a3402991d38d8fefdc0fad1529c5b5da14a73cd48b40072",
    "SPARKLE_SHA256": "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15",
    "SIGN_UPDATE_SHA256": "43c249771bafc3aa581228abae00731a012d324691b8292860896635050be76b",
}
EXPRESSION = "$" + "{{"


def strays(folder):
    found = []
    for path in sorted(folder.glob("*.y*ml")):
        if path.name == Path(gate.WORKFLOW).name:
            continue
        text = path.read_text()
        if re.search(r"\bsecrets\b", text) or any("environment" in job for job in yaml.safe_load(text)["jobs"].values()):
            found.append(path.name)
    return found


def main(workflow_path, gate_path):
    text = Path(workflow_path).read_text()
    gate_text = Path(gate_path).read_text()
    doc = yaml.safe_load(text)
    results = []

    def ok(condition, name):
        results.append((bool(condition), name))

    jobs = doc["jobs"]
    steps = {(jn, s["name"]): s for jn, job in jobs.items() for s in job["steps"]}
    ok(list(doc) == ["name", "on", "permissions", "concurrency", "defaults", "env", "jobs"], "top-level keys")
    ok(doc["on"] == {"workflow_dispatch": {}}, "owner dispatch only, no inputs")
    ok(doc["permissions"] == {}, "no default token permissions")
    ok(doc["concurrency"] == {"group": "hotbar-public-release", "cancel-in-progress": False}, "one release at a time")
    ok(list(jobs) == ["revision", "build", "publish"], "three jobs in order")
    revision = jobs["revision"]["if"]
    ok(revision.startswith("github.event_name == 'workflow_dispatch' && "), "live: no guard before the owner checks")
    owner = BOUND["OWNER_ID"]
    ok(f"github.repository_owner_id == '{owner}'" in revision and f"github.actor_id == '{owner}'" in revision,
       "owner and actor bound to Rick's account ID")
    env = doc["env"]
    ok(all(env[name] == value for name, value in BOUND.items()) and "UNBOUND" not in text, "release pins bound")
    try:
        gate.pins({name: str(value) for name, value in env.items()})
        consistent = True
    except gate.Refused:
        consistent = False
    ok(consistent, "release pins pass the gate, public key matches its fingerprint")
    ok(env["FEED"] == gate.FEED, "feed")
    for needle in ("github.event_name == 'workflow_dispatch'", "github.run_attempt == '1'",
                   "github.repository_id == '1486946646'", "github.ref == 'refs/heads/main'",
                   "github.workflow_sha == github.sha", "github.triggering_actor == 'rickbarcellos'",
                   "github.workflow_ref == 'rickbarcellos/hotbar/" + gate.WORKFLOW + "@refs/heads/main'"):
        ok(needle in revision, "revision binds " + needle.split(" ")[0])
    ok("environment" not in jobs["revision"] and jobs["build"].get("environment") == "release"
       and jobs["publish"].get("environment") == "publish", "build signs in release, publish waits in publish")
    others = strays(HERE.parents[1] / ".github/workflows")
    ok(not others, "no other workflow uses an environment or a secret" + (": " + ", ".join(others) if others else ""))
    ok(jobs["build"]["needs"] == "revision" and jobs["publish"]["needs"] == ["revision", "build"], "job chain")
    first = "github.run_attempt == '1' && needs.%s.result == 'success'"
    ok(jobs["build"]["if"] == first % "revision" and jobs["publish"]["if"] == first % "build", "first attempt only")
    ok(jobs["revision"]["permissions"] == {"actions": "read", "contents": "read"}
       and jobs["build"]["permissions"] == {"actions": "read", "contents": "read"}
       and jobs["publish"]["permissions"] == {"actions": "read", "contents": "write"}, "least job permissions")
    ok(jobs["build"]["runs-on"] == "xcode-27" and jobs["revision"]["runs-on"] == jobs["publish"]["runs-on"]
       == "ubuntu-24.04", "hosted runners")
    ok(all(type(job.get("timeout-minutes")) is int for job in jobs.values()), "job timeouts")
    for name in ("revision", "build"):
        ok([s["name"] for s in jobs[name]["steps"]] == gate.STEPS[name], name + " steps match the gate")
    placed = {}
    for (jn, sn), step in steps.items():
        env = step.get("env", {})
        names = {k for k, v in env.items() if "secrets." in str(v)}
        ok(all(env[k] == EXPRESSION + " secrets.%s }}" % k for k in names), f"plain secret mapping: {sn}")
        if names:
            placed[(jn, sn)] = names
        ok("secrets." not in str({k: v for k, v in step.items() if k != "env"}), f"secrets only in step env: {sn}")
        if "run" in step:
            ok(EXPRESSION not in step["run"], f"no expressions in script: {sn}")
        if "uses" in step:
            ok(step["uses"] in ACTIONS, f"pinned action: {sn}")
    ok(placed == SECRETS, "secrets appear only in the three signing and publishing steps")
    ok(all("env" not in job for job in jobs.values()) and "secrets." not in str(doc["env"]),
       "no job or workflow secrets")
    ok("GITHUB_TOKEN" not in text and text.count(EXPRESSION + " github.token }}") == 6,
       "token only where the gates and gh need it")
    for key in ALWAYS:
        ok(steps[key].get("if") == "always()", f"always runs: {key[1]}")
    for token in FORBIDDEN:
        ok(token not in text and token not in gate_text, "no test-only path: " + token)
    ok(not re.search(r"codesign --force[^\n]*--deep", text), "no --deep signing")
    ok(re.search(r"\n *bash Tools/Distribution/verify-image\.sh [^\n]* release\n", text),
       "disk image checked as a release app")
    ok(not re.search(r"curl[^\n]* (-k|-L[^\n]*--max-redirs [2-9])", text), "no insecure or open-ended fetch")
    urls = set(re.findall(r"https://[A-Za-z0-9.$_/-]+", text + gate_text)) - {"https://"}
    ok(urls <= URLS, "network hosts" + (": " + ", ".join(sorted(urls - URLS)) if urls - URLS else ""))
    failed = [name for good, name in results if not good]
    for good, name in results:
        print(("PASS " if good else "FAIL ") + name)
    print(f"{len(results) - len(failed)}/{len(results)} checks passed")
    return 1 if failed else 0


def guarded(workflow_path, gate_path):
    try:
        return main(workflow_path, gate_path)
    except (KeyError, TypeError, AttributeError, IndexError) as error:
        print(f"FAIL workflow structure ({type(error).__name__})")
        return 1


if __name__ == "__main__":
    paths = sys.argv[1:] or [HERE.parents[1] / gate.WORKFLOW, HERE / "gate.py"]
    sys.exit(guarded(*paths))
