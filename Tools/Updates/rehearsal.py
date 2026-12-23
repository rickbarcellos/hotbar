"""Build an unsigned, loopback-only pair or verify a separately signed rehearsal app."""

import argparse
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
from typing import NamedTuple
import zipfile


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
POLICY = {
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
CONFIG = {
    **POLICY,
    "HotbarUpdateRehearsal": True,
    "NSAppTransportSecurity": {"NSExceptionDomains": {"127.0.0.1": {"NSExceptionAllowsInsecureHTTPLoads": True}}},
    "SUFeedURL": "http://127.0.0.1:41738/appcast.xml",
}


class Mode(NamedTuple):
    flag: str
    config: dict
    enclosure: str


REHEARSAL = Mode("HOTBAR_UPDATE_REHEARSAL", CONFIG, "http://127.0.0.1:41738/Hotbar.zip")
TRIAL_ONLY = (
    "Contacts the local test server daily. No tracking. You choose when to install.",
    "Once a day, Hotbar checks the local test server for a new version. No tracking. You choose when to install.",
)


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


def build_number(value):
    require(re.fullmatch(r"[1-9][0-9]{0,3}", value) and int(value) > 4, "Expected a test build above 4")
    return value


def public_key(path, mode=REHEARSAL):
    key = path.read_text().strip()
    require(re.fullmatch("[A-Za-z0-9+/]{43}=", key), "Expected one base64 Ed25519 public key")
    data = base64.b64decode(key, validate=True)
    require(len(data) == 32 and any(data) and base64.b64encode(data).decode() == key, "Invalid public key")
    if mode != REHEARSAL:
        require(len(set(data)) > 1 and hashlib.sha256(data).hexdigest() == mode.config["HotbarUpdateKeySHA256"],
                "Public key does not match the independent release fingerprint")
    return key


def strings(file):
    return plistlib.loads(subprocess.check_output(["plutil", "-convert", "binary1", "-o", "-", file]))


def update_table(language, mode):
    folder = HERE / language
    table = strings(folder / "Updates.strings")
    if mode != REHEARSAL:
        for key in TRIAL_ONLY:
            del table[key]
        table.update(strings(folder / "Release.strings"))
    return table


def check_localizations(resources, mode=REHEARSAL):
    for language in ["en.lproj", "pt-BR.lproj"]:
        for table, count in [("Localizable.strings", 293), ("Updates.strings", 21)]:
            path = resources / language / table
            source = update_table(language, mode) if table == "Updates.strings" else strings(ROOT / "Hotbar" / language / table)
            actual = strings(path)
            require(len(actual) == count and actual == source and all(s.strip() for s in actual.values()),
                    f"Unexpected {language} {table}")


def project_version():
    project = (ROOT / "Hotbar.xcodeproj/project.pbxproj").read_text()
    release = r"(?s)isa = XCBuildConfiguration;\n\t+buildSettings = \{\n(.*?)\n\t+\};\n\t+name = Release;"
    found = []
    for body in re.findall(release, project):
        settings = dict(re.findall(r"(?m)^\t+([A-Z_]+) = ([^;\n]+);$", body))
        if settings.get("PRODUCT_BUNDLE_IDENTIFIER") == "app.hotbar.Hotbar":
            found.append((settings.get("MARKETING_VERSION", ""), settings.get("CURRENT_PROJECT_VERSION", "")))
    require(len(found) == 1 and re.fullmatch(r"[0-9]{1,3}(\.[0-9]{1,3}){1,2}", found[0][0])
            and re.fullmatch("[1-9][0-9]{0,3}", found[0][1]), "Expected one Release version and build")
    return found[0]


def check_info(info, build, key, mode):
    version, _ = project_version()
    expected = dict(mode.config, SUPublicEDKey=key, CFBundleVersion=build, CFBundleShortVersionString=version,
                    CFBundleIdentifier="app.hotbar.Hotbar", CFBundlePackageType="APPL", CFBundleExecutable="Hotbar",
                    LSMinimumSystemVersion="26.0", CFBundleDevelopmentRegion="en", CFBundleIconName="AppIcon")
    for name, value in expected.items():
        require(type(info.get(name)) is type(value) and info[name] == value, f"Unexpected {name}")
    require(not any(k.startswith(("SU", "_SU", "NSAppTransportSecurity", "HotbarUpdate")) and k not in expected
                    for k in info), "Unexpected updater or transport setting")


def check_layout(app, build, key, mode=REHEARSAL):
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    check_info(info, build, key, mode)
    require(info.get("CFBundleIconFile") in ("AppIcon", "AppIcon.icns"), "Wrong app icon")
    require(not (contents / "PlugIns").exists(), "Unexpected plug-ins")
    binary = contents / "MacOS/Hotbar"
    require(list(binary.parent.iterdir()) == [binary], "Unexpected app executable")
    require(run("lipo", "-archs", binary) == "arm64", "Wrong app architecture")
    executable = binary.read_bytes()
    require(b"NSFilePromiseProvider" in executable and b"FileTrayPanel" in executable, "Missing File Tray")
    if mode != REHEARSAL:
        require(mode.config["SUFeedURL"].encode() in executable and b"127.0.0.1:41738" not in executable
                and b"local test server" not in executable, "Wrong updater executable")
    require(re.search(r"minos 26\.0$", run("xcrun", "vtool", "-show-build", binary), re.M), "Wrong deployment floor")
    require("@rpath/Sparkle.framework/Versions/B/Sparkle " in run("otool", "-L", binary), "Sparkle not linked")
    resources = contents / "Resources"
    for name in ["Assets.car", "AppIcon.icns"]:
        require((resources / name).stat().st_size, f"Missing {name}")
    run("xcrun", "assetutil", "--info", resources / "Assets.car")
    check_localizations(resources, mode)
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


def stage(args, mode=REHEARSAL):
    if mode == REHEARSAL:
        require(int(args.first) < int(args.second), "The second build must be newer")
        builds = [args.first, args.second]
    else:
        builds = [args.build]
    require(hashlib.sha256(args.package.read_bytes()).hexdigest() == PACKAGE_SHA256, "Wrong Sparkle SPM archive")
    key = public_key(args.public_key, mode)
    require(os.uname().sysname == "Darwin" and os.uname().machine == "arm64", "Requires an Apple silicon Mac")
    destination = args.destination.resolve()
    require(not destination.exists(), "Choose a fresh output directory")
    with tempfile.TemporaryDirectory(dir=destination.parent) as work:
        root = Path(work)
        package = root / "package"
        subprocess.run(["ditto", "-x", "-k", args.package, package], check=True)
        source = package / FRAMEWORK
        for build in builds:
            derived = root / "derived"
            subprocess.run([
                "xcodebuild", "-project", "Hotbar.xcodeproj", "-scheme", "Hotbar", "-configuration", "Release",
                "-derivedDataPath", derived, "build", "CODE_SIGNING_ALLOWED=NO", f"CURRENT_PROJECT_VERSION={build}",
                f"SWIFT_ACTIVE_COMPILATION_CONDITIONS={mode.flag}",
                f'FRAMEWORK_SEARCH_PATHS=$(inherited) "{source.parent}"', "OTHER_LDFLAGS=$(inherited) -framework Sparkle",
            ], cwd=ROOT, check=True)
            app = root / "pair" / build / "Hotbar.app"
            app.parent.mkdir(parents=True)
            contents = app / "Contents"
            run("ditto", derived / "Build/Products/Release/Hotbar.app", app)
            plist = contents / "Info.plist"
            info = plistlib.loads(plist.read_bytes())
            info.update(mode.config, SUPublicEDKey=key)
            plist.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            resources = contents / "Resources"
            shutil.copyfile(package / "LICENSE", resources / "Sparkle-LICENSE.txt")
            for language in ["en.lproj", "pt-BR.lproj"]:
                output = resources / language / "Updates.strings"
                if mode == REHEARSAL:
                    shutil.copyfile(HERE / language / "Updates.strings", output)
                else:
                    output.write_bytes(plistlib.dumps(update_table(language, mode), fmt=plistlib.FMT_BINARY))
            framework = contents / "Frameworks/Sparkle.framework"
            framework.parent.mkdir(exist_ok=True)
            run("ditto", source, framework)
            for name in BINARIES.values():
                relative = Path("Versions/B") / name
                run("lipo", source / relative, "-thin", "arm64", "-output", framework / relative)
            for name in ["Headers", "PrivateHeaders", "Modules"]:
                (framework / name).unlink()
                shutil.rmtree(framework / "Versions/B" / name)
            check_layout(app, build, key, mode)
        (root / "pair").rename(destination)
    print("Unsigned builds only. Each requires separate signing and verification.")


def verify(args, mode=REHEARSAL):
    require(re.fullmatch("[A-Z0-9]{10}", args.team), "Expected an approved Apple team ID")
    targets = check_layout(args.app, args.build, public_key(args.public_key, mode), mode)
    requirement = f'=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "{args.team}"'
    for target in targets:
        run("codesign", "--verify", "--strict", "-R", requirement, target)
        details = run("codesign", "-dv", "--verbose=4", target)
        require(re.search(r"^Timestamp=.+", details, re.M) and re.search(r"flags=.*runtime", details)
                and f"TeamIdentifier={args.team}" in details, f"Check the signature on {target.name}")
    run("codesign", "--verify", "--deep", "--strict", args.app)
    run("xcrun", "stapler", "validate", args.app)
    require(run("spctl", "--status") == "assessments enabled", "Gatekeeper must be enabled")
    run("spctl", "--assess", "--type", "execute", args.app)
    print("Verified signed build", args.build, "including all nested code")


def verify_signature(content, signature, key):
    require(re.fullmatch(r"[A-Za-z0-9+/]{86}==", signature), "Invalid Ed25519 signature format")
    if os.uname().sysname == "Darwin":
        result = subprocess.run(["xcrun", "swift", HERE / "verify.swift", key, signature], input=content)
    else:
        with tempfile.TemporaryDirectory() as directory:
            pub, sig, data = (Path(directory) / name for name in ["pub", "sig", "data"])
            pub.write_bytes(bytes.fromhex("302a300506032b6570032100") + base64.b64decode(key))
            sig.write_bytes(base64.b64decode(signature))
            data.write_bytes(content)
            result = subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", pub, "-keyform", "DER",
                                     "-rawin", "-in", data, "-sigfile", sig], stdout=subprocess.DEVNULL)
    require(result.returncode == 0, "Ed25519 signature check failed")


def appcast(build, size, signature, mode=REHEARSAL):
    version, _ = project_version()
    return f'''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>Hotbar</title>
<sparkle:bundleIdentifier>app.hotbar.Hotbar</sparkle:bundleIdentifier>
<item>
<title>Hotbar {version} ({build})</title>
<sparkle:version>{build}</sparkle:version>
<sparkle:shortVersionString>{version}</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
<enclosure url="{mode.enclosure.format(build=build)}" length="{size}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
</item>
</channel>
</rss>
'''.encode()


def verify_feed(signed, expected, key):
    content, prefix, tail = signed.rpartition(b"<!-- sparkle-signatures:\n")
    require(prefix and content == expected, "Feed differs from the expected item")
    match = re.fullmatch(rb"edSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\n", tail)
    require(match and int(match[2]) == len(content), "Invalid feed signature block")
    verify_signature(content, match[1].decode(), key)


class Loopback(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Host") != "127.0.0.1:41738" or self.path not in self.server.files:
            self.send_error(404)
            return
        body = self.server.files[self.path]
        self.send_response(200)
        self.send_header("Content-Type", "application/xml" if self.path.endswith(".xml") else "application/zip")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        print("GET", self.path, len(body), flush=True)

    def log_message(self, *args):
        pass


def feed(args, mode=REHEARSAL):
    require(int(args.first) < int(args.second), "Refusing a downgrade or repeat")
    key = public_key(args.public_key, mode)
    archive = args.archive.read_bytes()
    require(hashlib.sha256(archive).hexdigest() == args.sha256, "Not the approved ZIP")
    signature = args.signature.read_text().strip()
    verify_signature(archive, signature, key)
    with zipfile.ZipFile(io.BytesIO(archive)) as package:
        names = package.namelist()
        require(len(names) == len(set(names)) and all(
            ".." not in Path(name).parts and "\\" not in name
            and (name.startswith(("Hotbar.app/", "__MACOSX/Hotbar.app/"))
                 or name in ("__MACOSX/", "__MACOSX/._Hotbar.app")) for name in names),
            "Expected a single Hotbar.app")
        required = ["MacOS/Hotbar", "Info.plist", "Resources/Sparkle-LICENSE.txt"]
        required += [f"Frameworks/Sparkle.framework/Versions/B/{name}" for name in BINARIES.values()]
        required += [f"Resources/{lang}.lproj/{name}.strings" for lang in ("en", "pt-BR")
                     for name in ("Localizable", "Updates")]
        entries = {item.filename for item in package.infolist() if item.file_size > 0}
        require(all(f"Hotbar.app/Contents/{name}" in entries for name in required), "Incomplete update ZIP")
        info = plistlib.loads(package.read("Hotbar.app/Contents/Info.plist"))
        check_info(info, args.second, key, mode)
    content = appcast(args.second, len(archive), signature, mode)
    if args.command == "prepare":
        with args.appcast.open("xb") as output:
            output.write(content)
        print("Unsigned appcast. Sign this XML last, without adding the signing warning.")
        return
    signed = args.appcast.read_bytes()
    verify_feed(signed, content, key)
    print("Verified signed feed and update ZIP", flush=True)
    if args.command != "serve":
        return hashlib.sha256(signed).hexdigest(), args.sha256
    require(mode == REHEARSAL, "Only the rehearsal uses a local server")
    with HTTPServer(("127.0.0.1", 41738), Loopback) as server:
        server.files = {"/appcast.xml": signed, "/Hotbar.zip": archive}
        print("Serving only on 127.0.0.1:41738. Stop with Ctrl-C.", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(required=True, dest="command")
    pair = commands.add_parser("stage")
    pair.add_argument("package", type=Path)
    pair.add_argument("public_key", type=Path)
    pair.add_argument("first", type=build_number)
    pair.add_argument("second", type=build_number)
    pair.add_argument("destination", type=Path)
    pair.set_defaults(action=stage)
    check = commands.add_parser("verify")
    check.add_argument("app", type=Path)
    check.add_argument("public_key", type=Path)
    check.add_argument("build", type=build_number)
    check.add_argument("team")
    check.set_defaults(action=verify)
    for command in ["prepare", "verify-feed", "serve"]:
        channel = commands.add_parser(command)
        channel.add_argument("public_key", type=Path)
        channel.add_argument("first", type=build_number)
        channel.add_argument("second", type=build_number)
        channel.add_argument("archive", type=Path)
        channel.add_argument("sha256")
        channel.add_argument("signature", type=Path)
        channel.add_argument("appcast", type=Path)
        channel.set_defaults(action=feed)
    args = parser.parse_args()
    args.action(args)
