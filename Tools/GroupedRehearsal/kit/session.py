"""Hosted-only grouped 19 to 20 transactions. All observations and content stay in the disposable profile."""

import json
import os
import plistlib
import re
import select
import shutil
import stat
import subprocess
import zipfile
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
from time import monotonic, monotonic_ns, time
from types import SimpleNamespace

import rehearsal

import boundary
import push
from boundary import APP, HOME, LIBRARY, file_bytes, sha
from consumer import capture, check, unique
from listener import Counted, listening
from receiver import CONTACTS, Stop

PORTUGUESE = (
    "launch",
    "setup",
    "offer",
    "available",
    "decline",
    "declined",
    "retry",
    "ready",
    "install",
    "downloading",
    "relaunch",
    "reopen",
    "current",
    "done",
    "quit",
    "settled",
)
POPULATED = (
    "launch",
    "setup",
    "shortcuts",
    "offer",
    "available",
    "decline",
    "declined",
    "retry",
    "ready",
    "park",
    "blocked",
    "copy",
    "unblocked",
    "install",
    "downloading",
    "relaunch",
    "reopen",
    "current",
    "done",
    "companion",
    "quit",
    "settled",
)
SCENARIOS = {"portuguese": PORTUGUESE, "populated": POPULATED}
IDENTITY_CHECKS = frozenset(
    {
        "instances",
        "running",
        "launched",
        "bundle-id",
        "bundle-url",
        "executable-url",
        "ax-root",
        "process-start",
        "code",
        "elsewhere",
    }
)
DOMAIN = "app.hotbar.Hotbar"
APP_DATA = (
    LIBRARY.parent,
    HOME / "Library/Caches/app.hotbar.Hotbar",
    HOME / "Library/HTTPStorages/app.hotbar.Hotbar",
    HOME / "Library/Saved Application State/app.hotbar.Hotbar.savedState",
)


def shortcut(key, modifiers):
    return {"keyCode": key, "modifiers": modifiers}


def page(id, title, apps, key=None, colorway=None):
    entry = {"id": id, "title": title, "items": [{"bundleID": b, "path": p} for b, p in apps]}
    if key is not None:
        entry["shortcut"] = shortcut(key, 5)
    if colorway is not None:
        entry["colorway"] = colorway
    return entry


DAILY = "2F1C6A4E-7B0D-4E8A-9C35-6D2B1F0E8A71"
WRITING = "8C4D2B19-3E6F-4A57-B1D0-9E7C5A3F2B64"
NUMBERS = "5E9A7C3D-1B2F-4D68-8A40-C6E1D3B5F927"
TOOLS = "B7E3F150-6C8A-4B29-9D1E-2A4F6C8E0D35"
SYSTEM = "/System/Applications/"
LIBRARY_FIXTURE = {
    "schema": 2,
    "pages": [
        page(
            DAILY,
            "Daily",
            [
                ("com.apple.Notes", SYSTEM + "Notes.app"),
                ("com.apple.iCal", SYSTEM + "Calendar.app"),
                ("com.apple.Preview", SYSTEM + "Preview.app"),
            ],
            0x12,
        ),
        page(
            WRITING,
            "Writing",
            [("com.apple.TextEdit", SYSTEM + "TextEdit.app"), ("com.apple.Stickies", SYSTEM + "Stickies.app")],
            0x13,
            "ember",
        ),
        page(
            NUMBERS,
            "Numbers",
            [("com.apple.calculator", SYSTEM + "Calculator.app"), ("com.apple.Chess", SYSTEM + "Chess.app")],
            0x14,
        ),
        page(
            TOOLS,
            "Tools",
            [
                ("com.apple.Terminal", SYSTEM + "Utilities/Terminal.app"),
                ("com.apple.ActivityMonitor", SYSTEM + "Utilities/Activity Monitor.app"),
            ],
        ),
    ],
    "settings": {
        "companionPages": {"com.apple.Chess": NUMBERS, "com.apple.TextEdit": WRITING},
        "globalShortcuts": True,
        "icon": "fern",
        "numberKeys": True,
        "opacity": 0.8,
        "pinned": False,
        "placement": {"kind": "screenCentre"},
        "stayOpen": "standard",
    },
    "toggleShortcut": shortcut(0x31, 6),
}
FIXTURE = (
    json.dumps(LIBRARY_FIXTURE, indent=2, sort_keys=True, separators=(",", " : "))
    .replace("/", "\\/")
    .encode("ascii")
)


def profile(raw, title="Untitled"):
    data = json.loads(raw, object_pairs_hook=unique)
    check(
        set(data) == {"schema", "pages", "settings"} and type(data["schema"]) is int and data["schema"] == 2,
        "schema",
    )
    check(type(data["pages"]) is list and len(data["pages"]) == 1, "page count")
    entry = data["pages"][0]
    check(
        set(entry) == {"id", "title", "items"}
        and re.fullmatch("[A-F0-9]{8}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{12}", entry["id"])
        and entry["title"] == title
        and entry["items"] == [],
        "synthetic page",
    )
    expected = {
        "icon": "tide",
        "placement": {"kind": "screenCentre"},
        "stayOpen": "standard",
        "opacity": 0.65,
        "globalShortcuts": True,
        "numberKeys": False,
        "pinned": False,
    }
    check(json.dumps(data["settings"], sort_keys=True) == json.dumps(expected, sort_keys=True), "setup choices")
    return raw


def populated(raw):
    check(raw == FIXTURE and json.loads(raw, object_pairs_hook=unique) == LIBRARY_FIXTURE, "populated library")
    return raw


class Tray:
    NAME = "Quarterly notes.txt"

    def __init__(self, folder):
        self.folder = folder
        for path in (folder, folder / "source", folder / "out"):
            path.mkdir(mode=0o700)
        self.data = b"".join(b"Hotbar tray %03d %s\n" % (n, os.urandom(24).hex().encode()) for n in range(128))
        self.source = folder / "source" / self.NAME
        with self.source.open("xb") as file:
            file.write(self.data)
        self.source.chmod(0o600)
        self.identity = self.inode(self.source)

    @staticmethod
    def inode(path):
        info = path.lstat()
        return (
            info.st_dev,
            info.st_ino,
            info.st_size,
            info.st_mtime_ns,
            info.st_nlink,
            stat.S_IFMT(info.st_mode),
        )

    def original(self):
        check(self.inode(self.source) == self.identity and file_bytes(self.source) == self.data, "tray source")

    def waiting(self):
        self.original()
        check(not any((self.folder / "out").iterdir()), "early tray copy")

    def copied(self):
        self.original()
        out = self.folder / "out"
        check([entry.name for entry in out.iterdir()] == [self.NAME], "one tray copy")
        copy = out / self.NAME
        check(
            file_bytes(copy) == self.data
            and self.inode(copy)[1] != self.identity[1]
            and stat.S_ISREG(copy.lstat().st_mode),
            "intact tray copy",
        )
        return True


def run_checked(*command, cwd=None, timeout=60):
    return subprocess.run(
        command,
        cwd=cwd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=True,
        timeout=timeout,
    ).stdout


def verify_app(app, build, public, document, pins):
    details = rehearsal.run("/usr/bin/codesign", "-dv", "--verbose=4", app)
    (team,) = re.findall(r"^TeamIdentifier=([A-Z0-9]{10})$", details, re.MULTILINE)
    (cdhash,) = re.findall(r"^CDHash=([a-f0-9]{40})$", details, re.MULTILINE)
    check(sha(team.encode()) == pins["team"], "team fingerprint")
    check(cdhash == document[{"19": "a_cdhash", "20": "b_cdhash"}[build]], "code hash")
    args = SimpleNamespace(app=app, build=build, team=team, public_key=public)
    rehearsal.verify(args)
    targets = rehearsal.check_layout(app, build, rehearsal.public_key(public))
    check(len(targets) == 6 and targets[-1] == app, "nested code")
    for target in targets:
        with TemporaryDirectory(dir=public.parent) as scratch:
            run_checked("/usr/bin/codesign", "--display", "--extract-certificates", target, cwd=scratch)
            check(sha(file_bytes(Path(scratch) / "codesign0")) == pins["leaf"], "signing certificate")
        entitlements = run_checked("/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", target)
        check(not entitlements or plistlib.loads(entitlements) == {}, "unexpected entitlements")
    run_checked("/usr/bin/syspolicy_check", "distribution", app)
    binary = file_bytes(app / "Contents/MacOS/Hotbar")
    check(b"http://127.0.0.1:41738/appcast.xml" in binary and b"updates.gethotbar.app" not in binary, "mode")
    return team


def verify_input(root, payload, document):
    for name in ("appcast.xml", "Hotbar-19.zip", "Hotbar.zip", "Hotbar.sig", "test-public.txt"):
        with (root / name).open("xb") as file:
            file.write(payload[name])
        check(file_bytes(root / name) == payload[name], "verification bytes")
    public = root / "test-public.txt"
    args = SimpleNamespace(
        command="verify-feed",
        first="19",
        second="20",
        public_key=public,
        archive=root / "Hotbar.zip",
        signature=root / "Hotbar.sig",
        appcast=root / "appcast.xml",
        sha256=document["b_sha"],
    )
    check(rehearsal.feed(args) == (document["feed_sha"], document["b_sha"]), "feed identity")
    bad_zip, bad_xml = root / "corrupt.zip", root / "corrupt.xml"
    bad_zip.write_bytes(payload["Hotbar.zip"] + b"\0")
    bad_xml.write_bytes(b"!" + payload["appcast.xml"])
    for replacement, expected in (
        ({"archive": bad_zip}, "Not the approved ZIP"),
        ({"appcast": bad_xml}, "Feed differs from the expected item"),
        ({"first": "20"}, "Refusing a downgrade or repeat"),
        ({"first": "21"}, "Refusing a downgrade or repeat"),
    ):
        try:
            rehearsal.feed(SimpleNamespace(**(vars(args) | replacement)))
        except SystemExit as refusal:
            check(str(refusal) == expected, "unexpected negative control")
        else:
            raise Stop("invalid feed accepted")
    return public


def check_archive(archive):
    framework = "Hotbar.app/Contents/Frameworks/Sparkle.framework/"
    links = {framework + "Versions/Current": b"B"}
    for leaf in ("Resources", "Sparkle", "Autoupdate", "Updater.app", "XPCServices"):
        links[framework + leaf] = ("Versions/Current/" + leaf).encode()
    with zipfile.ZipFile(archive) as package:
        paths = set()
        total = 0
        for entry in package.infolist():
            name = entry.filename.rstrip("/")
            key = name.casefold()
            check(
                name
                and name == str(Path(name))
                and ".." not in Path(name).parts
                and "\\" not in name
                and ":" not in name
                and entry.orig_filename == entry.filename
                and (
                    name.startswith(("Hotbar.app/", "__MACOSX/Hotbar.app/"))
                    or name in ("Hotbar.app", "__MACOSX", "__MACOSX/Hotbar.app", "__MACOSX/._Hotbar.app")
                )
                and key not in paths
                and not entry.flag_bits & 1,
                "app archive paths",
            )
            paths.add(key)
            total += entry.file_size
            check(total <= 512 * 1024 * 1024, "expanded size")
            kind = stat.S_IFMT(entry.external_attr >> 16)
            if kind == stat.S_IFLNK:
                check(
                    name in links and entry.file_size < 128 and package.read(entry) == links[name], "app link"
                )
            else:
                check(kind in (0, stat.S_IFREG, stat.S_IFDIR) and name not in links, "file type")
        for name in links:
            key = name.casefold()
            check(key in paths and not any(p.startswith(key + "/") for p in paths), "framework topology")


def extract(archive, folder):
    check_archive(archive)
    folder.mkdir(mode=0o700)
    run_checked("/usr/bin/ditto", "-x", "-k", archive, folder)
    app = folder / "Hotbar.app"
    check(list(folder.iterdir()) == [app] and app.resolve(strict=True) == app and app.is_dir(), "one app")
    return app


def binding_unit(authority):
    return f'extension Functional {{ static let authorityDigest = "{sha(authority)}" }}\n'.encode("ascii")


def compile_controller(root, authority, controller_sha):
    check(push.controller_digest() == controller_sha, "reviewed source")
    sources = [push.ROOT / path for path in push.RUNTIME if path.endswith(".swift")]
    binding = root / "ManagedBinding.swift"
    wire = binding_unit(authority)
    with binding.open("xb") as f:
        f.write(wire)
    executable = root / "ManagedController"
    check(not os.path.lexists(executable) and file_bytes(binding) == wire, "private target")
    run_checked(
        "/usr/bin/xcrun",
        "swiftc",
        "-parse-as-library",
        "-swift-version",
        "6",
        "-target",
        "arm64-apple-macos26.0",
        "-module-cache-path",
        root / "modules",
        "-j",
        "1",
        *sources,
        binding,
        "-o",
        executable,
        cwd=root,
        timeout=180,
    )
    check(push.controller_digest() == controller_sha and file_bytes(binding) == wire, "stable compiler inputs")
    check(os.access(executable, os.X_OK) and executable.stat().st_uid == os.geteuid(), "private executable")
    digest = sha(file_bytes(executable))
    check(run_checked("/usr/bin/lipo", "-archs", executable).strip() == b"arm64", "controller architecture")
    run_checked("/usr/bin/codesign", "--verify", "--strict", executable)
    return Native(executable, authority, digest)


class Native:
    def __init__(self, executable, authority, digest):
        self.executable = executable
        self.authority = authority + b"\n"
        self.digest = digest
        self.process = None

    def executable_path(self):
        check(sha(file_bytes(self.executable)) == self.digest, "native executable")
        return self.executable

    def inspect(self, mode, message=b""):
        response = subprocess.run(
            [self.executable_path(), mode],
            input=self.authority + message,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=8,
            check=True,
        )
        check(0 < len(response.stdout) < 1024 and response.stdout.count(b"\n") == 1, "probe message")
        return response.stdout

    def probe(self, text):
        return self.inspect("probe", text.encode() + b"\n")

    def finished(self, scenario):
        raw = self.inspect("finished", scenario.encode() + b"\n")
        return json.loads(raw, object_pairs_hook=unique) == {"result": "finished"}

    @contextmanager
    def drive(self, scenario, folder=None):
        check(scenario in SCENARIOS, "scenario")
        check(self.process is None or self.process.returncode == 0, "single start")
        extra = b""
        if scenario == "populated":
            check(folder is not None and folder.is_absolute() and "\n" not in str(folder), "tray folder")
            extra = str(folder).encode() + b"\n"
        with subprocess.Popen(
            [self.executable_path(), scenario],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            bufsize=0,
        ) as proc:
            self.process = proc
            try:
                assert proc.stdin is not None and proc.stdout is not None
                preamble = self.authority + extra
                check(proc.stdin.write(preamble) == len(preamble), "native preamble")
                yield
                proc.stdin.close()
                check(proc.wait(5) == 0 and proc.stdout.read(1) == b"", "controller exit")
            finally:
                if proc.poll() is None:
                    if proc.stdin is not None:
                        proc.stdin.close()
                    try:
                        proc.wait(1)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(5)

    def exchange(self, name):
        proc = self.process
        assert proc is not None and proc.stdin is not None and proc.stdout is not None
        check(proc.poll() is None, "native controller ended")
        return self.dialogue(proc.stdin, proc.stdout, name)

    @staticmethod
    def dialogue(commands, responses, name):
        line = name.encode() + b"\n"
        check(commands.write(line) == len(line), "one command")
        limits = {"setup": 90, "relaunch": 95, "downloading": 7, "shortcuts": 30, "park": 45, "blocked": 30}
        limits |= {"copy": 45, "companion": 45}
        deadline = monotonic() + limits.get(name, 20)
        raw = bytearray()
        while not raw.endswith(b"\n"):
            timeout = deadline - monotonic()
            check(timeout > 0 and select.select([responses], [], [], timeout)[0], "native timeout")
            chunk = os.read(responses.fileno(), 1024)
            check(chunk and len(raw) + len(chunk) < 1024, "native response")
            raw.extend(chunk)
        check(raw.count(b"\n") == 1, "unexpected output")
        return bytes(raw)


class Contradiction(Stop):
    pass


class Restarts:
    def __init__(self, steps):
        self.steps = steps
        self.history: list[dict] = []
        self.windows = None
        self.release_wall: float | None = None

    def size(self, step):
        index = self.steps.index(step)
        return 4 if index >= self.steps.index("quit") else 3 if index >= self.steps.index("relaunch") else 1

    def record(self, step, pid, stamp, trail: list[dict], windows, released, issued):
        check(type(trail) is list and trail[: len(self.history)] == self.history, "lost events")
        last = 0
        launches = set()
        for row in trail:
            kind = row["kind"]
            check(kind in ("launch", "exit") and type(row["pid"]) is int and row["pid"] > 1, "unresolved event")
            check(type(row["at"]) is int and last < row["at"] <= stamp, "event order")
            last = row["at"]
            if kind == "launch":
                check(
                    set(row) == {"kind", "pid", "at", "birth"}
                    and type(row["birth"]) in (int, float)
                    and 0 < row["birth"] < float("inf"),
                    "unresolved launch",
                )
                launches.add((row["pid"], row["birth"]))
            else:
                check(set(row) == {"kind", "pid", "at"}, "unresolved exit")
        if len(launches) > 2:
            raise Contradiction("extra launch")
        size = self.size(step)
        check(
            [r["kind"] for r in trail] == ["launch", "exit", "launch", "exit"][:size],
            "missing or duplicate event",
        )
        if step == "launch":
            check(issued < trail[0]["at"], "preexisting launch")
        check(trail[0 if size == 1 else 2]["pid"] == pid, "event and observed process differ")
        if size >= 3:
            check(
                trail[1]["pid"] == trail[0]["pid"] != trail[2]["pid"] and 0 < released < trail[1]["at"],
                "unconfirmed replacement",
            )
            check(self.release_wall is not None and trail[2]["birth"] > self.release_wall, "launch timing")
        if size == 4:
            check(trail[3]["pid"] == pid, "exit identity")
            if step == "quit":
                check(issued < trail[3]["at"], "exit before quit")
        if step == "reopen":
            check(windows in ("none", "generalListed", "otherListed"), "unknown pre-menu windows")
            self.windows = windows
        else:
            check(windows is None, "unexpected window observation")
        self.history = trail

    def verify(self, first, second):
        check(len(self.history) == 4 and self.windows is not None, "incomplete coverage")
        for event, sample in ((self.history[0], first), (self.history[2], second)):
            check((event["pid"], event["birth"]) == (sample.pid, sample.launched), "unbound signed sample")


class Session:
    def __init__(self, meter, native, scenario):
        self.meter = meter
        self.native = native
        self.scenario = scenario
        self.steps = SCENARIOS[scenario]
        self.events = {}
        self.pid = None
        self.stage = "launch"
        self.identity: str | None = None
        self.restarts = Restarts(self.steps)

    def early_delivery(self, attempts):
        return any(
            a.route == "zip"
            and a.outcome == "written"
            and a.end > 0
            and a.end
            < max(self.events.get("install", 0), self.events.get("downloading", 0), self.meter.released)
            for a in attempts
        )

    def incomplete(self):
        attempts = self.meter.attempts
        if self.early_delivery(attempts):
            return {"result": "confirmed-failure"}
        result = {
            "result": "incomplete",
            "scenario": self.scenario,
            "stage": self.stage,
            "connections": len(attempts),
        }
        if self.identity is not None:
            result["identity"] = self.identity
        if any(a.action in self.events and a.start <= self.events[a.action] for a in attempts):
            result["reason"] = "contact-before-or-at-action-return"
        elif any(a.route == "zip" and a.held and not self.meter.released for a in attempts):
            result["reason"] = "download-held-not-released"
        elif any(not a.complete() for a in attempts):
            result["reason"] = "unexpected-or-incomplete-contact"
        return result

    def step(self, name):
        self.stage = name
        check(len(self.events) < len(self.steps) and name == self.steps[len(self.events)], "once and in order")
        with self.meter.lock:
            self.meter.require(not self.meter.stopped)
        if name in CONTACTS:
            self.meter.begin(name)
        issued = monotonic_ns()
        raw = self.native.exchange(name)
        received = monotonic_ns()
        signal = json.loads(raw, object_pairs_hook=unique)
        if type(signal) is dict and set(signal) == {"stop", "check"}:
            label = signal["check"]
            check(
                signal["stop"] == "identity" and type(label) is str and label in IDENTITY_CHECKS, "wrong event"
            )
            self.identity = label
            raise Stop("native identity")
        fields = {"step", "pid", "returned", "history"}
        if name == "reopen":
            fields.add("windows")
        check(set(signal) == fields and signal["step"] == name, "wrong event")
        pid, stamp = signal["pid"], signal["returned"]
        check(
            type(pid) is int and pid > 1 and type(stamp) is int and issued < stamp <= received,
            "identity or clock",
        )
        if name == "launch":
            self.pid = pid
        if name == "relaunch":
            check(pid != self.pid, "same PID")
            self.pid = pid
        check(pid == self.pid, "PID changed")
        self.restarts.record(
            name, pid, stamp, signal["history"], signal.get("windows"), self.meter.released, issued
        )
        self.events[name] = stamp
        if name in CONTACTS:
            self.meter.confirm(name, stamp)
        return pid

    def sample(self, approved, saved, read_library, previous=None):
        if read_library() != saved:
            raise Contradiction("changed library")

        def checked_probe(request):
            raw = self.native.probe(request)
            sample = json.loads(raw, object_pairs_hook=unique)
            if (
                sample.get("build") in ("19", "20") and sample["build"] != ("19" if previous is None else "20")
            ) or (
                re.fullmatch("[0-9a-f]{64}", sample.get("librarySHA256", ""))
                and sample["librarySHA256"] != sha(saved)
            ):
                raise Contradiction("observed build or library changed")
            return raw

        result = capture(checked_probe, approved, saved, previous)
        if read_library() != saved or result.consent != "unset":
            raise Contradiction("changed library or consent")
        return result

    def offer(self, approved, saved, read_library, a):
        self.step("offer")
        self.meter.wait_for(1)
        self.step("available")
        self.meter.quiet(1)
        self.step("decline")
        self.step("declined")
        self.meter.quiet(1)
        self.step("retry")
        self.meter.wait_for(2)
        self.step("ready")
        before = self.sample(approved, saved, read_library)
        check(before.pid == a and before.consent == "unset", "A before install")
        return before

    def install(self, approved, saved, read_library, a, before):
        self.step("install")
        self.meter.wait_for(3, held=True)
        self.step("downloading")
        self.meter.release(self.events["downloading"])
        self.restarts.release_wall = time()
        self.meter.wait_for(3)
        b = self.step("relaunch")
        after = self.sample(approved, saved, read_library, a)
        check(
            after.pid == b and before.launched < after.launched and after.consent == "unset",
            "automatic replacement",
        )
        self.step("reopen")
        self.meter.quiet(3)
        self.step("current")
        self.meter.wait_for(4)
        self.step("done")
        self.meter.quiet(4)
        final = self.sample(approved, saved, read_library, a)
        check(final.pid == b and final.launched == after.launched and final.consent == "unset", "stable B")
        return after, final

    def interact(self, approved, read_library, tray=None):
        a = self.step("launch")
        self.meter.quiet(0)
        self.step("setup")
        self.meter.quiet(0)
        if self.scenario == "portuguese":
            saved = profile(read_library(), "Sem título")
        else:
            saved = populated(read_library())
            self.step("shortcuts")
            self.meter.quiet(0)
        before = self.offer(approved, saved, read_library, a)
        if self.scenario == "populated":
            if tray is None:
                raise Stop("tray fixture")
            tray.waiting()
            self.step("park")
            self.meter.quiet(2)
            tray.waiting()
            self.step("blocked")
            self.meter.quiet(2)
            tray.waiting()
            self.step("copy")
            self.meter.quiet(2)
            tray.copied()
            self.step("unblocked")
            self.meter.quiet(2)
        after, final = self.install(approved, saved, read_library, a, before)
        if self.scenario == "populated":
            self.step("companion")
            self.meter.quiet(4)
        self.step("quit")
        self.meter.quiet(4)
        self.step("settled")
        return saved, before, after, final

    def evidence(self, attempts, saved, before, after, final, persisted):
        e = self.events
        if self.early_delivery(attempts) or (before.build, after.build, final.build) != ("19", "20", "20"):
            raise Contradiction("delivery or build")
        if saved != persisted or any(s.librarySHA256 != sha(saved) for s in (before, after, final)):
            raise Contradiction("changed library")
        self.restarts.verify(before, after)
        check(
            tuple(e) == self.steps and all(x < y for x, y in zip(tuple(e.values()), tuple(e.values())[1:])),
            "events",
        )
        check(
            tuple(a.action for a in attempts) == CONTACTS
            and tuple(a.route for a in attempts) == ("feed", "feed", "zip", "feed"),
            "request order",
        )
        check(
            all(
                a.outcome == "written" and 0 < e[a.action] == a.dispatched < a.start <= a.end for a in attempts
            ),
            "pre-action or incomplete contact",
        )
        first, retry, install, current = attempts
        held = e["unblocked"] if self.scenario == "populated" else before.sampled
        last = e["companion"] if self.scenario == "populated" else final.sampled
        check(
            first.end < e["available"] < e["decline"] < e["declined"] < retry.dispatched
            and retry.end < e["ready"] < before.sampled <= held < install.dispatched
            and install.start
            <= install.held
            < self.meter.download_seen
            == e["downloading"]
            < self.meter.released
            <= install.end
            and install.end < e["relaunch"] < after.sampled < e["reopen"] < current.dispatched
            and current.end < e["done"] < final.sampled <= last < e["quit"],
            "contact ordering",
        )
        if self.scenario == "populated":
            check(before.sampled < e["park"] and final.sampled < e["companion"], "populated ordering")
        check(
            before.build == "19"
            and after.build == final.build == "20"
            and before.pid != after.pid == final.pid
            and before.launched < after.launched == final.launched,
            "handover",
        )
        check(
            all(s.consent == "unset" and s.librarySHA256 == sha(saved) for s in (before, after, final)),
            "preserved state",
        )
        if self.scenario == "portuguese":
            check(profile(saved, "Sem título") == persisted, "portuguese library")
        else:
            check(populated(saved) == persisted, "populated library")
        return evidence(self.scenario)


def evidence(scenario):
    common = {
        "feeds": 3,
        "archives": 1,
        "declined_without_download": True,
        "held_for_downloading": True,
        "automatic": "off",
        "handover": "new-signed-process",
        "recheck": "current",
        "quit": "normal",
    }
    if scenario == "portuguese":
        return common | {"language": "pt-BR", "setup": "onboarding", "library": "identical"}
    return common | {
        "language": "en",
        "library": "identical-populated",
        "shortcuts": "pages-opened-before-and-after",
        "companion": "paired-page-after-update",
        "tray": "blocked-until-copied",
        "copy": "identical",
    }


def reset_account():
    for path in (APP, *APP_DATA):
        if not os.path.lexists(path):
            continue
        check(not path.is_symlink() and path.resolve(strict=True) == path, "app data")
        if path.is_dir():
            shutil.rmtree(path)
        else:
            path.unlink()
    run_checked("/usr/bin/defaults", "delete", DOMAIN)
    check(not any(os.path.lexists(path) for path in (APP, *APP_DATA)), "reset account")


def seed(scenario):
    if scenario == "portuguese":
        run_checked("/usr/bin/defaults", "write", DOMAIN, "AppleLanguages", "-array", "pt-BR")
        return
    for entry in LIBRARY_FIXTURE["pages"]:
        for item in entry["items"]:
            check(Path(item["path"]).is_dir(), "fixture app")
    run_checked("/usr/bin/defaults", "write", DOMAIN, "onboarding", "-string", "finished")
    LIBRARY.parent.mkdir(mode=0o700)
    with LIBRARY.open("xb") as file:
        file.write(FIXTURE)
    LIBRARY.chmod(0o600)


def exercise(scenario, root, archive, native, approved, payload, public, document, pins, current):
    def read_library():
        return file_bytes(LIBRARY, 1024 * 1024)

    tray = Tray(root / "tray") if scenario == "populated" else None
    seed(scenario)
    app = extract(archive, root / scenario)
    check(verify_app(app, "19", public, document, pins) == approved.team, "same team")
    APP.parent.mkdir(mode=0o700, exist_ok=True)
    check(APP.parent.resolve(strict=True) == APP.parent and not os.path.lexists(APP), "empty destination")
    app.rename(APP)
    check(os.access(APP, os.W_OK) and os.access(APP.parent, os.W_OK), "writable app")
    verify_app(APP, "19", public, document, pins)
    meter = Counted(approved, payload)
    session = Session(meter, native, scenario)
    current.append(session)
    with listening(meter, payload):
        with native.drive(scenario, tray and tray.folder):
            observations = session.interact(approved, read_library, tray)
        check(native.finished(scenario), "final preferences")
        persisted = read_library()
    attempts = meter.close()
    session.stage = "installed-copy"
    verify_app(APP, "20", public, document, pins)
    if tray is not None:
        tray.copied()
    return session.evidence(attempts, *observations, persisted)


def run(temp, document, pins, payload):
    current: list[Session] = []
    native = None
    with TemporaryDirectory(dir=temp) as folder:
        root = Path(folder)
        try:
            public = verify_input(root, payload, document)
            first = extract(root / "Hotbar-19.zip", root / "first")
            team = verify_app(first, "19", public, document, pins)
            with TemporaryDirectory(dir=root) as scratch:
                second = extract(root / "Hotbar.zip", Path(scratch) / "second")
                check(verify_app(second, "20", public, document, pins) == team, "same team")
            shutil.rmtree(first.parent)
            approved, authority = boundary.native_input(document, pins, team)
            native = compile_controller(root, authority, document["controller_sha256"])
            check(boundary.host(document) == temp, "fresh runner")
            results: dict[str, object] = {"result": "grouped-19-20"}
            for scenario in SCENARIOS:
                if scenario != "portuguese":
                    reset_account()
                results[scenario] = exercise(
                    scenario,
                    root,
                    root / "Hotbar-19.zip",
                    native,
                    approved,
                    payload,
                    public,
                    document,
                    pins,
                    current,
                )
            return results
        except Contradiction:
            return {"result": "confirmed-failure"}
        except (
            Stop,
            ValueError,
            TypeError,
            LookupError,
            OSError,
            subprocess.SubprocessError,
            SystemExit,
        ) as error:
            if (native is not None and native.process is not None and native.process.returncode == 2) or (
                native is not None
                and isinstance(error, subprocess.CalledProcessError)
                and error.returncode == 2
                and error.cmd[0] == native.executable
            ):
                return {"result": "confirmed-failure"}
            if current:
                return current[-1].incomplete()
            return {"result": "incomplete", "stage": "staging"}
