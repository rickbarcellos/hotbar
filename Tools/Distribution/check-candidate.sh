#!/bin/bash
set -euo pipefail

[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "$(uname -m)" == arm64 ]]
sw_vers -productVersion
xcodebuild -version
spctl --status 2>&1 | grep -E '^assessments (enabled|disabled)' || echo 'Assessment policy not reported'
openssl version | cut -d' ' -f1-2
work=$(mktemp -d)
hd=.agents/skills/verify-hotbar/scripts/hd
evidence="$work/evidence"
log="$work/diagnostics"
project=Hotbar.xcodeproj
release="$work/build/Build/Products/Release/Hotbar.app"
copy="$work/installed/Hotbar.app"
image="$work/Hotbar.dmg"
cases=(K7 A1 A3 A4 A5 A9 H2 H3 H6 H7 J1 J3 J7 K1 K3 K6 L1 L2 L3 L4 O1 O3 P2 P3)
failures=0
check() {
    local title=$1
    shift
    if "$@" >"$log" 2>&1; then
        echo "$title passed"
    else
        echo "$title failed"
        grep -oE 'error: .+' "$log" | grep -Ev '[/@]' | head -10 || true
        return 1
    fi
}
check 'Release build' xcodebuild -quiet -project "$project" -scheme Hotbar -configuration Release \
    -derivedDataPath "$work/build" CURRENT_PROJECT_VERSION=2 build
check 'Bundle and architecture' bash -ex Tools/Distribution/verify-app.sh "$release" || {
    echo "Bundle check stopped at step $(grep -c '^+ ' "$log")"
    failures=1
}
if check 'Disk image creation' bash Tools/Distribution/make-image.sh "$release" "$image"; then
    if ! check 'Mount, copy, eject and verify' bash -ex Tools/Distribution/verify-image.sh "$image" "$release" "$copy"; then
        echo "Image check stopped at step $(grep -c '^+ ' "$log")"
        failures=1
    fi
    check 'Finder icon colors' swift Tools/Distribution/check-icon.swift "$copy" || failures=1
    check 'Copied Release first-run window and quit' swift Tools/Distribution/smoke.swift "$copy" || failures=1
else
    failures=1
fi

debug="$work/build/Build/Products/Debug/Hotbar.app"
check 'Debug build' xcodebuild -quiet -project "$project" -scheme Hotbar -configuration Debug \
    -derivedDataPath "$work/build" build
check 'Driver build' swift build -c release --package-path Tools/HotbarDrive
trap '"$hd" cleanup >/dev/null 2>&1' EXIT
check 'Launch' "$hd" launch --app "$debug" --out "$evidence"
check 'Driver preflight' "$hd" doctor --app "$debug"
check 'Driver run' "$hd" run "${cases[@]}" --immediate
check 'Cleanup' "$hd" cleanup
trap - EXIT
python3 -I - "$evidence" "${cases[@]}" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
expected = sys.argv[2:]
summary = json.loads((root / "summary.json").read_text())
rows = {case["id"]: case["status"] for case in summary["cases"]}
for name in expected:
    status = rows.get(name, "missing")
    print(name, status)
    if status != "pass":
        case = json.loads((root / "cases" / (name + ".json")).read_text())
        print("Checks:", len(case["checks"]))
        for check in case["checks"]:
            if check["ok"] != True and not set("/@") & set(check["name"]):
                print("Failed:", check["name"][:140])
        if not set("/@") & set(case["reason"]):
            print(case["reason"][:200])
if summary["aborted"] or summary["dry_run"] or not summary["settings_match_snapshot"] or rows != dict.fromkeys(expected, "pass"):
    sys.exit(1)
PY
exit "$failures"
