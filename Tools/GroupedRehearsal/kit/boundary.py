"""One import-only call from the reviewed managed QA step. No standalone authority."""

import importlib.machinery
import os
import platform
import pwd
import sys
from contextlib import contextmanager, suppress
from dataclasses import asdict
from itertools import repeat
from pathlib import Path
from types import ModuleType

import push
from push import ROOT, canonical, require, sha

_invocation = repeat(True, 1)
PINS = {
    "audit": "07164b674b5049d82b8479e86571b745a1dc52733bb73400eec391414e1f0b41",
    "receipt": "beaf3cb677b363b97b00413948bb3e3664ff012a1acc4e9fcba598a5833ead91",
}
HOME = Path("/Users/runner")
APP = HOME / "Applications/Hotbar.app"
LIBRARY = HOME / "Library/Application Support/Hotbar/library.json"
SAFE_ENV = {
    "HOME",
    "PATH",
    "TMPDIR",
    "RUNNER_TEMP",
    "DEVELOPER_DIR",
    "GITHUB_ACTIONS",
    "RUNNER_ENVIRONMENT",
    "GITHUB_EVENT_NAME",
    "GITHUB_ACTOR",
    "GITHUB_ACTOR_ID",
    "GITHUB_TRIGGERING_ACTOR",
    "GITHUB_REPOSITORY_ID",
    "GITHUB_REPOSITORY_OWNER_ID",
    "GITHUB_JOB",
    "GITHUB_REF_TYPE",
    "GITHUB_RUN_ATTEMPT",
    "GITHUB_REPOSITORY",
    "GITHUB_REF",
    "GITHUB_RUN_ID",
    "GITHUB_SHA",
}


def file_bytes(path, limit=512 * 1024 * 1024):
    require(path.is_absolute() and path.resolve(strict=True) == path, "noncanonical input")
    info = path.stat()
    require(path.is_file() and info.st_nlink == 1 and 0 < info.st_size <= limit, "input file")
    data = path.read_bytes()
    require(len(data) == info.st_size, "unstable input")
    return data


def pinned(name, path, digest):
    data = file_bytes(path, 256 * 1024)
    require(sha(data) == digest, "unapproved module")
    if name in sys.modules:
        require(name in PINS and Path(sys.modules[name].__file__ or "") == path, "unexpected import")
        return
    module = ModuleType(name)
    module.__file__ = str(path)
    module.__dict__["print"] = lambda *args, **kwargs: None
    sys.modules[name] = module

    class CheckedSource(importlib.machinery.SourceFileLoader):
        def get_code(self, fullname):
            return self.source_to_code(data, str(path))

    CheckedSource(name, str(path)).exec_module(module)


def load(source):
    require(Path(__file__) == ROOT / "boundary.py" and Path(sys.path[0]) == ROOT, "runtime origin")
    for name in ("consumer", "receiver", "rehearsal", "listener", "session"):
        require(name not in sys.modules, "unclean interpreter")
    for name, digest in PINS.items():
        pinned(name, ROOT / (name + ".py"), digest)
    import audit
    import consumer
    import receipt

    scope = push.contract()["scope"]
    require(
        consumer.HEAD == receipt.HEAD == scope["candidate"]
        and consumer.TREE == receipt.TREE == scope["tree"]
        and audit.BASE == scope["base"]
        and audit.BUNDLE == scope["source_bundle_sha256"]
        and audit.TOOL == scope["cli_sha256"]
        and audit.PACKAGE == scope["package_sha256"]
        and audit.HELPERS == {"rehearsal.py": consumer.TOOL, "verify.swift": consumer.VERIFIER},
        "source and package",
    )
    tools = source / "Tools/Updates"
    consumer.tool_pins(tools)
    for language in ("en", "pt-BR"):
        consumer.strings(tools, language)
    pinned("rehearsal", tools / "rehearsal.py", consumer.TOOL)


def pair(document, plain):
    import receipt

    require(type(plain) is bytes and 0 < len(plain) <= 512 * 1024 * 1024, "handoff")
    job = document["binding"]
    item = receipt.inspect(plain, document["handoff_sha"], job["run_id"], job["head"], document["commitment"])
    require(item["accepted"] == document["accepted"], "ordered acceptance fingerprints")
    pins = item["trust"]
    require(
        pins["delivery"] == document["delivery"]
        and len({push.pin(pins[k]) for k in ("key", "team", "leaf", "delivery")}) == 4,
        "identity",
    )
    payload = receipt.members(plain, receipt.FILES | {"receipt.json"})
    for name, digest in (
        ("Hotbar-19.zip", document["a_sha"]),
        ("Hotbar.zip", document["b_sha"]),
        ("appcast.xml", document["feed_sha"]),
    ):
        require(sha(payload[name]) == digest, "independent archive pins")
    return pins, payload


def native_input(document, pins, team):
    from consumer import Approved

    require(sha(team.encode("ascii")) == pins["team"], "approved team")
    approved = Approved(
        team,
        pins["key"],
        document["a_cdhash"],
        document["b_cdhash"],
        document["a_sha"],
        document["b_sha"],
        document["feed_sha"],
    )
    fields = asdict(approved)
    require(set(fields) == set(push.contract()["consumer_fields"]), "approved projection")
    return approved, canonical(document["binding"]) + b"\n" + canonical(fields)


def match_environment(document, env):
    require(set(env) == SAFE_ENV, "unclean process")
    for key, value in {
        "GITHUB_ACTIONS": "true",
        "GITHUB_RUN_ATTEMPT": "1",
        "GITHUB_EVENT_NAME": "push",
        "RUNNER_ENVIRONMENT": "github-hosted",
        "GITHUB_ACTOR": "rickbarcellos",
        "GITHUB_ACTOR_ID": document["owner_id"],
        "GITHUB_TRIGGERING_ACTOR": "rickbarcellos",
        "GITHUB_REPOSITORY_ID": "1486946646",
        "GITHUB_REPOSITORY_OWNER_ID": document["owner_id"],
        "GITHUB_JOB": "functional",
        "GITHUB_REF_TYPE": "branch",
        "HOME": str(HOME),
        "GITHUB_REPOSITORY": "rickbarcellos/hotbar",
        "GITHUB_REF": "refs/heads/native-upgrade-19-20-4",
        "GITHUB_RUN_ID": document["run_id"],
        "GITHUB_SHA": document["head"],
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "DEVELOPER_DIR": "/Applications/Xcode_27.2.app/Contents/Developer",
    }.items():
        require(env[key] == value, "host identity")


def host(document):
    env = os.environ
    require(
        sys.flags.isolated
        and sys.flags.dont_write_bytecode
        and sys.platform == "darwin"
        and platform.machine() == "arm64"
        and os.geteuid() != 0,
        "platform",
    )
    match_environment(document["binding"], env)
    require(platform.mac_ver()[0].split(".")[0] in ("26", "27") and Path.home() == HOME, "disposable Mac")
    account = pwd.getpwuid(os.geteuid())
    require(
        os.getuid() == os.geteuid() and account.pw_name == "runner" and account.pw_dir == str(HOME),
        "unexpected account",
    )
    temp = Path(env["RUNNER_TEMP"])
    require(
        temp.resolve(strict=True) == temp and temp.is_relative_to(HOME) and temp.name == "_temp", "work root"
    )
    for relative in (
        "Preferences/app.hotbar.Hotbar.plist",
        "Caches/app.hotbar.Hotbar",
        "Saved Application State/app.hotbar.Hotbar.savedState",
    ):
        require(not os.path.lexists(HOME / "Library" / relative), "existing app data")
    require(
        APP.resolve() == APP
        and not os.path.lexists(APP)
        and not os.path.lexists("/Applications/Hotbar.app")
        and not os.path.lexists(LIBRARY.parent)
        and LIBRARY.resolve() == LIBRARY,
        "fresh account",
    )
    return temp


def outcome(result):
    update = {
        "feeds": 3,
        "archives": 1,
        "declined_without_download": True,
        "held_for_downloading": True,
        "automatic": "off",
        "handover": "new-signed-process",
        "recheck": "current",
        "quit": "normal",
    }
    expected = {
        "result": "grouped-19-20",
        "portuguese": update | {"language": "pt-BR", "setup": "onboarding", "library": "identical"},
        "populated": update
        | {
            "language": "en",
            "library": "identical-populated",
            "shortcuts": "pages-opened-before-and-after",
            "companion": "paired-page-after-update",
            "tray": "blocked-until-copied",
            "copy": "identical",
        },
    }
    return "PASS functional-19-20" if push.canonical(result) == push.canonical(expected) else "FAIL incomplete"


@contextmanager
def private_output():
    with open(os.devnull, "wb") as sink:
        saved = [os.dup(fd) for fd in (1, 2)]
        try:
            for fd in (1, 2):
                os.dup2(sink.fileno(), fd)
            yield
        finally:
            for fd, original in enumerate(saved, 1):
                os.dup2(original, fd)
                os.close(original)


def consume(checked: bytes, handoff: bytes, source: Path, workflow: bytes) -> str:
    with suppress(Exception, SystemExit):
        require(next(_invocation, False), "single attempt")
        document = push.compare(checked, workflow)
        temp = host(document)
        require(
            temp in ROOT.parents
            and temp in source.parents
            and source.resolve(strict=True) == source
            and not ROOT.is_relative_to(source)
            and not source.is_relative_to(ROOT),
            "separate private staging",
        )
        with private_output():
            load(source)
            pins, payload = pair(document, handoff)
            from session import run

            return outcome(run(temp, document, pins, payload))
    return "FAIL incomplete"


if __name__ == "__main__":
    raise SystemExit("FAIL incomplete")
