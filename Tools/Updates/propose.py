"""Crew helper: compute the exact approval lines for Rick from public data, offline.

  python3 -IB Tools/Updates/propose.py release SOURCE RUN_ID PREVIOUS
  python3 -IB Tools/Updates/propose.py publish SOURCE RUN_ID PREVIOUS BUILD_JOB_ID ARTIFACT_ID ARTIFACT_ZIP

SOURCE is an independent checkout of the exact main commit the run built, with the bound workflow.
ARTIFACT_ZIP is the run's hotbar-release-<RUN_ID> artifact as the API serves it, and ARTIFACT_ID its ID.
Check every printed field of P against what Rick asked to ship, and the printed marker against the
build job's summary, before handing him the line. Needs PyYAML.
"""

import io
import json
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gate  # noqa: E402


def plan(source, run_id, previous):
    head = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
    env = yaml.safe_load((source / gate.WORKFLOW).read_text())["env"]
    return gate.plan({k: str(v) for k, v in env.items()}, gate.facts(source, head, previous), run_id)


def marker(p, artifact_id, archive):
    names = {f"Hotbar-{p['build']}.zip", *gate.FILES.values()}
    with tempfile.TemporaryDirectory() as folder, zipfile.ZipFile(io.BytesIO(archive)) as package:
        gate.check(sorted(package.namelist()) == sorted(names), "artifact members")
        for name in names:
            (Path(folder) / name).write_bytes(package.read(name))
        m = gate.bind(p, Path(folder), artifact_id, gate.sha(archive))
    with tempfile.TemporaryDirectory() as folder:
        gate.candidate(p, m, archive, Path(folder))
    return m


def main(argv):
    command, source, run_id, previous = argv[1], Path(argv[2]), argv[3], argv[4]
    p = plan(source, run_id, previous)
    print(json.dumps(p, indent=2, sort_keys=True))
    if command == "release":
        print("HB1 release " + gate.H(p))
        return 0
    gate.check(command == "publish", "command")
    m = marker(p, argv[6], Path(argv[7]).read_bytes())
    print(gate.canonical(m).decode())
    print("HB1 publish " + gate.H(gate.decision(p, argv[5], m)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
