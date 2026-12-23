import hashlib
import http.client
import importlib.util
from pathlib import Path
import plistlib
import re
import shutil
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as XML
import zipfile


here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("rehearsal", here / "rehearsal.py")
updates = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updates)


class RehearsalTests(unittest.TestCase):
    def test_build_four_is_not_a_rehearsal_version(self):
        with self.assertRaises(SystemExit):
            updates.build_number("4")
        self.assertEqual(updates.build_number("5"), "5")

    def test_build_four_tables(self):
        def strings(file):
            lines = file.read_text().splitlines()
            table = dict(re.fullmatch(r'"(.+)" = "(.+)";', line).groups() for line in lines)
            self.assertEqual(len(table), len(lines))
            return table

        with tempfile.TemporaryDirectory() as directory, patch.object(updates, "strings", strings):
            resources = Path(directory)
            for language in ["en.lproj", "pt-BR.lproj"]:
                folder = resources / language
                folder.mkdir()
                shutil.copyfile(updates.ROOT / "Hotbar" / language / "Localizable.strings", folder / "Localizable.strings")
                shutil.copyfile(here / language / "Updates.strings", folder / "Updates.strings")
            en = strings(resources / "en.lproj/Localizable.strings")
            pt = strings(resources / "pt-BR.lproj/Localizable.strings")
            self.assertEqual(len(en), 283)
            self.assertEqual(en.keys(), pt.keys())
            self.assertEqual(pt["File Tray"], "Bandeja de arquivos")
            self.assertEqual(pt["Drag to copy"], "Arraste para copiar")
            updates.check_localizations(resources)
            for language in ["en.lproj", "pt-BR.lproj"]:
                path = resources / language / "Localizable.strings"
                original = path.read_text()
                for changed in ["\n".join(original.splitlines()[:240]), original + '"Extra" = "Extra";\n',
                                original.replace('"File Tray" = "', '"File Tray" = "Changed ')]:
                    path.write_text(changed)
                    with self.assertRaises(SystemExit):
                        updates.check_localizations(resources)
                path.write_text(original)

    def test_package(self):
        self.assertEqual(hashlib.sha256(package.read_bytes()).hexdigest(), updates.PACKAGE_SHA256)
        self.assertIn(updates.PACKAGE_SHA256, (source / "Package.swift").read_text())
        with zipfile.ZipFile(package) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(hashlib.sha256(archive.read("LICENSE")).hexdigest(), updates.LICENSE_SHA256)
            self.assertEqual(archive.read("LICENSE"), (source / "LICENSE").read_bytes())
            library, = plistlib.loads(archive.read("Sparkle.xcframework/Info.plist"))["AvailableLibraries"]
            self.assertEqual(set(library["SupportedArchitectures"]), {"arm64", "x86_64"})
            self.assertEqual(library["SupportedPlatform"], "macos")
            prefix = str(updates.FRAMEWORK / "Versions/B") + "/"
            executables = {item.filename[len(prefix):] for item in archive.infolist()
                           if item.filename.startswith(prefix) and not item.is_dir() and item.external_attr >> 16 & 0o111}
            self.assertEqual(executables, set(updates.BINARIES.values()))
            for name in archive.namelist():
                if name.startswith(prefix) and name.endswith("/Info.plist"):
                    info = plistlib.loads(archive.read(name))
                    self.assertEqual(info["LSMinimumSystemVersion"], "12.0")
                    self.assertEqual(info["CFBundleShortVersionString"], updates.SPARKLE)

    def test_signature_and_envelope(self):
        tests = source / "Tests"
        upstream = (tests / "SUSignatureVerifierTest.m").read_text()
        key = re.search(r'_pubEdKey = @"([^"]+)"', upstream)[1]
        signature = re.search(r'validSig = @"([a-zA-Z0-9+/]{86}==)"', upstream)[1]
        content = (tests / "Resources/signed-test-file.txt").read_bytes()
        updates.verify_signature(content, signature, key)
        with self.assertRaises(SystemExit):
            updates.verify_signature(content + b".", signature, key)
        trailer = f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(content)}\n-->\n".encode()
        updates.verify_feed(content + trailer, content, key)
        changed = b"!" + content[1:]
        for feed, expected in [(content, content), (content + trailer + b" ", content),
                               (content + trailer, changed), (changed + trailer, changed),
                               (content + trailer.replace(b"length: ", b"length: 1"), content)]:
            with self.assertRaises(SystemExit):
                updates.verify_feed(feed, expected, key)

    def test_feed(self):
        for number in ["-5", "3", "", "4.0", "0005", "10000"]:
            with self.assertRaises(SystemExit):
                updates.build_number(number)
        with patch.object(updates, "project_version", return_value=("1.0", "21")):
            channel = XML.fromstring(updates.appcast("19", 42, "fixture")).find("channel")
        ns = {"s": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
        self.assertEqual(channel.findtext("s:bundleIdentifier", namespaces=ns), "app.hotbar.Hotbar")
        item, = channel.findall("item")
        self.assertEqual(item.findtext("s:version", namespaces=ns), "19")
        self.assertEqual(item.findtext("s:shortVersionString", namespaces=ns), "1.0")
        self.assertEqual(item.findtext("title"), "Hotbar 1.0 (19)")
        self.assertEqual(item.findtext("s:minimumSystemVersion", namespaces=ns), "26.0")
        self.assertEqual(item.findtext("s:hardwareRequirements", namespaces=ns), "arm64")
        enclosure = item.find("enclosure")
        self.assertEqual(enclosure.attrib["url"], "http://127.0.0.1:41738/Hotbar.zip")
        self.assertEqual(enclosure.attrib["length"], "42")
        self.assertEqual(enclosure.attrib["{" + ns["s"] + "}edSignature"], "fixture")

    def test_only_exact_loopback_requests(self):
        with updates.HTTPServer(("127.0.0.1", 0), updates.Loopback) as server:
            server.files = {"/appcast.xml": b"feed", "/Hotbar.zip": b"update"}
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                for path, host, status in [("/appcast.xml", "127.0.0.1:41738", 200),
                                           ("/Hotbar.zip", "127.0.0.1:41738", 200),
                                           ("/appcast.xml?extra", "127.0.0.1:41738", 404),
                                           ("/appcast.xml", "example.invalid", 404),
                                           ("/", "127.0.0.1:41738", 404)]:
                    conn = http.client.HTTPConnection(*server.server_address, timeout=5)
                    conn.request("GET", path, headers={"Host": host})
                    response = conn.getresponse()
                    self.assertEqual(response.status, status)
                    self.assertIsNone(response.getheader("Location"))
                    if status == 200:
                        self.assertEqual(response.read(), server.files[path])
                    conn.close()
            finally:
                server.shutdown()
                thread.join()

    def test_controls(self):
        sources = ["HotbarUpdates.swift", "UpdateSettings.swift", "UpdatePrompt.swift", "MainMenu.swift"]
        code = "\n".join((updates.ROOT / "Hotbar" / file).read_text() for file in sources)
        keys = set(re.findall(r'updateText\(\s*"([^"]+)"\s*\)', code))
        self.assertEqual(len(keys), 21)
        self.assertIn("File Tray is in use. Finish the transfer or choose Clear on the shelf, then try again.", keys)
        for language in ["en", "pt-BR"]:
            lines = (here / f"{language}.lproj/Updates.strings").read_text().splitlines()
            pairs = dict(re.fullmatch(r'"([^"]+)" = "([^"]+)";', line).groups() for line in lines)
            self.assertEqual(len(lines), len(pairs))
            self.assertEqual(keys, pairs.keys())
            for key, value in pairs.items():
                self.assertEqual(key.count("%@"), value.count("%@"))
                self.assertEqual(language == "en", key == value)


if __name__ == "__main__":
    package, source = map(Path, sys.argv[1:])
    unittest.main(argv=[sys.argv[0]])
