"""Stage or validate one approved public HTTPS build. Never sign, serve, publish or contact a host."""

import argparse
import json
import os
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rehearsal as updates

LAST_BETA = 4
FIRST_PUBLIC = 21


def release_mode(url, fingerprint):
    updates.require(url == "https://updates.gethotbar.app/appcast.xml", "Expected the planned direct HTTPS feed")
    updates.require(re.fullmatch("[0-9a-f]{64}", fingerprint), "Expected a SHA-256 fingerprint of the decoded public key")
    config = dict(updates.POLICY, SUFeedURL=url, HotbarUpdateKeySHA256=fingerprint,
                  SUSignedFeedFailureExpirationInterval=0)
    return updates.Mode("HOTBAR_UPDATE_RELEASE", config, url.rsplit("/", 1)[0] + "/Hotbar-{build}.zip")


def public_build(value):
    updates.require(re.fullmatch("[1-9][0-9]{1,3}", value) and int(value) >= FIRST_PUBLIC,
                    f"Expected a public build of {FIRST_PUBLIC} or later")
    return value


def previous_build(value):
    updates.require(re.fullmatch("[1-9][0-9]{0,3}", value) and int(value) >= LAST_BETA,
                    f"Expected the replaced build, {LAST_BETA} or later")
    return value


def project_build(build):
    version, project = updates.project_version()
    updates.require(build == project and re.fullmatch(r"[1-9][0-9]{0,2}\.[0-9]{1,3}(\.[0-9]{1,3})?", version),
                    "Expected the project's public version and build")


def check_hosting(args, mode):
    xml_digest, zip_digest = updates.feed(args, mode)
    receipt = json.loads(args.receipt.read_bytes())
    expected = []
    for url, digest in [(mode.config["SUFeedURL"], xml_digest),
                        (mode.enclosure.format(build=args.second), zip_digest)]:
        expected.append(dict(url=url, status=200, redirects=0, location=False, setsCookie=False,
                             sha256=digest))
    updates.require(json.dumps(receipt, sort_keys=True) == json.dumps(expected, sort_keys=True),
                    "Expected direct, cookie-free 200 responses matching the verified feed and ZIP")
    print("Receipt matches both signed artifacts. This command does not observe the network.")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(required=True, dest="command")
    for name in ("stage", "verify", "prepare", "verify-feed", "check-hosting"):
        command = commands.add_parser(name)
        if name == "stage":
            command.add_argument("package", type=Path)
        elif name == "verify":
            command.add_argument("app", type=Path)
        command.add_argument("public_key", type=Path)
        command.add_argument("key_sha256")
        command.add_argument("feed_url")
        if name in ("stage", "verify"):
            command.add_argument("build", type=public_build)
            if name == "stage":
                command.add_argument("destination", type=Path)
                command.set_defaults(action=updates.stage)
            else:
                command.add_argument("team")
                command.set_defaults(action=updates.verify)
            continue
        command.add_argument("first", metavar="previous", type=previous_build)
        command.add_argument("second", metavar="build", type=public_build)
        command.add_argument("archive", type=Path)
        command.add_argument("sha256")
        command.add_argument("signature", type=Path)
        command.add_argument("appcast", type=Path)
        if name == "check-hosting":
            command.add_argument("receipt", type=Path)
            command.set_defaults(action=check_hosting)
        else:
            command.set_defaults(action=updates.feed)
    args = parser.parse_args()
    mode = release_mode(args.feed_url, args.key_sha256)
    try:
        project_build(args.build if args.command in ("stage", "verify") else args.second)
        args.action(args, mode)
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit(f"Cannot validate release input ({type(error).__name__})") from None


if __name__ == "__main__":
    main()
