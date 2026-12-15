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
    sides=(base product)
    if ((round % 2 == 0)); then sides=(product base); fi
    for side in "${sides[@]}"; do
        app="$work/$side-release/Build/Products/Release/Hotbar.app"
        csv="$work/$side-$round.csv"
        python3 -I - "$app" "$csv" "$work/bench.json" <<'PY'
import subprocess, sys
app, csv, fixture = sys.argv[1:]
subprocess.run(["open", "-g", "-n", "-W", "--env", "HOTBAR_BENCH=" + csv,
                "--env", "HOTBAR_LIBRARY=" + fixture, app], timeout=60, check=True)
PY
        test -s "$csv"
    done
done
python3 -I - "$work" <<'PY'
import csv, math, os, pathlib, runpy, statistics, sys
root = pathlib.Path(sys.argv[1])
analysis = runpy.run_path(str(root / "base/Tools/Bench/analyze.py"))
pct = analysis["pct"]
print("VM cores", os.cpu_count(), "load", round(os.getloadavg()[0], 2))
for side in ("base", "product"):
    for n in range(1, 6):
        with (root / f"{side}-{n}.csv").open() as f:
            all_rows = list(csv.DictReader(f))
        if len(all_rows) != 101 or all_rows[0]["kind"] != "warm":
            sys.exit(1)
        rows = [r for r in all_rows if r["kind"] == "sample"]
        if [int(r["index"]) for r in rows] != list(range(1, 101)):
            sys.exit(1)
        visible = sum(bool(r["view_tick_us"]) and r["display"] == r["link_display"] for r in rows)
        hz = statistics.median(float(r["refresh_hz"]) for r in rows)
        worst = max(int(r["frames"]) for r in rows)
        for name in ("show_us", "commit_us"):
            xs = sorted(float(r[name]) for r in rows)
            if not all(math.isfinite(x) and x > 0 for x in xs):
                sys.exit(1)
            print(side, n, name, "p50", round(pct(xs, .5), 1), "p95", round(pct(xs, .95), 1))
        share, latest = analysis["uniform_arrival"](xs, 1e6 / hz)
        print(side, n, "visible", visible, "hz", hz, "first", round(share * 100, 1), "worst", worst, latest)
PY
