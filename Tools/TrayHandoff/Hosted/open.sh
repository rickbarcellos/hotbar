#!/bin/bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ "${GITHUB_REF:-}" == refs/heads/tray-finder-check && "$(uname -s)" == Darwin ]]
work=$1
driver=$2
base=3451083ebe8718b829ec9a345a0946bd064fbf42
git fetch -q --no-tags --depth=1 "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY.git" "$base"
mkdir "$work/base"
git archive "$base" | tar -x -C "$work/base"
for side in base product; do
    xcodebuild -quiet -project "$work/$side/Hotbar.xcodeproj" -scheme Hotbar -configuration Release \
        -derivedDataPath "$work/$side-release" -disableAutomaticPackageResolution build
done
"$driver" fixture "$work/bench.json" --pages 6
for round in 1 2 3 4 5; do
    for side in base product; do
        app="$work/$side-release/Build/Products/Release/Hotbar.app"
        csv="$work/$side-$round.csv"
        open -g -n -W --env HOTBAR_BENCH="$csv" --env HOTBAR_LIBRARY="$work/bench.json" "$app"
        test -s "$csv"
    done
done
python3 -I - "$work" <<'PY'
import csv, math, os, pathlib, statistics, sys
root = pathlib.Path(sys.argv[1])
print("VM cores", os.cpu_count(), "load", round(os.getloadavg()[0], 2))
for side in ("base", "product"):
    for n in range(1, 6):
        with (root / f"{side}-{n}.csv").open() as f:
            rows = [r for r in csv.DictReader(f) if r["kind"] == "sample"]
        if len(rows) != 100 or len({r["index"] for r in rows}) != 100:
            sys.exit(1)
        for name in ("show_us", "commit_us"):
            xs = sorted(float(r[name]) for r in rows)
            if not all(math.isfinite(x) and x > 0 for x in xs):
                sys.exit(1)
            print(side, n, name, "p50", round(statistics.median(xs), 1), "p95", round(xs[94], 1))
PY
