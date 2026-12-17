"""Pinned source, signed pair and live sample comparisons for managed QA."""

import json
import math
import re
from dataclasses import dataclass
from hashlib import sha256
from time import monotonic_ns

from receiver import Meter, Stop

HEAD = "905b5b692d8643250505e87fc4e94a00e54e3376"
TREE = "25760524320eebf4ce44cef142909e8c8a45bb72"
TOOL = "110f4091360e7e6772ab8e1577a7413bae27e32b4b0516b12f69768c70c69c35"
VERIFIER = "9cdaf93c8b325846608188b9f6e1e370dadd64d11f5067f726a9156471b4e74c"
SOURCE = {
    "Hotbar/HotbarUpdates.swift": "8f24942bf6236bd0474e8abe2967d0c4f56002d93ea445bc1f6c3fbe1a21bd09",
    "Hotbar/UpdateSettings.swift": "f82ef39c5ed159f7d3adf01434c0de659a1c0d1a52463c040b835042f47e5675",
    "Hotbar/FileTray.swift": "752f698fc96b80de5f9ff255a11578c18acce8f47890ed525393fd2cf8c1350f",
    "HotbarCore/Sources/HotbarCore/UpdatePolicy.swift": "2040f51f91f210b0a2b21f20c0f22127e6ddf81a67371842a2bfaaab62bad371",
    "Hotbar.xcodeproj/project.pbxproj": "17a3674a6bd896253793bcbd94208464d976d7b9a0e5765a7c3d94e7882c3c3f",
}
APP_TABLES = {
    "en": "bc54e6eeba4bb7fab5e6a26da8b27b7cba0e683bc08aa7fe1e6dc5e65dbfeb09",
    "pt-BR": "27466666a5e5df1aa43af01f4f4cd6da368217c98ddc83f89ecfa83a500d4377",
}
TABLES = {
    "en": "50523c70564a732de6290a51e3fc9a74a6d4565a0645e10486b0a489aca83ba2",
    "pt-BR": "7ab6fa2bec5bd71e21e65185c2f30d9e02f77a50b9924a39150d1531ab39ab4b",
}


def check(condition, reason):
    if not condition:
        raise Stop(reason)


def unique(entries):
    result = dict(entries)
    check(len(entries) == len(result), "duplicate field")
    return result


@dataclass(frozen=True)
class Approved:
    team: str
    key_sha256: str
    first_cdhash: str
    second_cdhash: str
    first_archive: str
    second_archive: str
    xml: str

    def __post_init__(self):
        check(re.fullmatch("[A-Z0-9]{10}", self.team), "team")
        a, b = self.first_cdhash, self.second_cdhash
        check(a != b and all(re.fullmatch("[0-9a-f]{40}", v) for v in (a, b)), "code pins")
        hashes = (self.key_sha256, self.first_archive, self.second_archive, self.xml)
        check(len(set(hashes)) == 4 and all(re.fullmatch("[0-9a-f]{64}", v) for v in hashes), "digest pins")

    def receiver(self, archive_a, archive_b, xml):
        for data, pin in zip((archive_a, archive_b, xml), (self.first_archive, self.second_archive, self.xml)):
            check(sha256(data).hexdigest() == pin, "receipt mismatch")
        return Meter(self.xml, self.second_archive)

    def request(self, old_pid=None):
        second = old_pid is not None
        return json.dumps(
            {
                "build": "20" if second else "19",
                "team": self.team,
                "cdhash": self.second_cdhash if second else self.first_cdhash,
                "keyFingerprint": self.key_sha256,
                "previousPID": old_pid,
            }
        )


def tool_pins(directory):
    for name, pin in (("rehearsal.py", TOOL), ("verify.swift", VERIFIER)):
        path = directory / name
        check(not path.is_symlink() and sha256(path.read_bytes()).hexdigest() == pin, "verification tool")
    for name, pin in SOURCE.items():
        path = directory.parents[1] / name
        check(not path.is_symlink() and sha256(path.read_bytes()).hexdigest() == pin, "driver source")


def strings(directory, language):
    check(language in TABLES, "language")
    raw = (directory / f"{language}.lproj" / "Updates.strings").read_bytes()
    check(sha256(raw).hexdigest() == TABLES[language], "updater strings")
    labels = unique(re.findall(r'^"([^"]+)" = "([^"]+)";$', raw.decode(), re.MULTILINE))
    check(len(labels) == 12, "updater table")
    path = directory.parents[1] / "Hotbar" / f"{language}.lproj" / "Localizable.strings"
    app = path.read_bytes()
    check(not path.is_symlink() and sha256(app).hexdigest() == APP_TABLES[language], "app table")
    match = re.findall(r'^"Cancel" = "([^"]+)";$', app.decode(), re.MULTILINE)
    check(len(match) == 1 and "Cancel" not in labels, "Cancel lookup")
    labels["Cancel"] = match[0]
    return labels


@dataclass(frozen=True)
class Snapshot:
    pid: int
    launched: float
    build: str
    consent: str
    librarySHA256: str
    sampled: int


def capture(probe, approved, library, old_pid=None):
    response = probe(approved.request(old_pid))
    fields = json.loads(response, object_pairs_hook=unique)
    sample = Snapshot(**fields, sampled=monotonic_ns())
    check(type(sample.pid) is int and sample.pid > 1, "PID")
    check(
        type(sample.launched) in (int, float) and math.isfinite(sample.launched) and sample.launched > 0,
        "launch date",
    )
    check(sample.build == ("19" if old_pid is None else "20") and sample.pid != old_pid, "running build")
    check(
        sample.consent in ("unset", "off") and sample.librarySHA256 == sha256(library).hexdigest(),
        "consent or data",
    )
    return sample
