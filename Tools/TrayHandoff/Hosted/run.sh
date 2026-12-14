#!/bin/bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ "${GITHUB_REF:-}" == refs/heads/tray-finder-check && "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
umask 077
work=$(mktemp -d)
repo="$PWD"
log="$work/check"
check() {
    local stage=$1
    shift
    if "$@" >"$log" 2>&1; then
        echo "$stage passed"
    else
        echo "$stage failed"
        grep -oE '[[:alnum:]]+\.swift:[0-9]+:[0-9]+: error: [[:alnum:] ._,()'"'"'-]+' "$log" | cut -c 1-140 | head -10 || true
        grep -oE '(Tray[A-Za-z]+Tests\.swift:[0-9]+:[0-9]+|Test [a-zA-Z0-9_]+\(\) (recorded an issue|failed))' "$log" | sort -u | head -35 || true
        return 1
    fi
}
candidate=9b0bf59c61f7dafe2f5ab545aecc5cc9def35e07
git fetch -q --no-tags --depth=1 "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY.git" "$candidate"
mkdir "$work/product"
git archive "$candidate" | tar -x -C "$work/product"
prepared="$work/observed"
check 'Prepare' python3 -I Tools/TrayHandoff/Hosted/observe.py "$work/product" "$prepared"
check 'Contracts' swift test --package-path Tools/TrayHandoff --scratch-path "$work/tests"
check 'Proof' xcodebuild -quiet -project "$prepared/Hotbar.xcodeproj" -scheme Hotbar \
    -configuration Debug -derivedDataPath "$work/build" -disableAutomaticPackageResolution \
    PRODUCT_BUNDLE_IDENTIFIER=app.hotbar.TrayProof build
check 'Driver' swift build -c release --package-path "$prepared/HotbarDrive"
driver="$prepared/HotbarDrive/.build/release/hotbar-drive"
trial() {
    local code=0
    "$driver" tray-finder --immediate --app "$1/Build/Products/Debug/Hotbar.app" >"$log" 2>&1 || code=$?
    grep -E '^((PASS|OBSERVED) [a-zA-Z ,;]+|rejection point [0-9]+|\{"signals":\["[a-zA-Z",]*\]\}|hotbar-drive: (setup|refused): [a-zA-Z ,;]+)$' "$log" || true
    echo "Finder driver exit $code"
    return "$code"
}
status=0
trial "$work/build" || status=$?
if [[ "$status" != 0 ]] && grep -q '"invalidated"' "$log"; then
    echo "Product validation refused the input. Running a separate fixture control."
    check 'Control setup' python3 -I Tools/TrayHandoff/prepare.py "$work"
    control=$(<"$log")
    check 'Control build' xcodebuild -quiet -project "$control/Hotbar.xcodeproj" -scheme Hotbar \
        -configuration Debug -derivedDataPath "$work/control" -disableAutomaticPackageResolution \
        PRODUCT_BUNDLE_IDENTIFIER=app.hotbar.TrayProof build
    HOTBAR_CONTROL=fixture trial "$work/control" || echo 'Fixture control failed'
fi
cd "$work/product"
check 'Product build' xcodebuild -quiet -project Hotbar.xcodeproj -scheme Hotbar \
    -configuration Debug -derivedDataPath "$work/product-build" -disableAutomaticPackageResolution build
check 'Product tests' swift test --package-path HotbarCore --filter 'Tray|Companion|ShelfState' || status=1
check 'Trace alias' swift test --package-path "$prepared/HotbarCore" --filter 'finderTemporaryAliasUsesTheSameLocalFile|inheritedGroupMustBePreservedOrRefused' || status=1
grep -E '^(different inherited group|reject [0-9]+)$' "$log" || true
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
cd "$repo"
if [[ "$status" = 0 ]]; then
    check 'Warm opening' bash Tools/TrayHandoff/Hosted/open.sh "$work" "$driver"
    grep -E '^(VM cores [0-9]+ load [0-9.]+|(base|product) [1-5] (show|commit)_us p50 [0-9.]+ p95 [0-9.]+)$' "$log"
fi
exit "$status"
