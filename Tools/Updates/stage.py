"""Stage an unsigned test pair."""

import base64
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SPARKLE = "2.11.0"
PACKAGE_SHA256 = "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
LICENSE_SHA256 = "389a4e4e9a32f059775b13a06e25a591445ba229d2838d26dd3e7c0c45127cfe"
FRAMEWORK = Path("Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework")
BINARIES = {
    "Autoupdate": "Autoupdate",
    "Updater.app": "Updater.app/Contents/MacOS/Updater",
    "XPCServices/Downloader.xpc": "XPCServices/Downloader.xpc/Contents/MacOS/Downloader",
    "XPCServices/Installer.xpc": "XPCServices/Installer.xpc/Contents/MacOS/Installer",
    ".": "Sparkle",
}
CONFIG = {
    "HotbarUpdateRehearsal": True,
    "NSAppTransportSecurity": {"NSExceptionDomains": {"127.0.0.1": {"NSExceptionAllowsInsecureHTTPLoads": True}}},
    "SUFeedURL": "http://127.0.0.1:41738/appcast.xml",
    "SURequireSignedFeed": True,
    "SURequireFeedBundleIdentifier": True,
    "SUVerifyUpdateBeforeExtraction": True,
    "SUAllowsKeyRotationBeforeExtraction": False,
    "SUAllowsPackageUpdates": False,
    "SUEnableAutomaticChecks": False,
    "SUAllowsAutomaticUpdates": False,
    "SUAutomaticallyUpdate": False,
    "SUEnableSystemProfiling": False,
    "SUSendProfileInfo": False,
    "SUEnableJavaScript": False,
}


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


def build_number(value):
    require(re.fullmatch(r"[1-9][0-9]{0,3}", value) and int(value) > 4, "Expected a test build above 4")
    return value


def public_key(path):
    key = path.read_text().strip()
    require(re.fullmatch("[A-Za-z0-9+/]{43}=", key), "Expected one base64 Ed25519 public key")
    data = base64.b64decode(key, validate=True)
    require(len(data) == 32 and any(data) and base64.b64encode(data).decode() == key, "Invalid public key")
    return key


def strings(file):
    return plistlib.loads(subprocess.check_output(["plutil", "-convert", "binary1", "-o", "-", file]))


def check_localizations(resources):
    for language in ["en.lproj", "pt-BR.lproj"]:
        for table, count in [("Localizable.strings", 251), ("Updates.strings", 12)]:
            path = resources / language / table
            source = (HERE if table == "Updates.strings" else ROOT / "Hotbar") / language / table
            actual = strings(path)
            require(len(actual) == count and actual == strings(source) and all(s.strip() for s in actual.values()),
                    f"Unexpected {language} {table}")


def check_layout(app, build, key):
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    expected = dict(CONFIG, SUPublicEDKey=key, CFBundleVersion=build, CFBundleShortVersionString="0.1.0",
                    CFBundleIdentifier="app.hotbar.Hotbar", CFBundlePackageType="APPL", CFBundleExecutable="Hotbar",
                    LSMinimumSystemVersion="26.0", CFBundleDevelopmentRegion="en", CFBundleIconName="AppIcon")
    for name, value in expected.items():
        require(type(info.get(name)) is type(value) and info[name] == value, f"Unexpected {name}")
    require(info.get("CFBundleIconFile") in ("AppIcon", "AppIcon.icns"), "Wrong app icon")
    require(not (contents / "PlugIns").exists(), "Unexpected plug-ins")
    binary = contents / "MacOS/Hotbar"
    require(list(binary.parent.iterdir()) == [binary], "Unexpected app executable")
    require(run("lipo", "-archs", binary) == "arm64", "Wrong app architecture")
    executable = binary.read_bytes()
    require(b"NSFilePromiseProvider" in executable and b"FileTrayPanel" in executable, "Missing File Tray")
    require(re.search(r"minos 26\.0$", run("xcrun", "vtool", "-show-build", binary), re.M), "Wrong deployment floor")
    require("@rpath/Sparkle.framework/Versions/B/Sparkle " in run("otool", "-L", binary), "Sparkle not linked")
    resources = contents / "Resources"
    for name in ["Assets.car", "AppIcon.icns"]:
        require((resources / name).stat().st_size, f"Missing {name}")
    run("xcrun", "assetutil", "--info", resources / "Assets.car")
    check_localizations(resources)
    require(hashlib.sha256((resources / "Sparkle-LICENSE.txt").read_bytes()).hexdigest() == LICENSE_SHA256,
            "Missing Sparkle notices")
    framework = contents / "Frameworks/Sparkle.framework"
    require(list(framework.parent.iterdir()) == [framework], "Unexpected framework")
    version = framework / "Versions/B"
    links = {framework / "Versions/Current": "B"}
    for name in ["Resources", "Sparkle", "Autoupdate", "Updater.app", "XPCServices"]:
        links[framework / name] = "Versions/Current/" + name
    require({p: os.readlink(p) for p in app.rglob("*") if p.is_symlink()} == links, "Unexpected app links")
    require(not any(p.suffix in (".p12", ".p8", ".pem", ".swift", ".dSYM", ".json") for p in app.rglob("*")),
            "Unexpected build material")
    require(plistlib.loads((version / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"] == SPARKLE,
            "Unexpected Sparkle version")
    require({str(p.relative_to(version)) for p in version.rglob("*") if p.is_file() and p.stat().st_mode & 0o111}
            == set(BINARIES.values()), "Unexpected nested code")
    for name in BINARIES.values():
        require(run("lipo", "-archs", version / name) == "arm64", f"Wrong architecture for {name}")
    return [version / name for name in BINARIES if name != "."] + [framework, app]


def stage(args):
    require(int(args.first) < int(args.second), "The second test build must be newer")
    require(hashlib.sha256(args.package.read_bytes()).hexdigest() == PACKAGE_SHA256, "Wrong Sparkle SPM archive")
    key = public_key(args.public_key)
    require(os.uname().sysname == "Darwin" and os.uname().machine == "arm64", "Requires an Apple silicon Mac")
    destination = args.destination.resolve()
    require(not destination.exists(), "Choose a fresh output directory")
    with tempfile.TemporaryDirectory(dir=destination.parent) as work:
        root = Path(work)
        package = root / "package"
        subprocess.run(["ditto", "-x", "-k", args.package, package], check=True)
        source = package / FRAMEWORK
        for build in [args.first, args.second]:
            derived = root / "derived"
            subprocess.run([
                "xcodebuild", "-project", "Hotbar.xcodeproj", "-scheme", "Hotbar", "-configuration", "Release",
                "-derivedDataPath", derived, "build", "CODE_SIGNING_ALLOWED=NO", f"CURRENT_PROJECT_VERSION={build}",
                "SWIFT_ACTIVE_COMPILATION_CONDITIONS=HOTBAR_UPDATE_REHEARSAL",
                f'FRAMEWORK_SEARCH_PATHS=$(inherited) "{source.parent}"', "OTHER_LDFLAGS=$(inherited) -framework Sparkle",
            ], cwd=ROOT, check=True)
            app = root / "pair" / build / "Hotbar.app"
            app.parent.mkdir(parents=True)
            contents = app / "Contents"
            run("ditto", derived / "Build/Products/Release/Hotbar.app", app)
            plist = contents / "Info.plist"
            info = plistlib.loads(plist.read_bytes())
            info.update(CONFIG, SUPublicEDKey=key)
            plist.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            resources = contents / "Resources"
            shutil.copyfile(package / "LICENSE", resources / "Sparkle-LICENSE.txt")
            for language in ["en.lproj", "pt-BR.lproj"]:
                shutil.copyfile(HERE / language / "Updates.strings", resources / language / "Updates.strings")
            framework = contents / "Frameworks/Sparkle.framework"
            framework.parent.mkdir(exist_ok=True)
            run("ditto", source, framework)
            for name in BINARIES.values():
                relative = Path("Versions/B") / name
                run("lipo", source / relative, "-thin", "arm64", "-output", framework / relative)
            for name in ["Headers", "PrivateHeaders", "Modules"]:
                (framework / name).unlink()
                shutil.rmtree(framework / "Versions/B" / name)
            check_layout(app, build, key)
        (root / "pair").rename(destination)
    print("Unsigned rehearsal only. Both builds require separate signing and verification.")
