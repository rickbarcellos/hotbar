#!/bin/bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ "${GITHUB_REF:-}" == refs/heads/tray-finder-check && "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
umask 077
work=$(mktemp -d)
log="$work/check"
check() {
    local stage=$1
    shift
    if "$@" >"$log" 2>&1; then
        echo "$stage passed"
    else
        echo "$stage failed"
        grep -oE '[[:alnum:]]+\.swift:[0-9]+:[0-9]+: error: [[:alnum:] ._,()'"'"'-]+' "$log" | cut -c 1-140 | head -10 || true
        return 1
    fi
}
check 'Prepare' python3 -I Tools/TrayHandoff/prepare.py "$work" --hosted
prepared=$(<"$log")
check 'Contracts' swift test --package-path Tools/TrayHandoff --scratch-path "$work/tests"
check 'Proof' xcodebuild -quiet -project "$prepared/Hotbar.xcodeproj" -scheme Hotbar \
    -configuration Debug -derivedDataPath "$work/build" -disableAutomaticPackageResolution \
    PRODUCT_BUNDLE_IDENTIFIER=app.hotbar.TrayProof build
check 'Driver' swift build -c release --package-path "$prepared/HotbarDrive"
status=0
"$prepared/HotbarDrive/.build/release/hotbar-drive" tray-finder --immediate \
    --app "$work/build/Build/Products/Debug/Hotbar.app" >"$log" 2>&1 || status=$?
grep -E '^(PASS [a-zA-Z ,]+|\{"signals":\["[a-zA-Z",]*\]\}|hotbar-drive: (setup|refused): [a-zA-Z ,;]+)$' "$log" || true
candidate=7c4739148955d112ed9555e738eb5491bd5fb7fc
git fetch -q --no-tags --depth=1 "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY.git" "$candidate"
mkdir "$work/product"
git archive "$candidate" | tar -x -C "$work/product"
cd "$work/product"
check 'Product build' xcodebuild -quiet -project Hotbar.xcodeproj -scheme Hotbar \
    -configuration Debug -derivedDataPath "$work/product-build" -disableAutomaticPackageResolution build
check 'Product tests' swift test --package-path HotbarCore --filter 'Tray|Companion|ShelfState' || status=1
driver="$prepared/HotbarDrive/.build/release/hotbar-drive"
app="$work/product-build/Build/Products/Debug/Hotbar.app"
trap '"$driver" cleanup >/dev/null 2>&1' EXIT
check 'Isolated launch' "$driver" launch --app "$app" --out "$work/evidence"
check 'Preflight' "$driver" doctor --app "$app"
check 'Shelf and Companion cases' "$driver" run K7 A1 A3 A4 A5 H2 H3 K3 K6 --immediate || status=1
check 'Cleanup' "$driver" cleanup
trap - EXIT
python3 -I - "$work/evidence/summary.json" <<'PY'
import json, sys
summary = json.load(open(sys.argv[1]))
rows = {case["id"]: case["status"] for case in summary["cases"]}
expected = "K7 A1 A3 A4 A5 H2 H3 K3 K6".split()
for code in expected:
    print(code, "passed" if rows.get(code) == "pass" else "not passed")
if (summary["aborted"] or summary["dry_run"] or not summary["hosted_ci"] or summary["screenshots"] != "off"
        or not summary["settings_match_snapshot"] or rows != dict.fromkeys(expected, "pass")):
    sys.exit(1)
PY
exit "$status"
