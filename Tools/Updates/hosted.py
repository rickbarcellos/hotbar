import argparse
import base64
import hashlib
import importlib.util
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib


here = Path(__file__).resolve().parent
repo = here.parents[1]
spec = importlib.util.spec_from_file_location("stage", here / "stage.py")
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)
library = "@rpath/Sparkle.framework/Versions/B/Sparkle"
fixture = "1c96502daa1360cf38e6f8a01258258d9246aeaacd3c9f8f33f31ca8711f1d65"
machine = "arm64"
report = None
visits = {
    "model": ("modelFresh", "modelDeclined", "modelAllowed", "modelRevoked", "library"),
    "en": ("declinedOffer", "fresh", "declined", "passive", "allowed", "revoked", "library"),
}
visits["pt-BR"] = visits["en"]
transfers = ("copyen", "copypt-BR", "clearen", "clearpt-BR")
visits.update(dict.fromkeys(transfers, ("interlock", "library")))


def announce(message):
    print(message, file=report, flush=True)


def check(ok, label):
    if not ok:
        raise ValueError(label)


def trial(label, action):
    try:
        if action() is False:
            announce(f"FAIL {label}")
            return False
    except (Exception, SystemExit) as error:
        trace = error.__traceback__
        while trace.tb_next and Path(trace.tb_next.tb_frame.f_code.co_filename).parent == here:
            trace = trace.tb_next
        unit = "stage" if trace.tb_frame.f_code.co_filename.endswith("stage.py") else "probe"
        announce(f"FAIL {label} {unit} {trace.tb_lineno}")
        return False
    announce(f"PASS {label}")
    return True


def digest(data):
    return hashlib.sha256(data).hexdigest()


def fetch(url, dest, limit):
    subprocess.run(["/usr/bin/curl", "-q", "-fsSL", "--proto", "=https", "--max-time", "90",
                    "--max-filesize", str(limit), url, "-o", dest], check=True)


def slice_arm(data):
    magic, count = struct.unpack_from(">II", data)
    check(magic == 0xcafebabe and count == 2, "universal")
    parts = [struct.unpack_from(">IIIII", data, 8 + 20 * i) for i in range(count)]
    check({p[0] for p in parts} == {0x1000007, 0x100000c}, "architectures")
    _, _, start, size, _ = next(p for p in parts if p[0] == 0x100000c)
    thin = data[start:start + size]
    check(len(thin) == size and struct.unpack_from("<II", thin) == (0xfeedfacf, 0x100000c), "slice")
    return thin


def inputs(work, download=True):
    package = work / "sdk.zip"
    text = work / "fixture.m"
    if download:
        fetch("https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/"
              "Sparkle-for-Swift-Package-Manager.zip", package, 25000000)
        fetch("https://raw.githubusercontent.com/sparkle-project/Sparkle/"
              "bef2743ccad93e1c04e70c44cd80252d90d2637f/Tests/SUSignatureVerifierTest.m", text, 500000)
    check(digest(package.read_bytes()) == stage.PACKAGE_SHA256, "sdk")
    check(digest(text.read_bytes()) == fixture, "fixture")
    key, = re.findall(r'_pubEdKey = @"([^"]+)"', text.read_text())
    check(digest(base64.b64decode(key, validate=True)) ==
          "f427d1f1ca57b57c6ddb6a4f35cee84bc600b8749d4263b735903317666795e7", "data")
    with zipfile.ZipFile(package) as z:
        check(z.testzip() is None and digest(z.read("LICENSE")) == stage.LICENSE_SHA256, "license")
        for entry in z.infolist():
            name = Path(entry.filename)
            check(not name.is_absolute() and ".." not in name.parts, "archive path")
            if stat.S_ISLNK(entry.external_attr >> 16):
                dest = Path(z.read(entry).decode())
                check(not dest.is_absolute() and ".." not in dest.parts, "link")
        for binary in stage.BINARIES.values():
            slice_arm(z.read(str(stage.FRAMEWORK / "Versions/B" / binary)))
    (work / "public.txt").write_text(key)


def run_build(command, root):
    result = subprocess.run(command, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode:
        component = "observer" if command[0] == "xcrun" else command[command.index("-configuration") + 1]
        announce(f"FAIL {component} compile {result.returncode}")
        for token, category in [(b"build input file cannot be found", "input"),
                                (b"bridging header", "bridge"), (b"module not found", "module"),
                                (b"undefined symbols", "link"), (b"cannot find", "resolution"),
                                (b"cannot convert", "conversion"), (b"no member", "member"),
                                (b"cannot infer", "inference"), (b"actor-isolated", "isolation")]:
            if token in result.stdout.lower():
                announce(f"FAIL {component} {category}")
        for file in ["Exercise", "Probe", "TrayTrial", "Transfer", "FileTray", "FileTrayView", "HotbarUpdates",
                     "UpdateSettings", "AppDelegate", "AX", "Fixture"]:
            numbers = re.findall(rb"(?<!\w)" + file.encode() + rb"\.(?:swift|m|h):(\d+)(?::\d+)?:\s*(?:fatal )?error:",
                                 result.stdout)
            for n in sorted(set(numbers))[:5]:
                announce(f"FAIL {file} {int(n)}")
    result.check_returncode()


def compile_app(root, out, mode):
    command = ["xcodebuild", "-quiet", "-project", "Hotbar.xcodeproj", "-scheme", "Hotbar",
               "-configuration", mode, "-derivedDataPath", out, "-disableAutomaticPackageResolution",
               "-skipPackageUpdates", "ARCHS=arm64", "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO",
               "REGISTER_APP_WITH_LAUNCH_SERVICES=NO", "COMPILER_INDEX_STORE_ENABLE=NO"]
    if mode == "Debug":
        command += ["SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG HOTBAR_UPDATE_REHEARSAL",
                    "ENABLE_DEBUG_DYLIB=NO", "CURRENT_PROJECT_VERSION=19"]
    run_build(command + ["build"], root)
    return out / "Build/Products" / mode / "Hotbar.app"


def evaluate(label, action):
    result = action()
    check(result is not None, label)
    return result


def dependencies(binary, enabled, expect=check, read=evaluate):
    arch = read("architectureRead", lambda: stage.run("lipo", "-archs", binary))
    if arch is not None:
        expect(arch == machine, "architecture")
    output = read("dependenciesRead", lambda: stage.run("otool", "-L", binary))
    if output is None:
        return
    paths = [s.strip().split(" (")[0] for s in output.splitlines()[1:] if s.strip()]
    expect(bool(paths), "dependenciesPresent")
    expect((library in paths) == enabled, "linkage")
    expect(all(dep == library or dep.startswith(("/System/Library/", "/usr/lib/", "@rpath/libswift"))
               for dep in paths), "dependencyOrigin")


def measure(contents, label, status="PASS"):
    files = sorted(p for p in contents.rglob("*") if not p.is_symlink() and p.is_file())
    data = b"".join(p.read_bytes() for p in files)
    sizes = [sum(len(zlib.compress(data[i:i + block], 6)) for i in range(0, len(data), block))
             for block in (len(data), 1048576, 131072)]
    announce(f"{status} {label} files {len(files)} bytes {len(data)} zlib " + " ".join(map(str, sizes)))


def localization(contents, enabled, expect=check, read=evaluate):
    for table, size in [("Localizable", 251), ("Updates", 12)]:
        keys = []
        for language in ["en.lproj", "pt-BR.lproj"]:
            locale = language.split(".")[0]
            file = contents / "Resources" / language / (table + ".strings")
            if not enabled and table == "Updates":
                expect(not file.exists(), locale + " unexpectedTable")
                continue
            source = here if table == "Updates" else repo / "Hotbar"
            raw = read(locale + " tableRead", lambda: stage.strings(file))
            original = read(locale + " sourceRead", lambda: stage.strings(source / language / file.name))
            if raw is None:
                continue
            expect(len(raw) == size, locale + " count")
            if original is not None:
                expect(raw == original, locale + " source")
            expect(all(isinstance(v, str) and v.strip() for v in raw.values()), locale + " nonempty")
            keys.append(set(raw))
        if len(keys) == 2:
            expect(keys[0] == keys[1], "translationKeys")


def inspect_names(data):
    check(struct.unpack_from("<II", data) == (0xfeedfacf, 0x100000c), "arm64 image")
    count, size = struct.unpack_from("<II", data, 16)
    end = 32 + size
    cursor = 32
    sections = []
    strings = None
    for _ in range(count):
        kind, length = struct.unpack_from("<II", data, cursor)
        check(8 <= length <= end - cursor and end <= len(data), "load command")
        if kind == 0x19:
            number, = struct.unpack_from("<I", data, cursor + 64)
            check(length == 72 + number * 80, "section count")
            for i in range(number):
                pos = cursor + 72 + i * 80
                name, segment, _, nbytes, start = struct.unpack_from("<16s16sQQI", data, pos)
                if start and nbytes:
                    sections.append((start, start + nbytes, name.rstrip(b"\0"), segment.rstrip(b"\0")))
        elif kind == 2:
            strings = struct.unpack_from("<4I", data, cursor + 8)
        cursor += length
    check(cursor == end and strings is not None, "symbol table")
    symbols, nsyms, start, length = strings
    limit = start + length
    check(symbols + 16 * nsyms <= len(data) and limit <= len(data), "symbol bounds")
    names = {}
    imports = 0
    for i in range(nsyms):
        index, kind = struct.unpack_from("<IB", data, symbols + i * 16)
        if not index:
            continue
        offset = start + index
        stop = data.find(b"\0", offset, limit)
        check(stop >= offset, "symbol terminator")
        symbol = data[offset:stop]
        if kind & 0xee == 0 and symbol == b"_OBJC_CLASS_$_SPUUpdater":
            imports += 1
        if b"HotbarUpdates" in symbol:
            category = {0x66: "linkDebugObject", 0x64: "linkDebugSource"}.get(kind)
            if category is None:
                category = "linkDebugRecord" if kind & 0xe0 else (
                    "linkDefined" if kind & 0x0e == 0x0e else "linkOtherSymbol")
            names[offset + symbol.index(b"HotbarUpdates")] = category
    result = {}
    for hit in re.finditer(b"HotbarUpdates", data):
        pos = hit.start()
        category = names.get(pos, "linkString" if start <= pos < limit else "outsideSections")
        for low, high, section, segment in sections:
            if not low <= pos < high:
                continue
            category = "otherSection"
            if section == b"__cstring":
                category = "cstringSource" if data.startswith(b".swift\0", hit.end()) else "cstringLiteral"
            elif section == b"__text":
                category = "instructions"
            elif section.startswith(b"__swift5"):
                category = "swiftMetadata"
            elif section.startswith(b"__objc"):
                category = "objcMetadata"
            elif segment == b"__DWARF":
                category = "debugSection"
            elif section == b"__const":
                category = "constantData"
            break
        result[category] = result.get(category, 0) + 1
    return result, imports


def describe_image(data, label):
    hits, imports = inspect_names(data)
    announce(f"OBS {label} driverHits {sum(hits.values())} clientImports {imports}")
    for category, count in sorted(hits.items()):
        announce(f"OBS {label} {category} {count}")
    return imports


def driver_symbols(binary, label):
    symbols = stage.run("xcrun", "nm", "-n", binary)
    names = [line.split()[-1] for line in symbols.splitlines() if line.strip() and "$s" in line]
    check(names, "Swift symbols")
    text = subprocess.check_output(["xcrun", "swift-demangle", "--compact"],
                                   input="\n".join(names) + "\n", text=True)
    count = sum("Hotbar.HotbarUpdates" in name for name in text.splitlines())
    announce(f"OBS {label} swiftDriverSymbols {count}")
    return count


def normal(work):
    failures = []

    def expect(ok, label):
        if not ok:
            failures.append(label)
            announce("FAIL control " + label)

    def read(label, action):
        try:
            return evaluate(label, action)
        except Exception:
            expect(False, label)
            return None

    app = read("compile", lambda: compile_app(repo, work / "normal", "Release"))
    if app is None:
        return False
    contents = app / "Contents"
    info = read("plistRead", lambda: plistlib.loads((contents / "Info.plist").read_bytes()))
    if info is not None:
        expect(info.get("CFBundleVersion") == "4", "buildNumber")
        expect(not any(k.startswith("SU") for k in info), "updaterKeys")
        expect("HotbarUpdateRehearsal" not in info, "rehearsal")
        expect("NSAppTransportSecurity" not in info, "transport")
    binary = contents / "MacOS/Hotbar"
    dependencies(binary, False, expect, read)
    data = read("binaryRead", binary.read_bytes)
    if data is not None:
        expect(b"NSFilePromiseProvider" in data, "promiseProvider")
        expect(b"FileTrayPanel" in data, "trayPanel")
        for token, label in [(b"SPUUpdater", "clientSymbol"), (b"127.0.0.1:41738", "loopback"),
                             (b"HotbarUpdates", "driverName"), (b"UpdateSettings", "viewName")]:
            expect(token not in data, label)
        imports = read("imageRead", lambda: describe_image(data, "control"))
        if imports is not None:
            expect(imports == 0, "clientImport")
    expect(not list(contents.rglob("Sparkle*")), "framework")
    expect(not list(contents.rglob("Updates.strings")), "updateTables")
    localization(contents, False, expect, read)
    if not failures or failures == ["driverName"]:
        measure(contents, "ordinary", "OBS" if failures else "PASS")
    return not failures


def disabled_sources():
    result = stage.run("xcrun", "swiftc", "-parse-as-library", "-emit-sil", "-whole-module-optimization",
                       "-swift-version", "6", "-O", "-module-name", "Disabled",
                       repo / "Hotbar/HotbarUpdates.swift", repo / "Hotbar/UpdateSettings.swift", "-o", "-")
    check("sil_stage canonical" in result, "compiler output")
    check(not re.search(r"^sil(?: |_(?:global|vtable|witness_table) )", result, re.M), "compiled implementation")


def compare_symbols(work):
    normal = work / "normal/Build/Products/Release/Hotbar.app/Contents/MacOS/Hotbar"
    enabled = work / "pair/19/Hotbar.app/Contents/MacOS/Hotbar"
    control_count = driver_symbols(normal, "control")
    positive_count = driver_symbols(enabled, "enabled")
    check(control_count == 0 and positive_count > 0, "runtime symbols")


def pair(work):
    args = argparse.Namespace(first=stage.build_number("19"), second=stage.build_number("20"),
                              package=work / "sdk.zip", public_key=work / "public.txt", destination=work / "pair")
    stage.stage(args)
    with zipfile.ZipFile(args.package) as z:
        for number in (args.first, args.second):
            contents = args.destination / number / "Hotbar.app/Contents"
            info = plistlib.loads((contents / "Info.plist").read_bytes())
            check({k for k in info if k.startswith("SU")} == {k for k in stage.CONFIG if k.startswith("SU")}
                  | {"SUPublicEDKey"}, "settings")
            app = contents / "MacOS/Hotbar"
            dependencies(app, True)
            check("@executable_path/../Frameworks" in stage.run("otool", "-l", app), "runpath")
            check(b"SPUUpdater" in app.read_bytes(), "client")
            framework = contents / "Frameworks/Sparkle.framework/Versions/B"
            for name in stage.BINARIES.values():
                binary = framework / name
                check(binary.read_bytes() == slice_arm(z.read(str(stage.FRAMEWORK / "Versions/B" / name))), "bytes")
                dependencies(binary, name == "Sparkle")
            localization(contents, True)
            measure(contents, "staged" + number)


def replace(file, source, dest):
    text = file.read_text()
    check(text.count(source) == 1, "source")
    file.write_text(text.replace(source, dest))


def prepare(host):
    for path in ["Hotbar", "Hotbar.xcodeproj", "HotbarCore"]:
        shutil.copytree(repo / path, host / path, ignore=shutil.ignore_patterns(".build", "xcuserdata"))
    for name in ["Probe.swift", "Transfer.h", "Transfer.m", "TrayTrial.swift"]:
        shutil.copyfile(here / name, host / "Hotbar" / name)
    identity = "PRODUCT_BUNDLE_IDENTIFIER = app.hotbar.Hotbar.debug;"
    replace(host / "Hotbar.xcodeproj/project.pbxproj", identity,
            identity + '\n\t\t\t\tSWIFT_OBJC_BRIDGING_HEADER = "$(SRCROOT)/Hotbar/Transfer.h";')
    replace(host / "Hotbar/main.swift", "let delegate = AppDelegate()", """let environment = ProcessInfo.processInfo.environment
guard environment["HOTBAR_TEST_HOST"] == "local",
      let path = environment["HOTBAR_LIBRARY"], path.hasSuffix("/library.json"),
      FileManager.default.fileExists(atPath: path),
      Bundle.main.bundleIdentifier?.hasPrefix("app.hotbar.Consent.") == true
else { exit(2) }
let delegate = AppDelegate()""")
    replace(host / "Hotbar/HotbarUpdates.swift", "import Sparkle\n", "")
    replace(host / "Hotbar/AppDelegate.swift", "HotbarUpdates.shared.resume()",
            "HotbarUpdates.shared.resume()\n        Probe.start(shelf: shelf, writable: writable)")
    source = repo / "Tools/HotbarDrive/Sources/hotbar-drive"
    world = (source / "World.swift").read_text()
    ax = world.split("\nstruct Display {")[0]
    check(ax.strip().endswith("}") and "static func pid" in ax, "accessibility")
    support = (source / "Support.swift").read_text()
    shell = support[support.index("func shell("):support.index("\nstruct Options {")]
    helpers = []
    for name in ("frontmost", "mainWindow", "textArea"):
        start = world.index("    static func " + name + "(")
        helpers.append(world[start:world.index("\n    }", start) + 6])
    (host / "AX.swift").write_text(ax + shell + "\nenum World {\n" + "\n".join(helpers) + "\n}\n")
    shutil.copyfile(source / "Fixture.swift", host / "Fixture.swift")


def debug(work):
    host = work / "host"
    prepare(host)
    run_build(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-enable-bare-slash-regex",
               "AX.swift", "Fixture.swift",
               here / "Exercise.swift", "-o", work / "exercise"], host)
    announce("PASS observer")
    app = compile_app(host, work / "debug", "Debug")
    announce("PASS Debug")
    dependencies(app / "Contents/MacOS/Hotbar", False)
    check(not list(app.rglob("Sparkle*")) and not list(app.rglob("*.framework")), "fake only")
    for locale in visits:
        folder = work / locale
        folder.mkdir()
        dest = folder / "Hotbar.app"
        shutil.copytree(app, dest, symlinks=True)
        plist = dest / "Contents/Info.plist"
        info = plistlib.loads(plist.read_bytes())
        info.update({k: v for k, v in stage.CONFIG.items() if k != "NSAppTransportSecurity"})
        info["CFBundleIdentifier"] = "app.hotbar.Consent." + locale
        check(info["CFBundleVersion"] == "19" and "SUPublicEDKey" not in info, "test config")
        plist.write_bytes(plistlib.dumps(info))
        for language in ["en.lproj", "pt-BR.lproj"]:
            table = Path(language) / "Updates.strings"
            shutil.copyfile(here / table, dest / "Contents/Resources" / table)
        localization(dest / "Contents", True)


def fixtures(path):
    (path / "received").mkdir()
    original = {}
    for name in ("sample.txt", "next.txt"):
        file = path / name
        data = (name.encode() + b"\n") * 128
        with file.open("xb") as handle:
            handle.write(data)
        original[name] = file.stat().st_ino, data
    return original


def verify_files(path, original, copying):
    for name, (ino, data) in original.items():
        file = path / name
        if file.is_symlink() or file.stat().st_ino != ino or file.read_bytes() != data:
            return False
    outputs = list((path / "received").iterdir())
    if not copying:
        return not outputs
    ino, data = original["sample.txt"]
    output = path / "received/sample.txt"
    return (outputs == [output] and not output.is_symlink() and output.stat().st_ino != ino
            and output.stat().st_nlink == 1 and output.read_bytes() == data)


def exercise(work, locale):
    path = work / locale
    original = fixtures(path) if locale in transfers else None
    run = subprocess.run([work / "exercise", path / "Hotbar.app", path, locale], capture_output=True, timeout=130)
    lives = []
    signals = set()
    for line in run.stdout.decode(errors="replace").splitlines():
        if re.fullmatch(r"(?:PASS|FAIL) [A-Za-z]+", line):
            announce(locale + " " + line)
            if " signal" in line:
                signals.add(line)
            else:
                lives.append(line)
    complete = lives == ["PASS " + name for name in visits[locale]]
    if locale == "model":
        return complete and not signals and run.returncode == 0
    scoped = {"EditorForeground", "EditorElementOwner", "EditorTextArea", "EditorScopedFocus",
              "StartupOwnership", "PassiveOwnership", "SettingsScopedFocus", "SettingsForeground",
              "SettingsElementOwner"}
    system = {"EditorSystemFocus", "SettingsSystemFocus"}
    controls = {"LocalizedGeneral", "LocalizedOffer", "ClosedPending", "EnabledSwitch", "DisabledSwitch",
                "ManualStillOff"}
    verdicts = []
    if original is not None:
        copying = locale.startswith("copy")
        controls = {"BlockedValidation", "ParkedExplanation", "HiddenExplanation", "CanceledDragRetained",
                    "ExplicitInstallLocked"}
        controls.update({"AcceptedCopyBlocked", "PendingReceiptBlocked", "CopyOnlyEnabled", "RecoveredError"}
                        if copying else {"ClearOnlyEnabled", "RecoveredCancel"})
        scoped.remove("PassiveOwnership")
        files = verify_files(path, original, copying)
        announce(locale + (" PASS files" if files else " FAIL files"))
        verdicts.append(files)
    for label, required in [("controls", controls), ("scopedFocus", scoped), ("systemFocus", system)]:
        passed = complete and all("PASS signal" + key in signals for key in required)
        if label == "systemFocus":
            passed = passed and not any("SystemAXUnavailable" in row for row in signals)
        if label == "scopedFocus":
            passed = passed and not any(row.startswith("FAIL signal") and "System" not in row for row in signals)
        announce(locale + (" PASS " if passed else " FAIL ") + label)
        verdicts.append(passed)
    return all(verdicts) and run.returncode == 0 and not any(row.startswith("FAIL") for row in signals)


def main(work):
    check(os.uname().sysname == "Darwin" and os.uname().machine == machine, "machine")
    check(stage.run("xcodebuild", "-version").splitlines()[0] == "Xcode 27.2", "developer")
    announce("PASS arm64")
    source = trial("pinned", lambda: inputs(work))
    control = trial("control", lambda: normal(work))
    disabled = trial("disabledSources", disabled_sources)
    staged = source and trial("pair", lambda: pair(work))
    positive = staged and trial("enabledImport", lambda: check(
        describe_image((work / "pair/19/Hotbar.app/Contents/MacOS/Hotbar").read_bytes(), "enabled") > 0,
        "positive import"))
    symbols = staged and trial("driverSymbols", lambda: compare_symbols(work))
    built = trial("host", lambda: debug(work))
    ui = [trial("case" + name, lambda: exercise(work, name)) for name in visits] if built else []
    return control and disabled and staged and positive and symbols and built and all(ui)


if __name__ == "__main__":
    os.umask(0o077)
    if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted" or os.environ.get("GITHUB_ACTIONS") != "true":
        sys.exit(1)
    report = os.fdopen(os.dup(1), "w")
    with tempfile.TemporaryDirectory() as temp, open(os.devnull, "w") as quiet:
        os.dup2(quiet.fileno(), 1)
        os.dup2(quiet.fileno(), 2)
        sys.exit(0 if main(Path(temp)) else 1)
