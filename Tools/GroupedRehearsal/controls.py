"""Tray copy-out controls: which builds and drop targets make Hotbar crash on a disposable hosted Mac.

Unsigned or ad hoc builds, generated files and synthetic libraries only. Nothing here is a release result.
"""

import importlib.util
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
TEMP = Path(os.environ["RUNNER_TEMP"])
WORK = TEMP / "rehearsal"
ROOT = TEMP / "controls"
APPS = ROOT / "apps"
HOME = Path.home()
OUT = TEMP / "evidence" / f"controls-macos-{platform.mac_ver()[0]}"
BETA = "306f2aa0ae21e612f7e218a14958ac79da7ff52e"
DOMAIN = "app.hotbar.Hotbar"
NAME = "Quarterly notes.txt"
REPORTS = (HOME / "Library/Logs/DiagnosticReports", Path("/Library/Logs/DiagnosticReports"))
DATA = (
    HOME / "Applications/Hotbar.app",
    HOME / "Library/Application Support/Hotbar",
    HOME / "Library/Caches/app.hotbar.Hotbar",
    HOME / "Library/HTTPStorages/app.hotbar.Hotbar",
    HOME / "Library/Saved Application State/app.hotbar.Hotbar.savedState",
)
CHECKS = re.compile(r"isCurrentExecutor|dispatch_assert_queue|checkIsolated|checkExpectedExecutor|isMainExecutor")


def note(*parts):
    line = time.strftime("%H:%M:%S ") + " ".join(str(part) for part in parts)
    print(line, flush=True)
    with (OUT / "controls.txt").open("a") as file:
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
        (OUT / log).write_text(text[-300000:])
    if check and result.returncode:
        print(text[-6000:], flush=True)
        raise RuntimeError(f"{Path(str(args[0])).name} {args[1] if len(args) > 1 else ''} exited {result.returncode}")
    return text


def fixture():
    sys.path.insert(0, str(HERE / "kit"))
    spec = importlib.util.spec_from_file_location("rehearsal", REPO / "Tools/Updates/rehearsal.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules["rehearsal"] = module
    spec.loader.exec_module(module)
    import session

    assert session.Tray.NAME == NAME
    return session.FIXTURE


def reports():
    found = set()
    for folder in REPORTS:
        if folder.is_dir():
            found |= {path for path in folder.iterdir() if path.name.startswith("Hotbar") and path.suffix == ".ips"}
    return found


def uuids(binaries):
    table = {}
    for binary in binaries:
        for line in run(["/usr/bin/xcrun", "dwarfdump", "--uuid", binary], check=False).splitlines():
            match = re.match(r"UUID: ([0-9A-F-]+) \(arm64\)", line)
            if match:
                table[match.group(1).upper()] = binary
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
        binary = table.get(str(image.get("uuid", "")).upper())
        if binary and isinstance(image.get("base"), int):
            pending.setdefault((binary, image["base"]), []).append((number, image["base"] + offset))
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


def collect(label, before, table, wait):
    deadline = time.monotonic() + wait
    fresh = reports() - before
    while not fresh and time.monotonic() < deadline:
        time.sleep(1)
        fresh = reports() - before
    time.sleep(2 if fresh else 0)
    fresh = reports() - before
    for path in sorted(fresh):
        shutil.copy2(path, OUT / f"{label}-{path.name}")
        (OUT / f"{label}-{path.stem}-frames.txt").write_text(symbolicate(path, table))
        note("CRASH", label, path.name)
    return sorted(path.name for path in fresh)


def audit(label, binary):
    names = [name for name in run(["/usr/bin/xcrun", "nm", "-U", "-j", binary]).splitlines() if name.strip()]
    readable = run(["/usr/bin/xcrun", "swift-demangle", "--simplified"], data="\n".join(names).encode()).splitlines()
    lines, flagged = [], []
    for mangled, plain in zip(names, readable):
        if "TrayPromise" not in plain or not plain.startswith("@objc "):
            continue
        listing = run(
            ["/usr/bin/xcrun", "objdump", f"--disassemble-symbols={mangled}", "--no-show-raw-insn", binary],
            check=False,
        ).splitlines()
        calls = [line.strip() for line in listing if re.search(r"\sbl?r?\s", line)]
        calls = run(["/usr/bin/xcrun", "swift-demangle", "--simplified"], data="\n".join(calls).encode(), check=False)
        checked = bool(CHECKS.search(calls))
        lines += [f"THUNK {plain} lines {len(listing)} executor-check {checked}", calls]
        if checked:
            flagged.append(plain)
    (OUT / f"isolation-{label}.txt").write_text("\n".join(lines) + "\n")
    note("AUDIT", label, "executor checks in", len(flagged), "TrayPromise @objc thunks:", *flagged)
    return flagged


def sdk_annotations():
    sdk = Path(run(["/usr/bin/xcrun", "--show-sdk-path"]).strip())
    header = sdk / "System/Library/Frameworks/AppKit.framework/Headers/NSFilePromiseProvider.h"
    keep = re.compile(
        r"@protocol|@interface|NS_SWIFT|NS_HEADER_AUDIT|operationQueueForFilePromiseProvider|fileNameForType|writePromiseToURL|API_AVAILABLE|delegate"
    )
    picked = [line.rstrip() for line in header.read_text(errors="replace").splitlines() if keep.search(line)]
    (OUT / "sdk-NSFilePromiseProvider.txt").write_text(f"{sdk.name}\n" + "\n".join(picked) + "\n")


def reset():
    for name in ("Hotbar", "TextEdit", "Problem Reporter"):
        subprocess.run(["/usr/bin/pkill", "-x", name], check=False)
    time.sleep(1)
    for path in DATA:
        if path.is_dir() and not path.is_symlink():
            shutil.rmtree(path)
        elif path.exists() or path.is_symlink():
            path.unlink()
    subprocess.run(
        ["/usr/bin/defaults", "delete", DOMAIN], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False
    )


def seed(library):
    run(["/usr/bin/defaults", "write", DOMAIN, "onboarding", "-string", "finished"])
    target = HOME / "Library/Application Support/Hotbar/library.json"
    target.parent.mkdir(mode=0o700, parents=True)
    target.write_bytes(library)
    target.chmod(0o600)


def control(label, app, target, probe, library, table):
    folder = ROOT / "run" / label
    shutil.rmtree(folder, ignore_errors=True)
    for path in (folder / "source", folder / "out", folder / f"drop-{label}"):
        path.mkdir(parents=True)
    source = folder / "source" / NAME
    source.write_bytes(
        b"".join(b"Hotbar tray control %03d %s\n" % (n, os.urandom(16).hex().encode()) for n in range(96))
    )
    reset()
    seed(library)
    before = reports()
    note("begin", label)
    try:
        result = subprocess.run(
            [str(probe), str(app), str(folder), target],
            capture_output=True,
            timeout=150,
            check=False,
        )
        out, err, code = result.stdout, result.stderr, result.returncode
    except subprocess.TimeoutExpired as expired:
        out, err, code = expired.stdout or b"", expired.stderr or b"", "timeout"
    (OUT / f"{label}-probe.txt").write_bytes(out + b"\n--- stderr ---\n" + err[-200000:])
    found = [line for line in out.decode(errors="replace").splitlines() if line.startswith("RESULT ")]
    record = json.loads(found[-1][7:]) if found else {"error": f"no result, exit {code}"}
    record["label"] = label
    record["crash_reports"] = collect(label, before, table, 5 if record.get("survived") else 25)
    subprocess.run(["/usr/sbin/screencapture", "-x", str(OUT / f"{label}.png")], timeout=20, check=False)
    reset()
    note("end", label, json.dumps(record, sort_keys=True))
    return record


def build_beta():
    source = ROOT / "beta-src"
    run(
        ["/usr/bin/git", "fetch", "-q", "--no-tags", "--depth=1", "https://github.com/rickbarcellos/hotbar.git", BETA],
        cwd=REPO,
    )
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


def prepare():
    APPS.mkdir(parents=True, exist_ok=True)
    builds = {}
    update = WORK / "pair" / "19" / "Hotbar.app"
    if update.is_dir():
        copy = APPS / "update" / "Hotbar.app"
        copy.parent.mkdir(parents=True)
        run(["/usr/bin/ditto", update, copy])
        builds["update"] = copy
    else:
        note("update build missing")
    try:
        builds["beta"] = build_beta()
    except Exception as error:  # noqa: BLE001
        note("beta build failed", repr(error)[:400])
    kit = HERE / "kit" / "controller"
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
            HERE / "TrayProbe.swift",
            kit / "ReleaseControls.swift",
            kit / "UpdateRow.swift",
            kit / "Identity.swift",
            "-o",
            APPS / "TrayProbe",
        ],
        log="probe-compile.txt",
        timeout=900,
    )
    try:
        sdk_annotations()
    except Exception as error:  # noqa: BLE001
        note("sdk annotations failed", repr(error)[:400])
    for name, app in builds.items():
        try:
            audit(name, app / "Contents/MacOS/Hotbar")
        except Exception as error:  # noqa: BLE001
            note("audit failed", name, repr(error)[:400])
    binaries = [app / "Contents/MacOS/Hotbar" for app in builds.values()]
    second = WORK / "pair" / "20" / "Hotbar.app" / "Contents/MacOS/Hotbar"
    if second.exists():
        binaries.append(second)
    table = uuids(binaries)
    earlier = sorted(reports())
    for path in earlier:
        shutil.copy2(path, OUT / f"grouped-{path.name}")
        (OUT / f"grouped-{path.stem}-frames.txt").write_text(symbolicate(path, table))
        note("CRASH grouped", path.name)
    exercise(builds, APPS / "TrayProbe", table)
    run(["/usr/bin/ditto", "-c", "-k", "--keepParent", APPS, TEMP / "controls-apps.zip"])


def exercise(builds, probe, table):
    library = fixture()
    records = []
    for name in ("beta", "update"):
        if name not in builds:
            continue
        for target in ("finder", "receiver"):
            try:
                records.append(control(f"{name}-{target}", builds[name], target, probe, library, table))
            except Exception as error:  # noqa: BLE001
                note("control failed", name, target, repr(error)[:400])
                records.append({"label": f"{name}-{target}", "error": repr(error)[:400]})
    hotbar = run(["/usr/bin/git", "rev-parse", "HEAD:Hotbar"], cwd=REPO, check=False).strip()
    summary = {
        "macos": platform.mac_ver()[0],
        "sources": {"beta": BETA, "update_hotbar_tree": hotbar},
        "records": records,
    }
    (OUT / "controls.json").write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")
    print(json.dumps(summary, indent=2, sort_keys=True), flush=True)


def replay(archive):
    ROOT.mkdir(parents=True, exist_ok=True)
    run(["/usr/bin/ditto", "-x", "-k", archive, ROOT])
    builds = {name: APPS / name / "Hotbar.app" for name in ("beta", "update") if (APPS / name / "Hotbar.app").is_dir()}
    table = uuids([app / "Contents/MacOS/Hotbar" for app in builds.values()])
    for path in sorted(reports()):
        note("preexisting report", path.name)
    exercise(builds, APPS / "TrayProbe", table)


def main():
    assert sys.platform == "darwin" and platform.machine() == "arm64", "Apple silicon runner"
    assert os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted", "hosted runner"
    assert sys.flags.isolated and sys.flags.dont_write_bytecode, "python -IB"
    OUT.mkdir(parents=True, exist_ok=True)
    note("controls on macOS", platform.mac_ver()[0], "python", sys.version.split()[0])
    if sys.argv[1:] == ["prepare"]:
        prepare()
    elif len(sys.argv) == 3 and sys.argv[1] == "replay":
        replay(Path(sys.argv[2]))
    else:
        raise SystemExit("usage: controls.py prepare | replay <archive>")
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    raise SystemExit(main())
