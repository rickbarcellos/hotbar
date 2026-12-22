import base64
import hashlib
import json
from pathlib import Path
import plistlib
import re
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as XML
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import release
from release import updates


FEED = "https://updates.gethotbar.app/appcast.xml"
ZIP = "https://updates.gethotbar.app/Hotbar-21.zip"


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        project = patch.object(updates, "project_version", return_value=("1.0", "21"))
        project.start()
        self.addCleanup(project.stop)
        self.key = bytes(range(32))
        self.fingerprint = hashlib.sha256(self.key).hexdigest()
        self.mode = release.release_mode(FEED, self.fingerprint)
        self.args = SimpleNamespace(first="4", second="21", command="prepare", public_key=self.root / "public",
                                    archive=self.root / "Hotbar-21.zip", appcast=self.root / "appcast.xml",
                                    signature=self.root / "fixture.sig", receipt=self.root / "receipt.json")
        self.args.public_key.write_bytes(base64.b64encode(self.key))
        self.args.signature.write_bytes(base64.b64encode(bytes(range(64))))
        self.info = dict(self.mode.config, CFBundleIdentifier="app.hotbar.Hotbar", CFBundleVersion="21",
                         CFBundlePackageType="APPL", CFBundleExecutable="Hotbar", LSMinimumSystemVersion="26.0",
                         CFBundleDevelopmentRegion="en", CFBundleIconName="AppIcon", CFBundleShortVersionString="1.0",
                         SUPublicEDKey=updates.public_key(self.args.public_key, self.mode))

    def archive(self, info, missing=None):
        with zipfile.ZipFile(self.args.archive, "w") as package:
            package.writestr("Hotbar.app/Contents/Info.plist", plistlib.dumps(info))
            files = ["MacOS/Hotbar", "Resources/Sparkle-LICENSE.txt"]
            files.extend(f"Frameworks/Sparkle.framework/Versions/B/{name}" for name in updates.BINARIES.values())
            files.extend(f"Resources/{lang}.lproj/{name}.strings" for lang in ("en", "pt-BR")
                         for name in ("Localizable", "Updates"))
            for name in files:
                if name != missing:
                    package.writestr("Hotbar.app/Contents/" + name, b"fixture")
        self.args.sha256 = hashlib.sha256(self.args.archive.read_bytes()).hexdigest()

    def test_only_the_planned_feed_and_pinned_public_key(self):
        for url in ["", "https://gethotbar.app/appcast.xml", updates.CONFIG["SUFeedURL"],
                    FEED.replace("https:", "http:"), FEED + "?extra", FEED.replace(".app/", ".app:443/"),
                    FEED + "#here", FEED.replace("updates.", "user@updates.")]:
            with self.subTest(url=url), self.assertRaises(SystemExit):
                release.release_mode(url, self.fingerprint)
        for digest in ["", self.fingerprint.upper(), "not a pin"]:
            with self.assertRaises(SystemExit):
                release.release_mode(FEED, digest)
        for key in [b"", b"not a key", bytes(32), self.key[:-1], self.key[::-1], self.key + b"\x00"]:
            self.args.public_key.write_bytes(base64.b64encode(key))
            with self.assertRaises(SystemExit):
                updates.public_key(self.args.public_key, self.mode)

    def test_production_rejects_mixed_or_incomplete_configuration(self):
        self.assertEqual(self.mode.flag, "HOTBAR_UPDATE_RELEASE")
        self.assertEqual(self.mode.config["SUSignedFeedFailureExpirationInterval"], 0)
        self.assertNotIn("NSAppTransportSecurity", self.info)
        self.assertNotIn("HotbarUpdateRehearsal", self.info)
        key = self.info["SUPublicEDKey"]
        updates.check_info(self.info, "21", key, self.mode)
        with self.assertRaises(SystemExit):
            updates.check_info(self.info, "21", key, updates.REHEARSAL)
        for name in self.info:
            changed = self.info.copy()
            del changed[name]
            with self.subTest(removed=name), self.assertRaises(SystemExit):
                updates.check_info(changed, "21", key, self.mode)
        for name, value in [("NSAppTransportSecurity", {}), ("HotbarUpdateRehearsal", False),
                            ("SUPublicEDKey", "another"), ("SUFeedURL", updates.CONFIG["SUFeedURL"]),
                            ("SUSignedFeedFailureExpirationInterval", 1), ("SUVerifyUpdateBeforeExtraction", 1),
                            ("SUAutomaticallyUpdate", True), ("SUEnableSystemProfiling", True),
                            ("SUEnableAutomaticChecks", True), ("SUAllowsPackageUpdates", True),
                            ("SUAllowsKeyRotationBeforeExtraction", True), ("_SUEnableDebugUpdateCheckIntervals", True)]:
            with self.subTest(changed=name), self.assertRaises(SystemExit):
                updates.check_info({**self.info, name: value}, "21", key, self.mode)

    def test_public_disclosure_replaces_the_trial_only_line(self):
        def strings(path):
            return dict(re.findall('^"([^"]+)" = "([^"]+)";$', path.read_text(), re.M))

        with patch.object(updates, "strings", strings):
            tables = [updates.update_table(lang + ".lproj", self.mode) for lang in ["en", "pt-BR"]]
            self.assertEqual(tables[0].keys(), tables[1].keys())
            for language, table in zip(["en", "pt-BR"], tables):
                trial = updates.update_table(language + ".lproj", updates.REHEARSAL)
                self.assertEqual(len(table), 21)
                self.assertEqual(len(set(table.items()) & set(trial.items())), 19)
                public = table.keys() - trial.keys()
                self.assertEqual(len(public), 2)
                for key in public:
                    self.assertIn(f'"{key}"', (updates.ROOT / "Hotbar/HotbarUpdates.swift").read_text())
                    self.assertIn("No tracking" if language == "en" else "sem rastreamento", table[key])
                self.assertNotRegex(str(table), "local test server|servidor de teste|127\\.0\\.0\\.1")

    def test_unsigned_archive_rejected_before_creating_feed(self):
        self.archive(self.info)
        with self.assertRaises(SystemExit):
            updates.feed(self.args, self.mode)
        self.assertFalse(self.args.appcast.exists())

    @patch.object(updates, "verify_signature")
    def test_release_envelope_and_hosting_receipt_with_simulated_signatures(self, verifier):
        self.archive(self.info)
        updates.feed(self.args, self.mode)
        unsigned = self.args.appcast.read_bytes()
        channel = XML.fromstring(unsigned).find("channel")
        self.assertEqual(channel.findtext("{*}bundleIdentifier"), "app.hotbar.Hotbar")
        item, = channel.findall("item")
        self.assertEqual(item.findtext("{*}version"), "21")
        self.assertEqual(item.findtext("{*}shortVersionString"), "1.0")
        self.assertEqual(item.findtext("title"), "Hotbar 1.0 (21)")
        self.assertEqual(item.find("enclosure").attrib["url"], ZIP)
        self.assertNotIn(b"127.0.0.1", unsigned)
        signature = self.args.signature.read_text()
        trailer = f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(unsigned)}\n-->\n".encode()
        signed = unsigned + trailer
        self.args.appcast.write_bytes(signed)
        self.args.command = "verify-feed"
        updates.feed(self.args, self.mode)
        self.assertEqual([c.args[0] for c in verifier.call_args_list[-2:]], [self.args.archive.read_bytes(), unsigned])
        for changed in [unsigned, signed.replace(ZIP.encode(), ZIP.replace("21", "22").encode()),
                        signed.replace(b"https", b"htTps"), signed.replace(b"arm64", b"x8664")]:
            self.args.appcast.write_bytes(changed)
            with self.assertRaises(SystemExit):
                updates.feed(self.args, self.mode)
        self.args.appcast.write_bytes(signed)
        self.args.command = "check-hosting"
        rows = [dict(url=url, status=200, location=False, redirects=0, setsCookie=False, sha256=digest)
                for url, digest in [(FEED, hashlib.sha256(signed).hexdigest()), (ZIP, self.args.sha256)]]
        self.args.receipt.write_text(json.dumps(rows))
        release.check_hosting(self.args, self.mode)
        for i in [0, 1]:
            for field, value in [("status", 302), ("location", True), ("redirects", 1), ("setsCookie", True),
                                 ("url", ZIP + "?alt"), ("sha256", "wrong")]:
                changed = rows.copy()
                changed[i] = {**rows[i], field: value}
                self.args.receipt.write_text(json.dumps(changed))
                with self.subTest(index=i, field=field), self.assertRaises(SystemExit):
                    release.check_hosting(self.args, self.mode)

    @patch.object(updates, "verify_signature")
    def test_reject_wrong_payload_or_version_before_feed_creation(self, _):
        for missing in ["MacOS/Hotbar", "Resources/Sparkle-LICENSE.txt", "Resources/pt-BR.lproj/Updates.strings",
                        "Frameworks/Sparkle.framework/Versions/B/Autoupdate"]:
            self.archive(self.info, missing)
            with self.assertRaises(SystemExit):
                updates.feed(self.args, self.mode)
        for changed in [dict(CFBundleVersion="22"), dict(CFBundleShortVersionString="0.1.0"),
                        dict(SUFeedURL="https://example.invalid/"),
                        dict(SURequireSignedFeed=False), dict(HotbarUpdateRehearsal=True),
                        dict(SUPublicEDKey="wrong"), dict(CFBundleIdentifier="other")]:
            self.archive({**self.info, **changed})
            with self.assertRaises(SystemExit):
                updates.feed(self.args, self.mode)
        self.archive(self.info)
        for first in ["21", "22"]:
            self.args.first = first
            with self.assertRaises(SystemExit):
                updates.feed(self.args, self.mode)
        self.args.first = "4"
        self.args.archive.write_bytes(self.args.archive.read_bytes() + b"!")
        with self.assertRaises(SystemExit):
            updates.feed(self.args, self.mode)
        self.assertFalse(self.args.appcast.exists())

    def test_public_builds_follow_the_beta_and_match_the_project(self):
        for value in ["21", "22", "9999"]:
            self.assertEqual(release.public_build(value), value)
        for value in ["", "4", "19", "20", "021", "10000", "21.0", "-21"]:
            with self.subTest(build=value), self.assertRaises(SystemExit):
                release.public_build(value)
        for value in ["4", "21"]:
            self.assertEqual(release.previous_build(value), value)
        for value in ["", "3", "04", "10000"]:
            with self.subTest(previous=value), self.assertRaises(SystemExit):
                release.previous_build(value)
        release.project_build("21")
        with self.assertRaises(SystemExit):
            release.project_build("22")
        with patch.object(updates, "project_version", return_value=("0.1.0", "21")), self.assertRaises(SystemExit):
            release.project_build("21")


class ProjectVersionTests(unittest.TestCase):
    def read(self, project):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "Hotbar.xcodeproj").mkdir()
            (root / "Hotbar.xcodeproj/project.pbxproj").write_text(project)
            with patch.object(updates, "ROOT", root):
                return updates.project_version()

    def test_reads_the_release_app_configuration_only(self):
        source = (updates.ROOT / "Hotbar.xcodeproj/project.pbxproj").read_text()
        blocks = list(re.finditer(r"(?s)buildSettings = \{\n(.*?)\n\t+\};\n\t+name = (\w+);", source))
        app = [b for b in blocks if "PRODUCT_BUNDLE_IDENTIFIER = app.hotbar.Hotbar;" in b[1]]
        self.assertEqual([b[2] for b in app], ["Release"])
        debug = [b for b in blocks if "PRODUCT_BUNDLE_IDENTIFIER = app.hotbar.Hotbar.debug;" in b[1]]
        self.assertEqual([b[2] for b in debug], ["Debug"])

        def project(release, other=("7.7", "77")):
            text = source
            for block, (version, build) in [(app[0][1], release), (debug[0][1], other)]:
                changed = re.sub(r"MARKETING_VERSION = [^;]+;", f"MARKETING_VERSION = {version};", block)
                changed = re.sub(r"CURRENT_PROJECT_VERSION = [^;]+;", f"CURRENT_PROJECT_VERSION = {build};", changed)
                text = text.replace(block, changed)
            return text

        self.assertEqual(self.read(project(("1.0", "21"))), ("1.0", "21"))
        self.assertEqual(self.read(project(("1.0.1", "22"))), ("1.0.1", "22"))
        for release_values in [("1.0", "021"), ("1.0", "x"), ("one", "21"), ("1", "21"), ("1.0", "")]:
            with self.subTest(release=release_values), self.assertRaises(SystemExit):
                self.read(project(release_values))
        with self.assertRaises(SystemExit):
            self.read(source.replace("= app.hotbar.Hotbar;", "= other;"))
        with self.assertRaises(SystemExit):
            two = source.replace("app.hotbar.Hotbar.debug;", "app.hotbar.Hotbar;")
            self.read(two.replace("name = Debug;", "name = Release;"))


if __name__ == "__main__":
    unittest.main(buffer=True)
