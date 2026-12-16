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
ZIP = "https://updates.gethotbar.app/Hotbar-20.zip"


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.key = bytes(range(32))
        self.fingerprint = hashlib.sha256(self.key).hexdigest()
        self.mode = release.release_mode(FEED, self.fingerprint)
        self.args = SimpleNamespace(first="19", second="20", command="prepare", public_key=self.root / "public",
                                    archive=self.root / "Hotbar-20.zip", appcast=self.root / "appcast.xml",
                                    signature=self.root / "fixture.sig", receipt=self.root / "receipt.json")
        self.args.public_key.write_bytes(base64.b64encode(self.key))
        self.args.signature.write_bytes(base64.b64encode(bytes(range(64))))
        self.info = dict(self.mode.config, CFBundleIdentifier="app.hotbar.Hotbar", CFBundleVersion="20",
                         CFBundlePackageType="APPL", CFBundleExecutable="Hotbar", LSMinimumSystemVersion="26.0",
                         CFBundleDevelopmentRegion="en", CFBundleIconName="AppIcon", CFBundleShortVersionString="0.1.0",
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
        updates.check_info(self.info, "20", key, self.mode)
        with self.assertRaises(SystemExit):
            updates.check_info(self.info, "20", key, updates.REHEARSAL)
        for name in self.info:
            changed = self.info.copy()
            del changed[name]
            with self.subTest(removed=name), self.assertRaises(SystemExit):
                updates.check_info(changed, "20", key, self.mode)
        for name, value in [("NSAppTransportSecurity", {}), ("HotbarUpdateRehearsal", False),
                            ("SUPublicEDKey", "another"), ("SUFeedURL", updates.CONFIG["SUFeedURL"]),
                            ("SUSignedFeedFailureExpirationInterval", 1), ("SUVerifyUpdateBeforeExtraction", 1),
                            ("SUAutomaticallyUpdate", True), ("SUEnableSystemProfiling", True),
                            ("SUEnableAutomaticChecks", True), ("SUAllowsPackageUpdates", True),
                            ("SUAllowsKeyRotationBeforeExtraction", True), ("_SUEnableDebugUpdateCheckIntervals", True)]:
            with self.subTest(changed=name), self.assertRaises(SystemExit):
                updates.check_info({**self.info, name: value}, "20", key, self.mode)

    def test_public_disclosure_replaces_the_trial_only_line(self):
        def strings(path):
            return dict(re.findall('^"([^"]+)" = "([^"]+)";$', path.read_text(), re.M))

        with patch.object(updates, "strings", strings):
            tables = [updates.update_table(lang + ".lproj", self.mode) for lang in ["en", "pt-BR"]]
            self.assertEqual(tables[0].keys(), tables[1].keys())
            for language, table in zip(["en", "pt-BR"], tables):
                trial = updates.update_table(language + ".lproj", updates.REHEARSAL)
                self.assertEqual(len(table), 12)
                self.assertEqual(len(set(table.items()) & set(trial.items())), 11)
                disclosure, = table.keys() - trial.keys()
                self.assertIn(f'"{disclosure}"', (updates.ROOT / "Hotbar/HotbarUpdates.swift").read_text())
                self.assertIn("No tracking" if language == "en" else "sem rastreamento", table[disclosure])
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
        self.assertEqual(item.findtext("{*}version"), "20")
        self.assertEqual(item.find("enclosure").attrib["url"], ZIP)
        self.assertNotIn(b"127.0.0.1", unsigned)
        signature = self.args.signature.read_text()
        trailer = f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(unsigned)}\n-->\n".encode()
        signed = unsigned + trailer
        self.args.appcast.write_bytes(signed)
        self.args.command = "verify-feed"
        updates.feed(self.args, self.mode)
        self.assertEqual([c.args[0] for c in verifier.call_args_list[-2:]], [self.args.archive.read_bytes(), unsigned])
        for changed in [unsigned, signed.replace(ZIP.encode(), ZIP.replace("20", "21").encode()),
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
        for changed in [dict(CFBundleVersion="21"), dict(SUFeedURL="https://example.invalid/"),
                        dict(SURequireSignedFeed=False), dict(HotbarUpdateRehearsal=True),
                        dict(SUPublicEDKey="wrong"), dict(CFBundleIdentifier="other")]:
            self.archive({**self.info, **changed})
            with self.assertRaises(SystemExit):
                updates.feed(self.args, self.mode)
        self.archive(self.info)
        for first in ["20", "21"]:
            self.args.first = first
            with self.assertRaises(SystemExit):
                updates.feed(self.args, self.mode)
        self.args.first = "19"
        self.args.archive.write_bytes(self.args.archive.read_bytes() + b"!")
        with self.assertRaises(SystemExit):
            updates.feed(self.args, self.mode)
        self.assertFalse(self.args.appcast.exists())


if __name__ == "__main__":
    unittest.main(buffer=True)
