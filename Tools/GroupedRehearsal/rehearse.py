"""Unsigned rehearsal of the grouped 19 to 20 QA kit on one disposable hosted Mac.

The test key and ad hoc signatures exist only inside this job. A pass here is not a signed or release result.
"""

import base64
import hashlib
import importlib.util
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import threading
import time
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
REAL = dict(os.environ)
TEMP = Path(REAL["RUNNER_TEMP"])
EVIDENCE = TEMP / "evidence"
KIT = TEMP / "kit"
WORK = TEMP / "rehearsal"
TEAM = "REHEARSE04"
SPARKLE = "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip"
PASS = "PASS functional-19-20"
SOURCE_TREES = {
    "Hotbar": "ed1f85bd4c83218f2d00e7989dbe253e25b80f3d",
    "HotbarCore": "c67921c5c0dc5daad188bd0b33ab5ff0e01064f9",
    "Hotbar.xcodeproj": "6fe776b36af0341c782047c273e57f37d70b706b",
    "Tools/Updates": "d2283050c1db758641a79751b1ddb2e627f81780",
}
SHIPPED_TRAY = "752f698fc96b80de5f9ff255a11578c18acce8f47890ed525393fd2cf8c1350f"
FIXED_TRAY = "9d128e3ccca1a1b58b9782c4dfa98cbbb33db28f60059e162fc07c0a18c3567a"
FAILURES: list[dict] = []


def note(*parts):
    stamp = time.strftime("%H:%M:%S")
    line = " ".join(str(part) for part in parts)
    print(stamp, line, flush=True)
    with (EVIDENCE / "timeline.txt").open("a") as file:
        file.write(f"{stamp} {line}\n")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def run(*args, cwd=None, log=None, timeout=1800):
    result = subprocess.run(
        [str(arg) for arg in args],
        cwd=cwd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=timeout,
        check=False,
    )
    if log:
        (EVIDENCE / log).write_bytes(result.stdout[-400000:])
    if result.returncode:
        print(result.stdout.decode(errors="replace")[-8000:], flush=True)
        raise SystemExit(f"{Path(str(args[0])).name} {args[1] if len(args) > 1 else ''} failed: {result.returncode}")
    return result.stdout.decode(errors="replace")


def keys(*args, data=b""):
    result = subprocess.run(
        ["/usr/bin/xcrun", "swift", str(HERE / "Keys.swift"), *map(str, args)],
        input=data,
        stdout=subprocess.PIPE,
        timeout=600,
        check=True,
    )
    return result.stdout.decode().strip()


def screenshot(label):
    path = EVIDENCE / (re.sub("[^A-Za-z0-9-]+", "-", label) + ".png")
    subprocess.run(["/usr/sbin/screencapture", "-x", str(path)], timeout=20, check=False)


def failure(label, error):
    FAILURES.append({"at": label, "error": repr(error)[:2000], "trace": traceback.format_exc()[-6000:]})
    note("FAIL", label, repr(error)[:400])
    screenshot(f"failure-{len(FAILURES)}-{label}")


def traced(label, function):
    def wrapper(*args, **kwargs):
        note("begin", label)
        try:
            result = function(*args, **kwargs)
        except BaseException as error:
            failure(label, error)
            raise
        note("end", label)
        return result

    return wrapper


def preflight():
    assert sys.platform == "darwin" and platform.machine() == "arm64", "Apple silicon runner"
    assert REAL.get("RUNNER_ENVIRONMENT") == "github-hosted", "hosted runner"
    assert REAL.get("GITHUB_REF") == "refs/heads/grouped-upgrade-rehearsal-4", "rehearsal branch"
    assert sys.flags.isolated and sys.flags.dont_write_bytecode, "python -IB"
    assert sys.version_info >= (3, 10), "the managed kit needs Python 3.10 or later"
    for name, tree in SOURCE_TREES.items():
        found = run("/usr/bin/git", "rev-parse", f"HEAD:{name}", cwd=REPO).strip()
        assert found == tree, f"{name} differs from 905b5b6 plus the tray promise fix 6488031"
    EVIDENCE.mkdir(mode=0o700)
    WORK.mkdir(mode=0o700)
    shutil.copytree(HERE / "kit", KIT)


def adhoc_rule():
    identity = KIT / "controller/Identity.swift"
    text = identity.read_text()
    start = text.index("func codeRule(_ expected: Expected) -> String {")
    end = text.index("\n}\n", start) + 3
    assert text.count("func codeRule(") == 1 and "anchor apple generic" in text[start:end], "signed rule"
    rule = 'func codeRule(_ expected: Expected) -> String {\n    "identifier \\"\\(identifier)\\" and cdhash H\\"\\(expected.cdhash)\\""\n}\n'
    identity.write_text(text[:start] + rule + text[end:])


def identity_probe():
    path = KIT / "controller/ReleaseControls.swift"
    text = path.read_text()
    start = text.index("    func present() throws {\n")
    end = text.index("\n    }\n", start) + 7
    assert text.count("    func present() throws {\n") == 1 and "try confirm()" in text[start:end], "present"
    probe = """    func present() throws {
        guard AXIsProcessTrusted() else { throw Stop.trust }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        let executable = location.appending(path: "Contents/MacOS/Hotbar").path
        let checks: [(String, Bool)] = [
            ("instances", matches.count == 1 && matches.first?.processIdentifier == pid),
            ("running", !app.isTerminated),
            ("finished", app.isFinishedLaunching),
            ("bundle-id", app.bundleIdentifier == identifier),
            ("bundle-url", app.bundleURL?.resolvingSymlinksInPath().path == location.path),
            ("executable-url", app.executableURL?.resolvingSymlinksInPath().path == executable),
            ("ax-root", mine(root)),
        ]
        var failed = checks.filter { !$0.1 }.map { $0.0 }
        do { try confirm() } catch { failed.append("confirm-\\(error)") }
        let drift = app.launchDate != probeLaunch
        var line = ""
        if !failed.isEmpty || drift {
            let launch = app.launchDate?.timeIntervalSinceReferenceDate ?? 0
            let bound = probeLaunch?.timeIntervalSinceReferenceDate ?? 0
            let pids = matches.map { $0.processIdentifier }
            line = "failed=\\(failed) launch-drift=\\(drift) launch=\\(launch) bound=\\(bound) pids=\\(pids)"
            line += " bundle=\\(app.bundleURL?.path ?? "nil") executable=\\(app.executableURL?.path ?? "nil")"
        }
        if line != probeLast {
            probeLast = line
            print("DETAIL", stage, "identity-probe", line.isEmpty ? "clear" : line)
        }
    }
"""
    fields = "    private var previousHeading: String?\n"
    root = "        self.root = AXUIElementCreateApplication(app.processIdentifier)\n"
    assert text.count(fields) == 1 and text.count(root) == 1, "probe anchors"
    text = text[:start] + probe + text[end:]
    text = text.replace(fields, fields + '    private var probeLast = ""\n    private var probeLaunch: Date?\n')
    text = text.replace(root, root + "        self.probeLaunch = app.launchDate\n")
    path.write_text(text)


def probe_lines():
    controller = EVIDENCE / "controller.txt"
    if not controller.exists():
        return []
    return [line for line in controller.read_text(errors="replace").splitlines() if " identity-probe " in line]


def fixed_tray_pin(consumer):
    path = KIT / "consumer.py"
    text = path.read_text()
    old = f'"Hotbar/FileTray.swift": "{SHIPPED_TRAY}",'
    assert text.count(old) == 1 and consumer.SOURCE["Hotbar/FileTray.swift"] == SHIPPED_TRAY, "shipped tray pin"
    assert sha((REPO / "Hotbar/FileTray.swift").read_bytes()) == FIXED_TRAY, "fixed tray source"
    path.write_text(text.replace(old, f'"Hotbar/FileTray.swift": "{FIXED_TRAY}",'))
    consumer.SOURCE["Hotbar/FileTray.swift"] = FIXED_TRAY


def typecheck():
    binding = WORK / "Binding.swift"
    binding.write_text('extension Functional { static let authorityDigest = "' + "0" * 64 + '" }\n')
    sources = sorted((KIT / "controller").glob("*.swift"))
    run(
        "/usr/bin/xcrun",
        "swiftc",
        "-typecheck",
        "-parse-as-library",
        "-swift-version",
        "6",
        "-target",
        "arm64-apple-macos26.0",
        "-module-cache-path",
        WORK / "modules",
        *sources,
        binding,
        log="typecheck.txt",
        timeout=900,
    )


def fetch_sparkle(rehearsal):
    package = WORK / "sparkle.zip"
    run("/usr/bin/curl", "-q", "-fsSL", "--proto", "=https", "--max-time", "180", "-o", package, SPARKLE)
    assert sha(package.read_bytes()) == rehearsal.PACKAGE_SHA256, "Sparkle 2.11.0 package"
    return package


def build_pair(rehearsal, package):
    key_file = WORK / "test.key"
    public = WORK / "test-public.txt"
    public.write_text(keys("generate", key_file) + "\n")
    key = rehearsal.public_key(public)
    tool = REPO / "Tools/Updates/rehearsal.py"
    run(sys.executable, "-I", tool, "stage", package, public, "19", "20", WORK / "pair", cwd=REPO, log="stage.txt")
    out = WORK / "out"
    out.mkdir()
    cdhashes = {}
    for build, name in (("19", "Hotbar-19.zip"), ("20", "Hotbar.zip")):
        app = WORK / "pair" / build / "Hotbar.app"
        for target in rehearsal.check_layout(app, build, key):
            run(
                "/usr/bin/codesign",
                "--force",
                "--sign",
                "-",
                "--timestamp=none",
                "--preserve-metadata=entitlements",
                target,
            )
        run("/usr/bin/codesign", "--verify", "--strict", "--deep", app)
        (cdhashes[build],) = re.findall(
            r"^CDHash=([a-f0-9]{40})$", run("/usr/bin/codesign", "-dv", "--verbose=4", app), re.MULTILINE
        )
        run("/usr/bin/ditto", "-c", "-k", "--keepParent", app, out / name)
    archive = (out / "Hotbar.zip").read_bytes()
    (out / "Hotbar.sig").write_text(keys("sign", key_file, data=archive) + "\n")
    pair = [public, "19", "20", out / "Hotbar.zip", sha(archive), out / "Hotbar.sig", out / "appcast.xml"]
    run(sys.executable, "-I", tool, "prepare", *pair, cwd=REPO)
    content = (out / "appcast.xml").read_bytes()
    signature = keys("sign", key_file, data=content).encode()
    block = (
        b"<!-- sparkle-signatures:\nedSignature: " + signature + b"\nlength: " + str(len(content)).encode() + b"\n-->\n"
    )
    (out / "appcast.xml").write_bytes(content + block)
    key_file.unlink()
    run(sys.executable, "-I", tool, "verify-feed", *pair, cwd=REPO)
    payload = {name: (out / name).read_bytes() for name in ("appcast.xml", "Hotbar-19.zip", "Hotbar.zip", "Hotbar.sig")}
    payload["test-public.txt"] = public.read_bytes()
    return payload, cdhashes, base64.b64decode(key)


def qa_environment():
    owner = REAL["GITHUB_REPOSITORY_OWNER_ID"]
    env = {
        "HOME": "/Users/runner",
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "TMPDIR": REAL.get("TMPDIR", str(TEMP)),
        "RUNNER_TEMP": str(TEMP),
        "DEVELOPER_DIR": "/Applications/Xcode_27.2.app/Contents/Developer",
        "GITHUB_ACTIONS": "true",
        "RUNNER_ENVIRONMENT": "github-hosted",
        "GITHUB_EVENT_NAME": "push",
        "GITHUB_ACTOR": "rickbarcellos",
        "GITHUB_ACTOR_ID": owner,
        "GITHUB_TRIGGERING_ACTOR": "rickbarcellos",
        "GITHUB_REPOSITORY_ID": REAL["GITHUB_REPOSITORY_ID"],
        "GITHUB_REPOSITORY_OWNER_ID": owner,
        "GITHUB_JOB": "functional",
        "GITHUB_REF_TYPE": "branch",
        "GITHUB_RUN_ATTEMPT": "1",
        "GITHUB_REPOSITORY": "rickbarcellos/hotbar",
        "GITHUB_REF": "refs/heads/native-upgrade-19-20-4",
        "GITHUB_RUN_ID": REAL["GITHUB_RUN_ID"],
        "GITHUB_SHA": REAL["GITHUB_SHA"],
    }
    return env, sorted(name for name, value in env.items() if REAL.get(name) != value)


def controller_output():
    master, slave = os.openpty()

    def pump():
        with (EVIDENCE / "controller.txt").open("ab") as out:
            while True:
                try:
                    chunk = os.read(master, 4096)
                except OSError:
                    return
                if not chunk:
                    return
                out.write(chunk)
                out.flush()

    threading.Thread(target=pump, daemon=True).start()
    return slave


class Process:
    """Sends only the controller's stderr diagnostics to a terminal the harness reads. Everything else is unchanged."""

    def __init__(self, slave):
        self.slave = slave

    def __getattr__(self, name):
        return getattr(subprocess, name)

    def redirect(self, args, kwargs):
        if Path(str(args[0])).name == "ManagedController" and kwargs.get("stderr") == subprocess.DEVNULL:
            kwargs["stderr"] = self.slave
        return kwargs

    def Popen(self, args, **kwargs):
        return subprocess.Popen(args, **self.redirect(args, kwargs))

    def run(self, args, **kwargs):
        return subprocess.run(args, **self.redirect(args, kwargs))  # noqa: PLW1510


def instrument(session, boundary, rehearsal):
    def verify_adhoc(app, build, public, document, pins):
        details = rehearsal.run("/usr/bin/codesign", "-dv", "--verbose=4", app)
        (cdhash,) = re.findall(r"^CDHash=([a-f0-9]{40})$", details, re.MULTILINE)
        session.check(cdhash == document[{"19": "a_cdhash", "20": "b_cdhash"}[build]], "code hash")
        session.check("Signature=adhoc" in details and "TeamIdentifier=not set" in details, "ad hoc signature")
        targets = rehearsal.check_layout(app, build, rehearsal.public_key(public))
        session.check(len(targets) == 6 and targets[-1] == app, "nested code")
        for target in targets:
            rehearsal.run("/usr/bin/codesign", "--verify", "--strict", target)
        rehearsal.run("/usr/bin/codesign", "--verify", "--strict", "--deep", app)
        binary = session.file_bytes(app / "Contents/MacOS/Hotbar")
        session.check(
            b"http://127.0.0.1:41738/appcast.xml" in binary and b"updates.gethotbar.app" not in binary, "mode"
        )
        return TEAM

    session.verify_app = traced("verify_app", verify_adhoc)
    for name in ("verify_input", "extract", "compile_controller", "reset_account", "seed", "exercise"):
        setattr(session, name, traced(name, getattr(session, name)))
    boundary.native_input = traced("native_input", boundary.native_input)
    session.subprocess = Process(controller_output())
    step, sample = session.Session.step, session.Session.sample

    def traced_step(self, name):
        return traced(f"{self.scenario}:{name}", step)(self, name)

    def traced_sample(self, *args):
        return traced(f"{self.scenario}:sample", sample)(self, *args)

    session.Session.step = traced_step
    session.Session.sample = traced_sample


def unified_log():
    predicate = (
        'subsystem BEGINSWITH "app.hotbar" OR subsystem BEGINSWITH "org.sparkle-project" '
        'OR process == "Hotbar" OR process == "Autoupdate"'
    )
    result = subprocess.run(
        ["/usr/bin/log", "show", "--style", "compact", "--info", "--last", "50m", "--predicate", predicate],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=180,
        check=False,
    )
    (EVIDENCE / "unified.txt").write_bytes(result.stdout[-3000000:])


def main():
    preflight()
    note("source trees match 905b5b6 plus the tray promise fix 6488031")
    sys.path.insert(0, str(KIT))
    spec = importlib.util.spec_from_file_location("rehearsal", REPO / "Tools/Updates/rehearsal.py")
    assert spec and spec.loader
    rehearsal = importlib.util.module_from_spec(spec)
    sys.modules["rehearsal"] = rehearsal
    spec.loader.exec_module(rehearsal)
    import boundary
    import consumer
    import push

    shipped = push.controller_digest()
    note("shipped controller digest", shipped)
    fixed_tray_pin(consumer)
    note("rehearsal pins the fixed FileTray.swift", FIXED_TRAY)
    tools = REPO / "Tools/Updates"
    consumer.tool_pins(tools)
    labels = {language: consumer.strings(tools, language) for language in ("en", "pt-BR")}
    note("source and string pins hold", len(labels["en"]), len(labels["pt-BR"]))
    adhoc_rule()
    identity_probe()
    rehearsed = push.controller_digest()
    note("rehearsal controller digest", rehearsed)
    traced("typecheck", typecheck)()
    package = traced("sparkle", fetch_sparkle)(rehearsal)
    payload, cdhashes, key = traced("pair", build_pair)(rehearsal, package)
    import session

    instrument(session, boundary, rehearsal)
    binding = {
        "version": "hotbar-managed-consumer-v1",
        "repository": "rickbarcellos/hotbar",
        "repository_id": REAL["GITHUB_REPOSITORY_ID"],
        "ref": "refs/heads/native-upgrade-19-20-4",
        "owner_id": REAL["GITHUB_REPOSITORY_OWNER_ID"],
        "run_id": REAL["GITHUB_RUN_ID"],
        "attempt": "1",
        "head": REAL["GITHUB_SHA"],
        "pair_job_id": "1",
        "functional_job_id": "2",
        "ticket_sha256": sha(os.urandom(32)),
    }
    document = {
        "binding": binding,
        "a_cdhash": cdhashes["19"],
        "b_cdhash": cdhashes["20"],
        "a_sha": sha(payload["Hotbar-19.zip"]),
        "b_sha": sha(payload["Hotbar.zip"]),
        "feed_sha": sha(payload["appcast.xml"]),
        "controller_sha256": rehearsed,
    }
    pins = {"team": sha(TEAM.encode()), "key": sha(key), "leaf": sha(b"leaf"), "delivery": sha(b"delivery")}
    env, substituted = qa_environment()
    note("synthetic QA identity values", ",".join(substituted))
    os.environ.clear()
    os.environ.update(env)
    started = time.monotonic()
    result = session.run(TEMP, document, pins, payload)
    elapsed = round(time.monotonic() - started)
    outcome = boundary.outcome(result)
    os.environ.clear()
    os.environ.update(REAL)
    note("outcome", outcome, "in", elapsed, "s")
    unified_log()
    probes = probe_lines()
    failed_probes = [line for line in probes if "failed=[" in line and "failed=[]" not in line]
    note("identity probes", len(probes), "failed", len(failed_probes))
    summary = {
        "outcome": outcome,
        "result": result,
        "qa_seconds": elapsed,
        "failures": FAILURES,
        "shipped_controller_sha256": shipped,
        "rehearsal_controller_sha256": rehearsed,
        "rehearsal_differences": [
            "controller/Identity.swift codeRule: ad hoc identifier and cdhash only",
            "consumer.py SOURCE pins the fixed Hotbar/FileTray.swift from 6488031",
            (
                "ReleaseControls.present() observe mode: identity sub-checks print identity-probe lines"
                " and do not stop; a pass counts only with no failed probe"
            ),
        ],
        "identity_probes": probes,
        "clean": outcome == PASS and not failed_probes,
        "synthetic_identity": substituted,
        "real_actor": REAL.get("GITHUB_ACTOR"),
        "cdhashes": cdhashes,
        "archives": {name: sha(payload[name]) for name in ("Hotbar-19.zip", "Hotbar.zip", "appcast.xml")},
        "key_sha256": sha(key),
        "python": sys.version.split()[0],
        "macos": platform.mac_ver()[0],
    }
    (EVIDENCE / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2), flush=True)
    controller = EVIDENCE / "controller.txt"
    if controller.exists():
        print(controller.read_text(errors="replace")[-12000:], flush=True)
    return 0 if outcome == PASS and not failed_probes else 1


if __name__ == "__main__":
    os.umask(0o077)
    raise SystemExit(main())
