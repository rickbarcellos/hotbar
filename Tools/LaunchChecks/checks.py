"""Unsigned launch checks on one disposable hosted Mac.

1. The 24-hour opt-out on a controlled clock: Sparkle's SULastCheckTime is backdated in the app's own
   defaults, and an enabled control, an opted-out profile and a never-enrolled profile follow one schedule.
   A loopback listener on 127.0.0.1:41738 logs every connection it accepts.
2. File Tray drops into Finder, standard promise receivers, TextEdit, Mail and Messages, with beta 4
   (306f2aa) as the control for the fixed source.

The test key and ad hoc signatures exist only inside this job. Nothing here is a signed or release result.
"""

import hashlib
import importlib.util
import json
import os
import platform
import plistlib
import queue
import re
import shutil
import socketserver
import subprocess
import sys
import threading
import time
import traceback
from datetime import datetime, timezone
from pathlib import Path


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
TEMP = Path(os.environ["RUNNER_TEMP"])
ROOT = TEMP / "launch"
APPS = ROOT / "apps"
HOME = Path.home()
OUT = TEMP / "evidence" / f"macos-{platform.mac_ver()[0]}"
BRANCH = "refs/heads/launch-checks-rehearsal"
BETA = "306f2aa0ae21e612f7e218a14958ac79da7ff52e"
TREES = {
    "Hotbar": "ed1f85bd4c83218f2d00e7989dbe253e25b80f3d",
    "HotbarCore": "c67921c5c0dc5daad188bd0b33ab5ff0e01064f9",
    "Tools/Updates": "d2283050c1db758641a79751b1ddb2e627f81780",
}
SPARKLE = "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip"
DOMAIN = "app.hotbar.Hotbar"
NAME = "Quarterly notes.txt"
REPORTS = (HOME / "Library/Logs/DiagnosticReports", Path("/Library/Logs/DiagnosticReports"))
DATA = (
    HOME / "Library/Application Support/Hotbar",
    HOME / "Library/Caches/app.hotbar.Hotbar",
    HOME / "Library/HTTPStorages/app.hotbar.Hotbar",
    HOME / "Library/Saved Application State/app.hotbar.Hotbar.savedState",
)
DAY = 86400
AHEAD = 150
LEEWAY = 15
TAIL = 60
OVERDUE = 600
QUIET = 45
ARMS = ("enabled", "opt-out", "default")
TARGETS = ("receiver", "mail", "messages", "webkit-attach", "provider", "textedit", "webkit", "finder")
KEYS = (
    "HotbarAutomaticUpdateChecks",
    "HotbarReleaseAutomaticUpdateChecks",
    "SUEnableAutomaticChecks",
    "SULastCheckTime",
    "SUHasLaunchedBefore",
    "SUScheduledCheckInterval",
    "SUAutomaticallyUpdate",
    "SUSendProfileInfo",
    "SUSkippedVersion",
    "onboarding",
)
STARTED = time.monotonic()


def page(id, title, apps, key=None, colorway=None):
    entry = {"id": id, "title": title, "items": [{"bundleID": b, "path": p} for b, p in apps]}
    if key is not None:
        entry["shortcut"] = {"keyCode": key, "modifiers": 5}
    if colorway is not None:
        entry["colorway"] = colorway
    return entry


SYSTEM = "/System/Applications/"
LIBRARY = {
    "schema": 2,
    "pages": [
        page(
            "2F1C6A4E-7B0D-4E8A-9C35-6D2B1F0E8A71",
            "Daily",
            [
                ("com.apple.Notes", SYSTEM + "Notes.app"),
                ("com.apple.iCal", SYSTEM + "Calendar.app"),
                ("com.apple.Preview", SYSTEM + "Preview.app"),
            ],
            0x12,
        ),
        page(
            "8C4D2B19-3E6F-4A57-B1D0-9E7C5A3F2B64",
            "Writing",
            [("com.apple.TextEdit", SYSTEM + "TextEdit.app"), ("com.apple.Stickies", SYSTEM + "Stickies.app")],
            0x13,
            "ember",
        ),
        page(
            "5E9A7C3D-1B2F-4D68-8A40-C6E1D3B5F927",
            "Numbers",
            [("com.apple.calculator", SYSTEM + "Calculator.app"), ("com.apple.Chess", SYSTEM + "Chess.app")],
            0x14,
        ),
        page(
            "B7E3F150-6C8A-4B29-9D1E-2A4F6C8E0D35",
            "Tools",
            [
                ("com.apple.Terminal", SYSTEM + "Utilities/Terminal.app"),
                ("com.apple.ActivityMonitor", SYSTEM + "Utilities/Activity Monitor.app"),
            ],
        ),
    ],
    "settings": {
        "companionPages": {
            "com.apple.Chess": "5E9A7C3D-1B2F-4D68-8A40-C6E1D3B5F927",
            "com.apple.TextEdit": "8C4D2B19-3E6F-4A57-B1D0-9E7C5A3F2B64",
        },
        "globalShortcuts": True,
        "icon": "fern",
        "numberKeys": True,
        "opacity": 0.8,
        "pinned": False,
        "placement": {"kind": "screenCentre"},
        "stayOpen": "standard",
    },
    "toggleShortcut": {"keyCode": 0x31, "modifiers": 6},
}
FIXTURE = json.dumps(LIBRARY, indent=2, sort_keys=True, separators=(",", " : ")).replace("/", "\\/").encode("ascii")


def note(*parts):
    line = time.strftime("%H:%M:%S ") + " ".join(str(part) for part in parts)
    print(line, flush=True)
    with (OUT / "timeline.txt").open("a") as file:
        file.write(line + "\n")


def run(args, cwd=None, data=None, timeout=1800, check=True, log=None):
    result = subprocess.run(
        [str(arg) for arg in args],
        cwd=cwd,
        input=data,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=timeout,
        check=False,
    )
    text = result.stdout.decode(errors="replace")
    if log:
        (OUT / log).write_text(text[-400000:])
    if check and result.returncode:
        print(text[-6000:], flush=True)
        raise RuntimeError(f"{Path(str(args[0])).name} {args[1] if len(args) > 1 else ''} exited {result.returncode}")
    return text


def sha(data):
    return hashlib.sha256(data).hexdigest()


def shot(name):
    path = OUT / (re.sub("[^A-Za-z0-9-]+", "-", name) + ".png")
    subprocess.run(["/usr/sbin/screencapture", "-x", str(path)], timeout=20, check=False)


# Builds


def preflight():
    assert sys.platform == "darwin" and platform.machine() == "arm64", "Apple silicon runner"
    assert os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted", "hosted runner"
    assert os.environ.get("GITHUB_REF") == BRANCH, "launch checks branch"
    assert sys.flags.isolated and sys.flags.dont_write_bytecode, "python -IB"
    for path, tree in TREES.items():
        found = run(["/usr/bin/git", "rev-parse", f"HEAD:{path}"], cwd=REPO).strip()
        assert found == tree, f"{path} differs from 377aaf5"


def rehearsal_module():
    spec = importlib.util.spec_from_file_location("rehearsal", REPO / "Tools/Updates/rehearsal.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules["rehearsal"] = module
    spec.loader.exec_module(module)
    return module


def keys(*args, data=b""):
    result = subprocess.run(
        ["/usr/bin/xcrun", "swift", str(HERE / "Keys.swift"), *map(str, args)],
        input=data,
        stdout=subprocess.PIPE,
        timeout=600,
        check=True,
    )
    return result.stdout.decode().strip()


def compile_probe(name, main):
    sources = [HERE / main, *sorted((HERE / "controller").glob("*.swift"))]
    try:
        run(
            [
                "/usr/bin/xcrun",
                "swiftc",
                "-parse-as-library",
                "-swift-version",
                "6",
                "-target",
                "arm64-apple-macos26.0",
                "-module-cache-path",
                ROOT / "modules",
                *sources,
                "-o",
                APPS / name,
            ],
            log=f"compile-{name}.txt",
            timeout=900,
        )
        note("compiled", name)
        return APPS / name
    except Exception as error:  # noqa: BLE001
        note("COMPILE FAILED", name, repr(error)[:300])
        print((OUT / f"compile-{name}.txt").read_text()[-8000:], flush=True)
        return None


def build_pair(rehearsal):
    work = ROOT / "pair-work"
    work.mkdir()
    package = work / "sparkle.zip"
    run(["/usr/bin/curl", "-q", "-fsSL", "--proto", "=https", "--max-time", "180", "-o", package, SPARKLE])
    assert sha(package.read_bytes()) == rehearsal.PACKAGE_SHA256, "Sparkle 2.11.0 package"
    key_file = work / "test.key"
    public = work / "test-public.txt"
    public.write_text(keys("generate", key_file) + "\n")
    key = rehearsal.public_key(public)
    tool = REPO / "Tools/Updates/rehearsal.py"
    run([sys.executable, "-I", tool, "stage", package, public, "19", "20", ROOT / "pair"], cwd=REPO, log="stage.txt")
    out = work / "out"
    out.mkdir()
    for build, name in (("19", "Hotbar-19.zip"), ("20", "Hotbar.zip")):
        app = ROOT / "pair" / build / "Hotbar.app"
        for target in rehearsal.check_layout(app, build, key):
            run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", "--preserve-metadata=entitlements", target])
        run(["/usr/bin/codesign", "--verify", "--strict", "--deep", app])
        run(["/usr/bin/ditto", "-c", "-k", "--keepParent", app, out / name])
    archive = (out / "Hotbar.zip").read_bytes()
    (out / "Hotbar.sig").write_text(keys("sign", key_file, data=archive) + "\n")
    pair = [public, "19", "20", out / "Hotbar.zip", sha(archive), out / "Hotbar.sig", out / "appcast.xml"]
    run([sys.executable, "-I", tool, "prepare", *pair], cwd=REPO)
    content = (out / "appcast.xml").read_bytes()
    signature = keys("sign", key_file, data=content).encode()
    block = b"<!-- sparkle-signatures:\nedSignature: " + signature + b"\nlength: " + str(len(content)).encode() + b"\n-->\n"
    (out / "appcast.xml").write_bytes(content + block)
    key_file.unlink()
    run([sys.executable, "-I", tool, "verify-feed", *pair], cwd=REPO)
    feed = APPS / "feed"
    feed.mkdir()
    shutil.copy2(out / "appcast.xml", feed / "appcast.xml")
    update = APPS / "update" / "Hotbar.app"
    update.parent.mkdir()
    run(["/usr/bin/ditto", ROOT / "pair" / "19" / "Hotbar.app", update])
    return update


def build_beta():
    source = ROOT / "beta-src"
    run(["/usr/bin/git", "fetch", "-q", "--no-tags", "--depth=1", "https://github.com/rickbarcellos/hotbar.git", BETA], cwd=REPO)
    run(["/usr/bin/git", "worktree", "add", "-q", "--detach", source, BETA], cwd=REPO)
    derived = ROOT / "beta-derived"
    run(
        [
            "/usr/bin/xcodebuild",
            "-project",
            "Hotbar.xcodeproj",
            "-scheme",
            "Hotbar",
            "-configuration",
            "Release",
            "-derivedDataPath",
            derived,
            "build",
            "CODE_SIGNING_ALLOWED=NO",
        ],
        cwd=source,
        log="beta-build.txt",
        timeout=1500,
    )
    app = APPS / "beta" / "Hotbar.app"
    app.parent.mkdir(parents=True)
    run(["/usr/bin/ditto", derived / "Build/Products/Release/Hotbar.app", app])
    run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", "--timestamp=none", app])
    return app


def identity(builds):
    facts = {}
    for name, app in builds.items():
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        binary = app / "Contents/MacOS/Hotbar"
        uuid = re.findall(r"UUID: ([0-9A-F-]+) \(arm64\)", run(["/usr/bin/xcrun", "dwarfdump", "--uuid", binary], check=False))
        cdhash = re.findall(r"^CDHash=([a-f0-9]+)$", run(["/usr/bin/codesign", "-dv", "--verbose=4", app], check=False), re.M)
        facts[name] = {
            "CFBundleVersion": info.get("CFBundleVersion"),
            "CFBundleShortVersionString": info.get("CFBundleShortVersionString"),
            "slice_uuid": uuid,
            "cdhash": cdhash,
            "updater_keys": {k: info[k] for k in sorted(info) if k.startswith(("SU", "HotbarUpdate"))},
        }
    return facts


# Crash reports


def reports():
    found = set()
    for folder in REPORTS:
        if folder.is_dir():
            found |= {path for path in folder.iterdir() if path.name.startswith("Hotbar") and path.suffix == ".ips"}
    return found


def uuids(builds):
    table = {}
    for name, app in builds.items():
        binary = app / "Contents/MacOS/Hotbar"
        for line in run(["/usr/bin/xcrun", "dwarfdump", "--uuid", binary], check=False).splitlines():
            match = re.match(r"UUID: ([0-9A-F-]+) \(arm64\)", line)
            if match:
                table[match.group(1).upper()] = (name, binary)
    return table


def symbolicate(path, table):
    raw = path.read_text(errors="replace")
    header, _, body = raw.partition("\n")
    lines = [f"report {path.name}", f"header {header[:800]}"]
    try:
        data = json.loads(body)
    except ValueError:
        return "\n".join(lines + [raw[:6000]])
    for key in ("procName", "procPath", "exception", "termination", "asi", "faultingThread"):
        if key in data:
            lines.append(f"{key} {json.dumps(data[key])[:2000]}")
    images = data.get("usedImages", [])
    threads = data.get("threads", [])
    index = data.get("faultingThread", 0)
    thread = threads[index] if isinstance(index, int) and 0 <= index < len(threads) else {}
    lines.append(f"thread {index} queue {thread.get('queue')} name {thread.get('name')}")
    rows, pending = [], {}
    for number, frame in enumerate(thread.get("frames", [])[:80]):
        position = frame.get("imageIndex", -1)
        image = images[position] if 0 <= position < len(images) else {}
        offset = frame.get("imageOffset", 0)
        entry = table.get(str(image.get("uuid", "")).upper())
        if entry and isinstance(image.get("base"), int):
            pending.setdefault((entry[1], image["base"]), []).append((number, image["base"] + offset))
        rows.append([number, image.get("name", "?"), frame.get("symbol") or f"+{offset:#x}"])
    for (binary, base), items in pending.items():
        resolved = run(
            ["/usr/bin/xcrun", "atos", "-o", binary, "-arch", "arm64", "-l", hex(base), *[hex(a) for _, a in items]],
            check=False,
        ).splitlines()
        for (number, _), symbol in zip(items, resolved):
            rows[number][2] = symbol.strip()
    text = "\n".join(f"{row[0]}\t{row[1]}\t{row[2]}" for row in rows)
    lines.append(run(["/usr/bin/xcrun", "swift-demangle", "--simplified"], data=text.encode(), check=False))
    return "\n".join(lines)


def attribute(path, table, frames):
    header = {}
    try:
        header = json.loads(path.read_text(errors="replace").partition("\n")[0])
    except ValueError:
        pass
    slice_uuid = str(header.get("slice_uuid", "")).upper()
    promise = "TrayPromise" in frames and ("operationQueue" in frames or "fileNameForType" in frames)
    return {
        "report": path.name,
        "build_version": header.get("build_version"),
        "slice_uuid": slice_uuid,
        "build": table.get(slice_uuid, ("unknown",))[0],
        "captured": header.get("timestamp"),
        "promise_isolation_trap": promise,
        "file_coordination": "FileCoordination" in frames or "NSFileProviderXPCMessenger" in frames,
    }


def collect(label, before, table, wait):
    deadline = time.monotonic() + wait
    fresh = reports() - before
    while not fresh and time.monotonic() < deadline:
        time.sleep(1)
        fresh = reports() - before
    time.sleep(2 if fresh else 0)
    found = []
    for path in sorted(reports() - before):
        shutil.copy2(path, OUT / f"{label}-{path.name}")
        frames = symbolicate(path, table)
        (OUT / f"{label}-{path.stem}-frames.txt").write_text(frames)
        found.append(attribute(path, table, frames))
        note("CRASH", label, json.dumps(found[-1], sort_keys=True))
    return found


# Profile


def reset(extra=()):
    for name in ("Hotbar", "Problem Reporter", *extra):
        subprocess.run(["/usr/bin/pkill", "-x", name], check=False)
    time.sleep(1.5)
    for path in DATA:
        if path.is_dir() and not path.is_symlink():
            shutil.rmtree(path)
        elif path.exists() or path.is_symlink():
            path.unlink()
    subprocess.run(["/usr/bin/defaults", "delete", DOMAIN], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


def seed():
    run(["/usr/bin/defaults", "write", DOMAIN, "onboarding", "-string", "finished"])
    target = HOME / "Library/Application Support/Hotbar/library.json"
    target.parent.mkdir(mode=0o700, parents=True)
    target.write_bytes(FIXTURE)
    target.chmod(0o600)


def epoch(value):
    if isinstance(value, datetime):
        if value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        return round(value.timestamp(), 3)
    return value


def preferences():
    raw = subprocess.run(["/usr/bin/defaults", "export", DOMAIN, "-"], stdout=subprocess.PIPE, timeout=30, check=False).stdout
    try:
        data = plistlib.loads(raw) if raw else {}
    except Exception:  # noqa: BLE001
        data = {}
    return {key: epoch(data[key]) for key in KEYS if key in data}


# Loopback feed


class Contact(socketserver.BaseRequestHandler):
    def handle(self):
        event = {"wall": round(time.time(), 3), "mono": round(time.monotonic(), 3), "path": None, "status": None}
        self.server.record(event)
        sock = self.request
        sock.settimeout(10)
        data = b""
        try:
            while b"\r\n\r\n" not in data and len(data) < 65536:
                chunk = sock.recv(4096)
                if not chunk:
                    break
                data += chunk
        except OSError as error:
            event["error"] = repr(error)
        head = data.split(b"\r\n")
        request = head[0].decode("latin-1", "replace") if head else ""
        parts = request.split()
        event["request"] = request[:200]
        event["path"] = parts[1] if len(parts) >= 2 else None
        for line in head[1:]:
            name, _, value = line.partition(b":")
            if name.strip().lower() in (b"user-agent", b"host"):
                event[name.strip().lower().decode()] = value.strip().decode("latin-1")[:200]
        if parts[:2] == ["GET", "/appcast.xml"]:
            body, status, kind = self.server.appcast, "200 OK", "application/xml"
        else:
            body, status, kind = b"not served\n", "404 Not Found", "text/plain"
        head = (
            f"HTTP/1.1 {status}\r\nContent-Type: {kind}\r\nContent-Length: {len(body)}\r\n"
            "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        )
        try:
            sock.sendall(head.encode() + body)
            event["status"] = int(status.split()[0])
        except OSError as error:
            event["error"] = repr(error)
        note("CONTACT", json.dumps(event, sort_keys=True))


class Feed(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, appcast):
        self.appcast = appcast
        self.events = []
        self.lock = threading.Lock()
        super().__init__(("127.0.0.1", 41738), Contact)
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def record(self, event):
        with self.lock:
            event["n"] = len(self.events) + 1
            self.events.append(event)

    def between(self, start, end=float("inf")):
        with self.lock:
            return [dict(event) for event in self.events if start <= event["mono"] < end]


# Opt-out timing


class Driver:
    def __init__(self, probe, app, label):
        self.label = label
        self.log = (OUT / f"{label}-driver.txt").open("ab")
        self.proc = subprocess.Popen(
            [str(probe), "drive", str(app)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log
        )
        self.lines = queue.Queue()
        threading.Thread(target=self.pump, daemon=True).start()
        self.launched = self.expect("LAUNCHED", 40)
        self.launch_mono = time.monotonic()
        self.expect("READY", 20)

    def pump(self):
        for raw in self.proc.stdout:
            self.lines.put(raw.decode(errors="replace").rstrip("\n"))
        self.lines.put(None)

    def expect(self, prefix, timeout):
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise RuntimeError(f"{self.label}: no {prefix}")
            try:
                line = self.lines.get(timeout=remaining)
            except queue.Empty:
                continue
            if line is None:
                raise RuntimeError(f"{self.label}: driver ended before {prefix}")
            note("driver", self.label, line[:400])
            if line.startswith("ERR launch"):
                raise RuntimeError(f"{self.label}: {line}")
            if line.startswith(prefix):
                return line

    def send(self, command, timeout=45):
        sent = (round(time.time(), 3), round(time.monotonic(), 3))
        name = command.split()[0]
        try:
            self.proc.stdin.write((command + "\n").encode())
            self.proc.stdin.flush()
        except OSError as error:
            return {"command": command, "ok": False, "reply": repr(error), "sent": sent, "done": round(time.monotonic(), 3)}
        try:
            line = self.expect_reply(name, timeout)
        except RuntimeError as error:
            return {"command": command, "ok": False, "reply": str(error), "sent": sent, "done": round(time.monotonic(), 3)}
        ok = line.startswith("OK ")
        reply = line.split(" ", 2)[2] if line.count(" ") >= 2 else ""
        return {"command": command, "ok": ok, "reply": reply, "sent": sent, "done": round(time.monotonic(), 3)}

    def expect_reply(self, name, timeout):
        deadline = time.monotonic() + timeout
        while True:
            line = self.expect("", max(0.1, deadline - time.monotonic()))
            if line.startswith((f"OK {name}", f"ERR {name}")):
                return line

    def close(self):
        try:
            self.proc.stdin.close()
            self.proc.wait(timeout=20)
        except Exception:  # noqa: BLE001
            self.proc.kill()
        self.log.close()


def backdate(probe, seconds):
    line = run([probe, "backdate", str(seconds)], timeout=60).strip().splitlines()[-1]
    wall, mono = time.time(), time.monotonic()
    match = re.fullmatch(r"OK backdate ([0-9.]+) ([0-9.]+)", line)
    assert match, line
    stored = float(match.group(1))
    shown = run(["/usr/bin/defaults", "read", DOMAIN, "SULastCheckTime"], check=False).strip()
    return {"stored": stored, "wall": round(wall, 3), "mono": round(mono, 3), "defaults": shown, "ago": round(wall - stored, 3)}


def wait_until(mono):
    time.sleep(max(0.0, mono - time.monotonic()))


def wait_contact(feed, start, seconds):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if feed.between(start):
            time.sleep(1)
            return True
        time.sleep(0.25)
    return False


class Arm:
    def __init__(self, kind, probe, app, feed):
        self.kind, self.probe, self.app, self.feed = kind, probe, app, feed
        self.record = {"arm": kind, "phases": {}, "errors": []}
        self.driver = None

    def act(self, phase, command, timeout=45):
        reply = self.driver.send(command, timeout)
        self.record["phases"][phase]["commands"].append(reply)
        if not reply["ok"]:
            self.record["errors"].append(f"{phase} {command}: {reply['reply'][:300]}")
            note("ARM ERROR", self.kind, phase, command, reply["reply"][:300])
        return reply

    def begin(self, phase, clock=None):
        self.record["phases"][phase] = {"start": round(time.monotonic(), 3), "commands": [], "clock": clock}
        self.driver = Driver(self.probe, self.app, f"optout-{self.kind}-{phase}")
        self.record["phases"][phase]["launch"] = round(self.driver.launch_mono, 3)
        self.record["phases"][phase]["launched"] = self.driver.launched

    def end(self, phase):
        self.act(phase, "alive")
        self.act(phase, "quit")
        self.driver.close()
        self.driver = None
        time.sleep(2)
        entry = self.record["phases"][phase]
        entry["end"] = round(time.monotonic(), 3)
        entry["contacts"] = self.feed.between(entry["start"], entry["end"])
        entry["preferences"] = preferences()

    def consent(self):
        phase = "consent"
        self.begin(phase)
        self.act(phase, "settings")
        self.act(phase, "state")
        if self.kind == "default":
            time.sleep(20)
        else:
            reply = self.act(phase, "set 1")
            wait_contact(self.feed, reply["sent"][1], 25)
            time.sleep(5)
        shot(f"optout-{self.kind}-consent")
        self.act(phase, "texts")
        self.act(phase, "close")
        self.end(phase)

    def boundary(self):
        phase = "boundary"
        clock = backdate(self.probe, DAY - AHEAD)
        clock["boundary_wall"] = round(clock["stored"] + DAY, 3)
        clock["boundary_mono"] = round(clock["mono"] + (clock["stored"] + DAY - clock["wall"]), 3)
        self.begin(phase, clock)
        wait_until(clock["mono"] + 60)
        self.act(phase, "settings")
        if self.kind == "opt-out":
            self.act(phase, "set 0")
        else:
            self.act(phase, "state")
        shot(f"optout-{self.kind}-boundary-settings")
        self.act(phase, "close")
        wait_until(clock["boundary_mono"] + LEEWAY + TAIL)
        clock["observed_until_wall"] = round(time.time(), 3)
        clock["observed_until_mono"] = round(time.monotonic(), 3)
        self.end(phase)

    def overdue(self):
        phase = "overdue"
        clock = backdate(self.probe, DAY + OVERDUE)
        self.begin(phase, clock)
        quiet = self.driver.launch_mono + QUIET
        wait_until(quiet)
        self.record["phases"][phase]["quiet_until"] = round(quiet, 3)
        if self.kind == "enabled":
            self.act(phase, "settings")
            self.act(phase, "texts")
        else:
            reply = self.act(phase, "menucheck")
            wait_contact(self.feed, reply["sent"][1], 20)
            self.act(phase, "offered")
            shot(f"optout-{self.kind}-manual-offer")
            self.act(phase, "decline")
            self.act(phase, "state")
        self.act(phase, "close")
        self.end(phase)

    def run(self):
        note("arm", self.kind, "begins")
        reset()
        seed()
        for step in (self.consent, self.boundary, self.overdue):
            try:
                step()
            except Exception as error:  # noqa: BLE001
                self.record["errors"].append(f"{step.__name__}: {error!r}"[:600])
                note("ARM FAILED", self.kind, step.__name__, repr(error)[:300])
                traceback.print_exc()
                if self.driver:
                    self.driver.close()
                    self.driver = None
                break
        reset()
        self.record["verdict"] = judge(self.record)
        note("arm", self.kind, json.dumps(self.record["verdict"], sort_keys=True))
        return self.record


def replies(entry, command):
    return [c for c in entry.get("commands", []) if c["command"] == command]


def judge(record):
    kind, phases, failures = record["arm"], record["phases"], []

    def need(condition, reason):
        if not condition:
            failures.append(reason)

    need(not record["errors"], "driver errors")
    need(set(phases) == {"consent", "boundary", "overdue"}, "missing phases")
    if failures:
        return {"pass": False, "failures": failures}
    every = [event for entry in phases.values() for event in entry["contacts"]]
    need(all(event.get("path") == "/appcast.xml" for event in every), "a contact asked for something other than the feed")
    consent, boundary, overdue = phases["consent"], phases["boundary"], phases["overdue"]
    clock = boundary["clock"]
    edge = clock["boundary_mono"]
    early = [e for e in boundary["contacts"] if e["mono"] < edge - 1]
    late = [e for e in boundary["contacts"] if e["mono"] >= edge - 1]
    quiet = [e for e in overdue["contacts"] if e["mono"] < overdue["quiet_until"]]
    after = [e for e in overdue["contacts"] if e["mono"] >= overdue["quiet_until"]]
    result = {
        "consent_contacts": len(consent["contacts"]),
        "boundary_contacts_before": len(early),
        "boundary_contacts_after": len(late),
        "boundary_offsets_wall": [round(e["wall"] - clock["boundary_wall"], 3) for e in boundary["contacts"]],
        "boundary_observed_after_edge_s": round(clock["observed_until_mono"] - edge, 1),
        "overdue_contacts_quiet": len(quiet),
        "overdue_offsets_from_launch": [round(e["mono"] - overdue["launch"], 3) for e in quiet],
        "overdue_contacts_after_manual": len(after),
        "clock_drift_s": round((clock["observed_until_wall"] - clock["wall"]) - (clock["observed_until_mono"] - clock["mono"]), 3),
    }
    if kind == "enabled":
        need(len(consent["contacts"]) == 1, "opt-in did not cause exactly one passive check")
        need(not early, "checked before the 24-hour boundary")
        need(len(late) == 1, "no single due check at the boundary")
        need(all(-1 <= o <= LEEWAY + 5 for o in result["boundary_offsets_wall"]), "due check outside boundary + leeway")
        need(len(quiet) == 1 and result["overdue_offsets_from_launch"][0] <= 20, "no prompt check when overdue")
        need(boundary["preferences"].get("HotbarAutomaticUpdateChecks") == "allowed", "consent not kept")
    else:
        need(len(consent["contacts"]) == (1 if kind == "opt-out" else 0), "unexpected consent contacts")
        need(not boundary["contacts"], "contact after opting out or without consent")
        need(result["boundary_observed_after_edge_s"] >= LEEWAY + TAIL - 1, "boundary window too short")
        need(not quiet, "contact while off on an overdue relaunch")
        need(len(after) == 1, "manual check did not make exactly one request")
        need(all(c["ok"] for c in replies(overdue, "offered")), "manual offer not shown")
        need([c["reply"] for c in replies(overdue, "state")] == ["0"], "switch not off after the manual check")
        expected = "off" if kind == "opt-out" else None
        need(overdue["preferences"].get("HotbarAutomaticUpdateChecks") == expected, "consent changed by the manual check")
        if kind == "opt-out":
            need(replies(boundary, "set 0") and replies(boundary, "set 0")[0]["ok"], "opt-out not applied")
            need(abs(boundary["preferences"].get("SULastCheckTime", 0) - clock["stored"]) < 1.5,
                 "Sparkle recorded a check after opt-out")
    result["pass"] = not failures
    result["failures"] = failures
    return result


# Drops


class FsTrace:
    def __init__(self, label):
        self.label = label
        self.proc = None
        self.raw = ROOT / f"{label}-fs.raw"
        if subprocess.run(["/usr/bin/sudo", "-n", "/usr/bin/true"], check=False).returncode == 0:
            self.file = self.raw.open("wb")
            self.proc = subprocess.Popen(
                ["/usr/bin/sudo", "-n", "/usr/bin/fs_usage", "-w", "-f", "pathname", "Hotbar"],
                stdout=self.file,
                stderr=subprocess.STDOUT,
            )
            time.sleep(2)

    def stop(self):
        if not self.proc:
            return ["fs_usage unavailable"]
        self.proc.terminate()
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            subprocess.run(["/usr/bin/sudo", "-n", "/usr/bin/pkill", "-x", "fs_usage"], check=False)
        self.file.close()
        lines = [line for line in self.raw.read_text(errors="replace").splitlines() if "Quarterly" in line]
        (OUT / f"{self.label}-fs.txt").write_text("\n".join(lines) + "\n")
        self.raw.unlink()
        paths = set()
        for line in lines:
            match = re.search(r"(/\S.*?Quarterly notes\.txt)", line)
            if match:
                paths.add(match.group(1)[:300])
        return sorted(paths)[:20]


def drop_cell(label, app, target, probe, table):
    folder = ROOT / "run" / label
    shutil.rmtree(folder, ignore_errors=True)
    for path in (folder / "source", folder / "out", folder / f"drop-{label}"):
        path.mkdir(parents=True)
    source = folder / "source" / NAME
    source.write_bytes(b"".join(b"Hotbar tray control %03d %s\n" % (n, os.urandom(16).hex().encode()) for n in range(96)))
    reset(("TextEdit", "Mail", "Messages"))
    seed()
    before = reports()
    trace = FsTrace(label)
    note("begin", label)
    try:
        result = subprocess.run([str(probe), str(app), str(folder), target, str(OUT)], capture_output=True, timeout=240, check=False)
        out, err, code = result.stdout, result.stderr, result.returncode
    except subprocess.TimeoutExpired as expired:
        out, err, code = expired.stdout or b"", expired.stderr or b"", "timeout"
    paths = trace.stop()
    (OUT / f"{label}-probe.txt").write_bytes(out + b"\n--- stderr ---\n" + err[-300000:])
    found = [line for line in out.decode(errors="replace").splitlines() if line.startswith("RESULT ")]
    record = json.loads(found[-1][7:]) if found else {"error": f"no result, exit {code}"}
    record["label"] = label
    record["fs_paths"] = paths
    crashed = not record.get("survived") and record.get("released")
    record["crash_reports"] = collect(label, before, table, 40 if crashed else 6)
    shot(label)
    reset(("TextEdit", "Mail", "Messages"))
    record["outcome"] = outcome(label.split("-")[0], record)
    note("end", label, json.dumps({k: record.get(k) for k in ("outcome", "survived", "copied", "identical", "seen", "tray", "error", "surface")}, sort_keys=True))
    return record


def outcome(build, record):
    reports_here = [r for r in record.get("crash_reports", []) if r["build"] == build]
    if not record.get("prepared") or not record.get("released"):
        return "not exercised"
    if not record.get("survived"):
        traps = [r for r in reports_here if r["promise_isolation_trap"]]
        return "crash: promise isolation trap" if traps else "crash"
    if record.get("identical") or record.get("seen") or record.get("tray") == "empty":
        return "delivered, kept running"
    return "refused or no copy, kept running"


def matrix(builds, probe, table, budget):
    records = []
    for target in TARGETS:
        for name in ("beta", "update"):
            if name not in builds:
                continue
            if time.monotonic() - STARTED > budget:
                records.append({"label": f"{name}-{target}", "outcome": "skipped: job time budget"})
                continue
            try:
                records.append(drop_cell(f"{name}-{target}", builds[name], target, probe, table))
            except Exception as error:  # noqa: BLE001
                note("cell failed", name, target, repr(error)[:400])
                records.append({"label": f"{name}-{target}", "error": repr(error)[:400], "outcome": "harness error"})
    return records


# Entry points


def environment():
    for args in (
        ["/usr/bin/defaults", "write", "-g", "ApplePersistenceIgnoreState", "-bool", "true"],
        ["/usr/bin/defaults", "write", "-g", "NSQuitAlwaysKeepsWindows", "-bool", "false"],
    ):
        subprocess.run(args, check=False)
    screens = run(["/usr/sbin/system_profiler", "SPDisplaysDataType"], check=False, timeout=60)
    return {
        "macos": platform.mac_ver()[0],
        "build": run(["/usr/bin/sw_vers", "-buildVersion"], check=False).strip(),
        "xcode": " ".join(run(["/usr/bin/xcodebuild", "-version"], check=False).split()),
        "built_here": (ROOT / "pair").is_dir(),
        "python": sys.version.split()[0],
        "resolution": re.findall(r"Resolution: (.+)", screens)[:2],
        "sudo": subprocess.run(["/usr/bin/sudo", "-n", "/usr/bin/true"], check=False).returncode == 0,
        "mail": Path("/System/Applications/Mail.app").is_dir(),
        "messages": Path("/System/Applications/Messages.app").is_dir(),
    }


def optout_checks(builds, probes, appcast):
    feed = Feed(appcast)
    note("loopback feed on 127.0.0.1:41738", sha(appcast))
    arms = []
    if probes.get("OptOut") and "update" in builds and appcast:
        for kind in ARMS:
            arms.append(Arm(kind, probes["OptOut"], builds["update"], feed).run())
    else:
        note("opt-out timing skipped")
    summary = {"optout": arms, "contacts_total": len(feed.between(0))}
    summary["contacts_outside_phases"] = [
        e for e in feed.between(0)
        if not any(p["start"] <= e["mono"] < p.get("end", 0) for a in arms for p in a["phases"].values())
    ]
    feed.shutdown()
    feed.server_close()
    return summary


def report(summary):
    if "optout" in summary:
        print("\n=== opt-out timing ===", flush=True)
        for arm in summary["optout"]:
            print(arm["arm"], json.dumps(arm["verdict"], sort_keys=True), flush=True)
        print("contacts outside phases:", len(summary["contacts_outside_phases"]), flush=True)
    if "drops" in summary:
        print("\n=== drops ===", flush=True)
        for cell in summary["drops"]:
            reports_here = [(r["build"], r["build_version"], r["promise_isolation_trap"]) for r in cell.get("crash_reports", [])]
            print(cell["label"], "|", cell.get("outcome"), "| tray", cell.get("tray"), "| surface", cell.get("surface"),
                  "| error", cell.get("error"), "| reports", reports_here, flush=True)


def build():
    preflight()
    OUT.mkdir(parents=True, exist_ok=True)
    APPS.mkdir(parents=True)
    note("launch check builds on macOS", platform.mac_ver()[0], "python", sys.version.split()[0])
    probes = {name: compile_probe(name, f"{name}.swift") for name in ("OptOut", "DropProbe")}
    if not any(probes.values()):
        raise SystemExit("neither probe compiled")
    rehearsal = rehearsal_module()
    builds = {}
    try:
        builds["update"] = build_pair(rehearsal)
    except Exception as error:  # noqa: BLE001
        note("update build failed", repr(error)[:400])
    try:
        builds["beta"] = build_beta()
    except Exception as error:  # noqa: BLE001
        note("beta build failed", repr(error)[:400])
    facts = {"environment": environment(), "identity": identity(builds), "probes": sorted(k for k, v in probes.items() if v)}
    (APPS / "build.json").write_text(json.dumps(facts, indent=2, sort_keys=True) + "\n")
    (OUT / "build.json").write_text(json.dumps(facts, indent=2, sort_keys=True) + "\n")
    print(json.dumps(facts, indent=2, sort_keys=True), flush=True)
    if not builds:
        raise SystemExit("no builds")
    run(["/usr/bin/ditto", "-c", "-k", "--keepParent", APPS, TEMP / "launch-apps.zip"])


def unpack(archive):
    preflight()
    OUT.mkdir(parents=True, exist_ok=True)
    ROOT.mkdir(parents=True)
    note("launch checks on macOS", platform.mac_ver()[0], "python", sys.version.split()[0])
    run(["/usr/bin/ditto", "-x", "-k", archive, ROOT])
    builds = {name: APPS / name / "Hotbar.app" for name in ("beta", "update") if (APPS / name / "Hotbar.app").is_dir()}
    probes = {name: APPS / name for name in ("OptOut", "DropProbe") if (APPS / name).is_file()}
    summary = {
        "environment": environment(),
        "built": json.loads((APPS / "build.json").read_text()) if (APPS / "build.json").exists() else None,
        "identity": identity(builds),
        "settings": {"day": DAY, "ahead": AHEAD, "leeway": LEEWAY, "tail": TAIL, "overdue": OVERDUE, "quiet": QUIET},
    }
    for path in sorted(reports()):
        note("preexisting report", path.name)
    return builds, probes, summary


def finish(summary, name):
    (OUT / name).write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")
    report(summary)


def main():
    assert sys.platform == "darwin" and platform.machine() == "arm64", "Apple silicon runner"
    assert os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted", "hosted runner"
    assert sys.flags.isolated and sys.flags.dont_write_bytecode, "python -IB"
    if sys.argv[1:] == ["build"]:
        build()
    elif len(sys.argv) == 3 and sys.argv[1] == "optout":
        builds, probes, summary = unpack(Path(sys.argv[2]))
        appcast = (APPS / "feed/appcast.xml").read_bytes() if (APPS / "feed/appcast.xml").exists() else b""
        summary.update(optout_checks(builds, probes, appcast))
        finish(summary, "summary-optout.json")
    elif len(sys.argv) == 3 and sys.argv[1] == "drops":
        builds, probes, summary = unpack(Path(sys.argv[2]))
        table = uuids(builds)
        summary["drops"] = matrix(builds, probes["DropProbe"], table, 32 * 60) if probes.get("DropProbe") else []
        finish(summary, "summary-drops.json")
    else:
        raise SystemExit("usage: checks.py build | optout <archive> | drops <archive>")
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    raise SystemExit(main())
