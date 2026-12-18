#!/usr/bin/env python3
"""First install of the signed release DMG through Gatekeeper on a hosted macOS 26 runner.

Usage: first_install.py <candidate-dir> <launch-apps.zip>

The candidate is the release run's artifact. The DMG is copied to ~/Downloads and
quarantined through LaunchServices as Safari would, mounted with open(1), copied to
/Applications by Finder and launched twice. File Tray drops run last, with the run
50083953405 drop probe, when that kit is present.
"""

import hashlib
import importlib.util
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
TEMP = Path(os.environ["RUNNER_TEMP"])
OUT = TEMP / "evidence" / f"macos-{platform.mac_ver()[0]}"
HOME = Path.home()
BRANCH = "refs/heads/gatekeeper-first-install"
DOMAIN = "app.hotbar.Hotbar"
TEAM = "4GZLSRFBZ9"
FEED = "https://updates.gethotbar.app/appcast.xml"
DOWNLOAD = "https://updates.gethotbar.app/Hotbar.dmg"
REFERRER = "https://gethotbar.app/"
DMG = HOME / "Downloads/Hotbar.dmg"
VOLUME = Path("/Volumes/Hotbar")
APP = Path("/Applications/Hotbar.app")
KIT_SHA256 = "b1b7aed5caaac0cf574cf822458bf948c5e5989f7ddda47cf4f6550c285e333d"
DROPS = ("receiver", "webkit", "finder")
REPORTS = (HOME / "Library/Logs/DiagnosticReports", Path("/Library/Logs/DiagnosticReports"))
DATA = (
    HOME / "Library/Application Support/Hotbar",
    HOME / "Library/Caches/app.hotbar.Hotbar",
    HOME / "Library/Saved Application State/app.hotbar.Hotbar.savedState",
)
GATE = '{"CoreServicesUIAgent", "UserNotificationCenter", "SecurityAgent"}'
BLOCKED = re.compile(
    r"not opened|could not verify|cannot be opened|can.t be opened|damaged|malware|move to (the )?bin|move to (the )?trash|unidentified developer|is not supported",
    re.I,
)
facts = {"commands": {}}

DUMP = """
set res to ""
tell application "System Events"
    repeat with procName in PROCS
        set pn to contents of procName
        if exists process pn then
            repeat with w in (windows of process pn)
                set res to res & "WINDOW|" & pn & "|" & ((name of w) as text) & linefeed
                try
                    set found to entire contents of w
                on error
                    set found to {}
                end try
                repeat with e in found
                    try
                        set r to (role of e) as text
                        set n to ""
                        try
                            set n to (name of e) as text
                        end try
                        set v to ""
                        try
                            set v to (value of e) as text
                        end try
                        set res to res & r & "|" & n & "|" & v & linefeed
                    end try
                end repeat
            end repeat
        end if
    end repeat
end tell
return res
"""

CLICK = """
set res to ""
tell application "System Events"
    repeat with procName in PROCS
        set pn to contents of procName
        if exists process pn then
            repeat with w in (windows of process pn)
                try
                    set found to entire contents of w
                on error m
                    set res to res & "contents error: " & m & linefeed
                    set found to {}
                end try
                repeat with e in found
                    set el to contents of e
                    set isTarget to false
                    try
                        set isTarget to (((role of el) as text) is "AXButton" and ((name of el) as text) is "LABEL")
                    end try
                    if isTarget then
                        try
                            perform action "AXPress" of el
                            return "pressed by AXPress"
                        on error m
                            set res to res & "AXPress error: " & m & linefeed
                        end try
                        try
                            click el
                            return "pressed by click"
                        on error m
                            set res to res & "click error: " & m & linefeed
                        end try
                        try
                            set {px, py} to position of el
                            set {sx, sy} to size of el
                            tell process pn to click at {px + (sx div 2), py + (sy div 2)}
                            return "pressed by click at"
                        on error m
                            set res to res & "click at error: " & m & linefeed
                        end try
                    end if
                end repeat
            end repeat
        end if
    end repeat
end tell
return "missing " & res
"""

FINDER_COPY = """
set src to (POSIX file "/Volumes/Hotbar/Hotbar.app") as alias
set dst to (POSIX file "/Applications") as alias
tell application "Finder" to duplicate src to dst
return "copied"
"""

QUIT = """
tell application "System Events"
    tell process "Hotbar"
        set frontmost to true
        click menu item "Quit Hotbar" of menu 1 of menu bar item "Hotbar" of menu bar 1
    end tell
end tell
return "quit"
"""


def note(*parts):
    line = time.strftime("%H:%M:%S ") + " ".join(str(part) for part in parts)
    print(line, flush=True)
    with (OUT / "timeline.txt").open("a") as file:
        file.write(line + "\n")


def run(args, timeout=120, cwd=None):
    try:
        result = subprocess.run([str(arg) for arg in args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout, cwd=cwd, check=False)
        return result.returncode, result.stdout.decode(errors="replace")
    except subprocess.TimeoutExpired as expired:
        return "timeout", (expired.stdout or b"").decode(errors="replace")


def check(name, args, timeout=180, cwd=None):
    code, text = run(args, timeout, cwd)
    facts["commands"][name] = {"exit": code, "output": text[-4000:]}
    note("check", name, "exit", code, "|", " | ".join(text.strip().splitlines())[:400])
    return code, text


def start(path):
    return subprocess.Popen(["/usr/bin/open", str(path)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def osa(script, timeout=30):
    return run(["/usr/bin/osascript", "-e", script], timeout)


def shot(name):
    subprocess.run(["/usr/sbin/screencapture", "-x", str(OUT / (re.sub("[^A-Za-z0-9-]+", "-", name) + ".png"))], timeout=20, check=False)


def digest(path):
    hashed = hashlib.sha256()
    with open(path, "rb") as file:
        for chunk in iter(lambda: file.read(1 << 20), b""):
            hashed.update(chunk)
    return hashed.hexdigest()


def quarantine(path):
    code, text = run(["/usr/bin/xattr", "-p", "com.apple.quarantine", path], 20)
    value = text.strip() if code == 0 else None
    flags = int(value.split(";")[0], 16) if value and re.match(r"^[0-9a-fA-F]{4};", value) else None
    return {"value": value, "flags": flags, "user_approved": None if flags is None else bool(flags & 0x40)}


def reports():
    found = set()
    for folder in REPORTS:
        if folder.is_dir():
            found |= {path for path in folder.iterdir() if path.name.startswith("Hotbar") and path.suffix == ".ips"}
    return found


def pids():
    code, text = run(["/usr/bin/pgrep", "-x", "Hotbar"], 10)
    return [int(line) for line in text.split()] if code == 0 else []


def executable(pid):
    return run(["/bin/ps", "-o", "comm=", "-p", pid], 10)[1].strip()


def windows(procs):
    code, text = osa(DUMP.replace("PROCS", procs), 30)
    found = []
    for line in text.splitlines():
        if line.startswith("WINDOW|"):
            _, process, title = (line.split("|", 2) + [""])[:3]
            found.append({"process": process, "title": title, "elements": []})
        elif found and re.match(r"^AX\w*\|", line):
            role, name, value = (line.split("|", 2) + ["", ""])[:3]
            found[-1]["elements"].append([role, name, value])
        elif found and found[-1]["elements"]:
            found[-1]["elements"][-1][2] += " " + line
    if code != 0:
        note("System Events dump exit", code, text.strip()[:300])
    return found


def words(window):
    parts = [window["title"]] + [part for element in window["elements"] for part in element[1:]]
    return " ".join(part.strip() for part in parts if part and part.strip() and part.strip() != "missing value")


def buttons(window):
    return [element[1] for element in window["elements"] if element[0] == "AXButton" and element[1] not in ("", "missing value")]


def gate_dialogs():
    return [window for window in windows(GATE) if buttons(window)]


# Steps


def preflight():
    assert sys.platform == "darwin" and platform.machine() == "arm64", "Apple silicon runner"
    assert os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted", "hosted runner"
    assert os.environ.get("GITHUB_REF") == BRANCH, "first-install branch"
    assert sys.flags.isolated and sys.flags.dont_write_bytecode, "python -IB"
    assert platform.mac_ver()[0].startswith("26."), "macOS 26"
    _, status = check("spctl-status", ["/usr/sbin/spctl", "--status"], 20)
    clean = {
        "app_absent": not APP.exists(),
        "data_absent": not any(path.exists() for path in DATA),
        "defaults_absent": run(["/usr/bin/defaults", "read", DOMAIN], 20)[0] != 0,
        "volume_absent": not VOLUME.exists(),
        "download_absent": not DMG.exists(),
    }
    facts["preflight"] = {
        "macos": platform.mac_ver()[0],
        "build": run(["/usr/bin/sw_vers", "-buildVersion"], 10)[1].strip(),
        "arch": platform.machine(),
        "assessments_enabled": status.strip() == "assessments enabled",
        "clean": clean,
        "release_run_id": os.environ.get("RELEASE_RUN_ID"),
        "release_artifact_id": os.environ.get("RELEASE_ARTIFACT_ID"),
    }
    note("preflight", json.dumps(facts["preflight"], sort_keys=True))


def candidate(folder):
    sums = sorted(folder.rglob("SHA256SUMS"))
    assert len(sums) == 1, f"one SHA256SUMS in the artifact, found {len(sums)}"
    root = sums[0].parent
    code, _ = check("sha256sums", ["/usr/bin/shasum", "-a", "256", "-c", "SHA256SUMS"], 120, cwd=root)
    record = json.loads((root / "record.json").read_bytes())
    dmg = root / "Hotbar.dmg"
    found = digest(dmg)
    facts["artifact"] = {
        "files": sorted(path.name for path in root.iterdir()),
        "sums_ok": code == 0,
        "dmg_sha256": found,
        "dmg_bytes": dmg.stat().st_size,
        "record": record,
        "record_dmg_matches": record.get("dmg_sha256") == found,
    }
    note("artifact", json.dumps({k: v for k, v in facts["artifact"].items() if k != "record"}, sort_keys=True), "version", record.get("version"), "build", record.get("build"))
    return dmg, record


def download(dmg):
    DMG.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(dmg, DMG)
    assert digest(DMG) == digest(dmg)
    assert quarantine(DMG)["value"] is None, "copy starts unquarantined"
    code, text = check("quarantine-launchservices", ["/usr/bin/xcrun", "swift", HERE / "Quarantine.swift", DMG, DOWNLOAD, REFERRER], 300)
    method = "LaunchServices quarantine properties"
    if code != 0 or quarantine(DMG)["value"] is None:
        stamp = "%08x" % int(time.time())
        uid = run(["/usr/bin/uuidgen"], 10)[1].strip().upper()
        check("quarantine-xattr", ["/usr/bin/xattr", "-w", "com.apple.quarantine", f"0083;{stamp};Safari;{uid}", DMG], 20)
        method = "xattr in Safari's format"
    where = plistlib.dumps([DOWNLOAD, REFERRER], fmt=plistlib.FMT_BINARY).hex()
    check("where-froms", ["/usr/bin/xattr", "-wx", "com.apple.metadata:kMDItemWhereFroms", where, DMG], 20)
    facts["download"] = {"path": "~/Downloads/Hotbar.dmg", "method": method, "quarantine": quarantine(DMG)}
    note("download", json.dumps(facts["download"], sort_keys=True))


def assess_dmg():
    check("dmg-hdiutil-verify", ["/usr/bin/hdiutil", "verify", DMG], 300)
    check("dmg-codesign-verify", ["/usr/bin/codesign", "--verify", "--strict", "--verbose=2", DMG])
    check("dmg-codesign-display", ["/usr/bin/codesign", "-dv", "--verbose=4", DMG])
    check("dmg-stapler", ["/usr/bin/xcrun", "stapler", "validate", DMG])
    check("dmg-spctl", ["/usr/sbin/spctl", "--assess", "--type", "open", "--context", "context:primary-signature", "-vv", DMG])


def mount():
    before = time.monotonic()
    opener = start(DMG)
    method = "open"
    while not (VOLUME / "Hotbar.app").is_dir() and time.monotonic() - before < 120:
        time.sleep(1)
    if not (VOLUME / "Hotbar.app").is_dir():
        check("hdiutil-attach", ["/usr/bin/hdiutil", "attach", "-readonly", DMG], 180)
        method = "hdiutil attach"
    time.sleep(3)
    seen = [{"process": w["process"], "text": words(w)[:1500], "buttons": buttons(w)} for w in gate_dialogs()]
    facts["commands"]["open-dmg"] = {"exit": opener.poll()}
    shot("dmg-window")
    listing = sorted(os.listdir(VOLUME)) if VOLUME.is_dir() else []
    link = os.readlink(VOLUME / "Applications") if (VOLUME / "Applications").is_symlink() else None
    facts["mount"] = {
        "method": method,
        "seconds": round(time.monotonic() - before, 1),
        "listing": listing,
        "applications_link": link,
        "dialogs": seen,
        "app_quarantine": quarantine(VOLUME / "Hotbar.app"),
    }
    note("mount", json.dumps(facts["mount"], sort_keys=True)[:1500])
    check("volume-app-codesign", ["/usr/bin/codesign", "--verify", "--deep", "--strict", "--verbose=2", VOLUME / "Hotbar.app"])
    check("volume-app-spctl", ["/usr/sbin/spctl", "--assess", "--type", "execute", "-vv", VOLUME / "Hotbar.app"])


def install():
    code, text = osa(FINDER_COPY, 180)
    method = "Finder duplicate"
    facts["commands"]["finder-copy"] = {"exit": code, "output": text[-2000:]}
    note("finder copy", code, text.strip()[:300])
    if not (APP / "Contents/MacOS/Hotbar").is_file():
        if APP.exists():
            shutil.rmtree(APP, ignore_errors=True)
        check("ditto-copy", ["/usr/bin/ditto", VOLUME / "Hotbar.app", APP], 180)
        method = "ditto"
    same, _ = run(["/usr/bin/diff", "-qr", VOLUME / "Hotbar.app", APP], 120)
    facts["install"] = {"method": method, "identical_to_volume": same == 0, "quarantine": quarantine(APP)}
    shot("installed")
    code, text = check("eject", ["/usr/bin/hdiutil", "detach", VOLUME], 60)
    if code != 0:
        time.sleep(3)
        check("eject-force", ["/usr/bin/hdiutil", "detach", "-force", VOLUME], 60)
    facts["install"]["ejected"] = not VOLUME.exists()
    note("install", json.dumps(facts["install"], sort_keys=True))


def assess_app(record):
    check("app-codesign-verify", ["/usr/bin/codesign", "--verify", "--deep", "--strict", "--verbose=2", APP])
    _, shown = check("app-codesign-display", ["/usr/bin/codesign", "-dv", "--verbose=4", APP])
    check("app-stapler", ["/usr/bin/xcrun", "stapler", "validate", APP])
    check("app-spctl", ["/usr/sbin/spctl", "--assess", "--type", "execute", "-vv", APP])
    check("app-syspolicy-check", ["/usr/bin/syspolicy_check", "distribution", APP], 300)
    check("app-verify-release", ["/bin/bash", "Tools/Distribution/verify-app.sh", APP, "release"], 300, cwd=REPO)
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    cdhash = re.findall(r"^CDHash=([0-9a-f]{40})$", shown, re.M)
    team = re.findall(r"^TeamIdentifier=(\S+)$", shown, re.M)
    facts["app"] = {
        "version": info.get("CFBundleShortVersionString"),
        "build": info.get("CFBundleVersion"),
        "version_matches_record": str(info.get("CFBundleShortVersionString")) == str(record.get("version")) and str(info.get("CFBundleVersion")) == str(record.get("build")),
        "cdhash": cdhash[:1],
        "cdhash_matches_record": cdhash[:1] == [record.get("app_cdhash")],
        "team": team[:1],
        "authority": re.findall(r"^Authority=(.+)$", shown, re.M),
        "runtime": bool(re.search(r"flags=0x[0-9a-f]*\(runtime\)|\(runtime\)", shown)),
        "timestamp": re.findall(r"^Timestamp=(.+)$", shown, re.M)[:1],
        "SUFeedURL": info.get("SUFeedURL"),
        "SUEnableAutomaticChecks": info.get("SUEnableAutomaticChecks"),
        "updater_keys": sorted(key for key in info if key.startswith(("SU", "HotbarUpdate"))),
    }
    note("app", json.dumps(facts["app"], sort_keys=True))


def quit_hotbar():
    for pid in pids():
        code, text = osa(QUIT, 20)
        note("quit", code, text.strip()[:200])
        deadline = time.monotonic() + 10
        while pid in pids() and time.monotonic() < deadline:
            time.sleep(0.5)
        if pid in pids():
            run(["/bin/kill", "-TERM", pid], 10)
            time.sleep(2)
            note("quit by SIGTERM", pid)


def launch(label, expect_prompt):
    record = {"label": label, "dialogs": [], "clicked_open": False, "blocked": False}
    started = time.monotonic()
    opener = start(APP)
    pid = None
    while time.monotonic() - started < 90:
        dialogs = gate_dialogs()
        for window in dialogs:
            entry = {"process": window["process"], "text": words(window)[:2000], "buttons": buttons(window)}
            if entry not in record["dialogs"]:
                record["dialogs"].append(entry)
                note(label, "dialog", json.dumps(entry)[:800])
                shot(f"{label}-dialog-{len(record['dialogs'])}")
        text = " ".join(entry["text"] for entry in record["dialogs"])
        if BLOCKED.search(text):
            record["blocked"] = True
            break
        if dialogs and not record["clicked_open"] and any("Open" in entry["buttons"] for entry in record["dialogs"]):
            code, reply = osa(CLICK.replace("PROCS", GATE).replace("LABEL", "Open"), 30)
            record["clicked_open"] = reply.strip().startswith("pressed")
            record["clicked_at_s"] = round(time.monotonic() - started, 2)
            record.setdefault("press_replies", []).append(" ".join(reply.split())[:600])
            note(label, "click Open", code, " ".join(reply.split())[:600])
            time.sleep(1)
            continue
        running = pids()
        gatekeeper = [window for window in dialogs if window["process"] == "CoreServicesUIAgent"]
        if running and not gatekeeper:
            time.sleep(4)
            if not [w for w in gate_dialogs() if w["process"] == "CoreServicesUIAgent"] and running[0] in pids():
                pid = running[0]
                break
        time.sleep(0.5)
    record["seconds_to_running"] = round(time.monotonic() - started, 2) if pid else None
    record["running"] = pid is not None
    if pid:
        path = executable(pid)
        record["executable"] = path.replace(str(HOME), "~")
        record["from_applications"] = path == str(APP / "Contents/MacOS/Hotbar")
        record["translocated"] = "AppTranslocation" in path
        hotbar = windows('{"Hotbar"}')
        record["windows"] = [{"title": w["title"], "text": words(w)[:600]} for w in hotbar]
        shot(f"{label}-running")
        sockets = set()
        for _ in range(15):
            _, text = run(["/usr/sbin/lsof", "-nP", "-a", "-p", pid, "-i"], 10)
            sockets |= {" ".join(line.split()[7:]) for line in text.splitlines()[1:] if line.strip()}
            time.sleep(1)
        record["sockets_15s"] = sorted(sockets)
        record["alive_after_s"] = round(time.monotonic() - started, 1) if pid in pids() else None
    else:
        shot(f"{label}-not-running")
    try:
        record["open_exit"] = opener.wait(timeout=10)
    except subprocess.TimeoutExpired:
        record["open_exit"] = "still waiting"
    record["prompt_seen"] = bool(record["dialogs"])
    record["prompt_expected"] = expect_prompt
    note(label, json.dumps({k: v for k, v in record.items() if k not in ("dialogs", "windows")}, sort_keys=True))
    return record


def first_run():
    facts["first_launch"] = launch("first-launch", True)
    facts["after_first_launch"] = {
        "quarantine": quarantine(APP),
        "defaults": run(["/usr/bin/defaults", "read", DOMAIN], 20)[1][-2000:],
    }
    facts["after_first_launch"]["release_switch_written"] = "HotbarReleaseAutomaticUpdateChecks" in facts["after_first_launch"]["defaults"]
    note("after first launch", json.dumps(facts["after_first_launch"], sort_keys=True)[:1200])
    quit_hotbar()
    facts["second_launch"] = launch("second-launch", False)
    quit_hotbar()
    code, text = run(["/usr/bin/log", "show", "--last", "20m", "--style", "compact", "--info", "--predicate", 'process == "syspolicyd" OR process == "CoreServicesUIAgent"'], 240)
    lines = [line for line in text.splitlines() if re.search(r"hotbar", line, re.I)]
    (OUT / "gatekeeper-log.txt").write_text("\n".join(lines[-400:]) + "\n")
    facts["gatekeeper_log_lines"] = len(lines)


def drops(kit):
    if not kit.is_file():
        return {"skipped": "drop probe kit missing"}
    if digest(kit) != KIT_SHA256:
        return {"skipped": "drop probe kit digest mismatch"}
    spec = importlib.util.spec_from_file_location("checks", HERE / "checks.py")
    checks = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(checks)
    checks.ROOT.mkdir(parents=True, exist_ok=True)
    checks.run(["/usr/bin/ditto", "-x", "-k", kit, checks.ROOT])
    probe = checks.APPS / "DropProbe"
    table = checks.uuids({"release": APP})
    cells = []
    for target in DROPS:
        try:
            cell = checks.drop_cell(f"release-{target}", APP, target, probe, table)
        except Exception as error:  # noqa: BLE001
            note("drop failed", target, repr(error)[:400])
            cell = {"label": f"release-{target}", "outcome": "harness error", "error": repr(error)[:400]}
        cells.append({key: cell.get(key) for key in ("label", "outcome", "survived", "copied", "identical", "tray", "error", "crash_reports")})
    return {"slice_uuids": sorted(table), "cells": cells}


def verdict():
    failures = []
    commands = facts["commands"]

    def need(condition, name):
        if not condition:
            failures.append(name)

    def ok(name, pattern=None):
        entry = commands.get(name, {})
        return entry.get("exit") == 0 and (pattern is None or re.search(pattern, entry.get("output", "")) is not None)

    pre = facts.get("preflight", {})
    need(pre.get("assessments_enabled"), "preflight:assessments")
    need(all(pre.get("clean", {}).values()), "preflight:clean")
    art = facts.get("artifact", {})
    need(art.get("sums_ok") and art.get("record_dmg_matches"), "artifact:digests")
    need(facts.get("download", {}).get("quarantine", {}).get("value"), "download:quarantine")
    need(ok("dmg-hdiutil-verify"), "dmg:hdiutil")
    need(ok("dmg-codesign-verify"), "dmg:codesign")
    need(ok("dmg-codesign-display", r"TeamIdentifier=" + TEAM), "dmg:team")
    need(ok("dmg-stapler"), "dmg:stapler")
    need(ok("dmg-spctl", r"accepted[\s\S]*source=Notarized Developer ID"), "dmg:spctl")
    need(facts.get("mount", {}).get("applications_link") == "/Applications", "dmg:layout")
    need(facts.get("install", {}).get("identical_to_volume"), "install:identical")
    need(facts.get("install", {}).get("quarantine", {}).get("value"), "install:quarantine")
    need(ok("app-codesign-verify"), "app:codesign")
    need(ok("app-stapler"), "app:stapler")
    need(ok("app-spctl", r"accepted[\s\S]*source=Notarized Developer ID"), "app:spctl")
    app = facts.get("app", {})
    need(app.get("team") == [TEAM], "app:team")
    need(app.get("cdhash_matches_record"), "app:cdhash")
    need(app.get("version_matches_record"), "app:version")
    need(app.get("SUFeedURL") == FEED and app.get("SUEnableAutomaticChecks") is False, "app:updater-defaults")
    first = facts.get("first_launch", {})
    need(not first.get("blocked"), "first:blocked")
    need(first.get("running") and first.get("alive_after_s") is not None, "first:running")
    need(first.get("from_applications") and not first.get("translocated"), "first:location")
    need(not facts.get("after_first_launch", {}).get("release_switch_written"), "first:updates-off")
    second = facts.get("second_launch", {})
    need(second.get("running") and not second.get("prompt_seen") and not second.get("blocked"), "second:clean")
    need(not facts.get("crash_reports"), "crash")
    facts["warnings"] = [name for name, bad in (("first:network", first.get("sockets_15s")), ("first:no-prompt", first.get("running") and not first.get("prompt_seen"))) if bad]
    return failures


def summary(failures):
    first = facts.get("first_launch", {})
    lines = [
        "## First install of the signed DMG through Gatekeeper",
        "",
        f"- **Result:** {'PASS' if not failures else 'FAIL ' + ', '.join(failures)}",
        f"- **macOS:** {facts.get('preflight', {}).get('macos')} ({facts.get('preflight', {}).get('build')})",
        f"- **Release:** {facts.get('artifact', {}).get('record', {}).get('version')} build {facts.get('artifact', {}).get('record', {}).get('build')}, DMG sha256 {facts.get('artifact', {}).get('dmg_sha256')}",
        f"- **Quarantine:** {facts.get('download', {}).get('method')}, {facts.get('download', {}).get('quarantine', {}).get('value')}",
        f"- **Install:** {facts.get('install', {}).get('method')}",
        f"- **First launch prompt:** {[d['text'][:200] for d in first.get('dialogs', [])]}; clicked Open: {first.get('clicked_open')}; running: {first.get('running')}; translocated: {first.get('translocated')}",
        f"- **Second launch:** prompt {facts.get('second_launch', {}).get('prompt_seen')}, running {facts.get('second_launch', {}).get('running')}",
        f"- **Drops:** {[(c.get('label'), c.get('outcome')) for c in facts.get('drops', {}).get('cells', [])] or facts.get('drops', {}).get('skipped')}",
    ]
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
            file.write("\n".join(lines) + "\n")
    print("\n".join(lines), flush=True)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    folder, kit = Path(sys.argv[1]), Path(sys.argv[2])
    before = reports()
    steps = [
        ("preflight", preflight),
        ("candidate", lambda: facts.__setitem__("_dmg", candidate(folder))),
        ("download", lambda: download(facts["_dmg"][0])),
        ("assess-dmg", assess_dmg),
        ("mount", mount),
        ("install", install),
        ("assess-app", lambda: assess_app(facts["_dmg"][1])),
        ("first-run", first_run),
    ]
    for name, step in steps:
        try:
            step()
        except Exception as error:  # noqa: BLE001
            facts.setdefault("errors", []).append(f"{name}: {error!r}"[:600])
            note("step failed", name, repr(error)[:600])
            shot(f"failed-{name}")
            break
    facts["crash_reports"] = sorted(path.name for path in reports() - before)
    failures = verdict() + [f"step:{entry.split(':')[0]}" for entry in facts.get("errors", [])]
    if not facts.get("errors"):
        try:
            facts["drops"] = drops(kit)
        except Exception as error:  # noqa: BLE001
            facts["drops"] = {"skipped": f"harness error {error!r}"[:400]}
    facts.pop("_dmg", None)
    facts["failures"] = failures
    facts["pass"] = not failures
    (OUT / "summary-first-install.json").write_text(json.dumps(facts, indent=2, sort_keys=True, default=str) + "\n")
    summary(failures)
    return 0 if not failures else 1


if __name__ == "__main__":
    os.umask(0o077)
    raise SystemExit(main())
