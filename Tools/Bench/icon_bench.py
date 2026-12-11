"""Run from the repo root on macOS with Hotbar closed. Writes CSV to stdout.

Each sample starts a fresh Release process, not a cold filesystem. Times run
from just before spawning the executable to a synthetic shortcut at startup,
the first shelf commit, and the first commit with all page-one icon layers
populated. The before-waiting observer estimates commit, not display scanout.
"""

import csv
import ctypes
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile


def mach_clock():
    system = ctypes.CDLL(None)
    ticks = system.mach_absolute_time
    ticks.restype = ctypes.c_uint64
    timebase = (ctypes.c_uint32 * 2)()
    if system.mach_timebase_info(timebase) != 0:
        raise RuntimeError("Cannot read the Mach timebase")
    numer, denom = timebase
    return lambda: ticks() * numer // denom


def pages():
    root = Path("/System/Applications")
    paths = sorted({p.resolve() for folder in (root, root / "Utilities") for p in folder.glob("*.app")})
    apps = []
    for path in paths:
        info = path / "Contents/Info.plist"
        if info.is_file():
            bundle = plistlib.loads(info.read_bytes()).get("CFBundleIdentifier")
            if bundle:
                apps.append({"path": str(path), "bundleID": bundle})
    count = min(24, len(apps) // 6)
    if not count:
        raise RuntimeError("Need at least six distinct system apps")
    return [{"id": f"page-{i}", "title": f"Page {i + 1}", "items": apps[i * count:(i + 1) * count]}
            for i in range(6)]


def sample(executable, fixture, folder):
    library = folder / "library.json"
    output = folder / "icons.json"
    output.unlink(missing_ok=True)
    library.write_text(json.dumps({"schema": 2, "pages": fixture}))
    env = dict(os.environ, HOTBAR_LIBRARY=str(library), HOTBAR_ICON_BENCH=str(output))
    now = mach_clock()
    start = now()
    subprocess.run([executable], env=env, check=True, timeout=30, stdout=subprocess.DEVNULL)
    row = json.loads(output.read_text())
    with (Path(sys.argv[1]) / "probe.jsonl").open("a") as log:
        print(json.dumps(dict(row, start=start, load=os.getloadavg()[0], cpus=os.cpu_count())), file=log)
    count = len(fixture[0]["items"])
    if (row["pages"], row["paths"], row["visible"]) != (len(fixture), len(fixture) * count, count):
        raise RuntimeError("Unexpected fixture or incomplete first page")
    if not start <= row["trigger"] <= row["first"] <= row["ready"] <= now():
        raise RuntimeError("Inconsistent Mach timestamps")
    return [int(row[k]) for k in ("pages", "paths", "visible", "scale", "max_hz")] + [
        round((row[k] - start) / 1e6, 3) for k in ("trigger", "first", "ready")]


def main():
    build = Path("build/icon-bench")
    subprocess.run(["xcodebuild", "-project", "Hotbar.xcodeproj", "-scheme", "Hotbar",
                    "-configuration", "Release", "-derivedDataPath", build,
                    "PRODUCT_BUNDLE_IDENTIFIER=app.hotbar.IconBench",
                    "SWIFT_ACTIVE_COMPILATION_CONDITIONS=HOTBAR_ICON_BENCH", "-quiet", "build"],
                   check=True, stdout=sys.stderr)
    executable = build / "Build/Products/Release/Hotbar.app/Contents/MacOS/Hotbar"
    fixture = pages()
    writer = csv.writer(sys.stdout)
    writer.writerow(["trial", "pages", "paths", "visible", "scale", "max_hz", "trigger_ms", "first_ms", "ready_ms"])
    with tempfile.TemporaryDirectory() as folder:
        for trial in range(1, 7):
            for n in (1, 6):
                writer.writerow([trial, *sample(executable, fixture[:n], Path(folder))])
                sys.stdout.flush()


if __name__ == "__main__":
    main()
