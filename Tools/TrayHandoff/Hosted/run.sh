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
        grep -oE '(Tray[A-Za-z]+Tests\.swift:[0-9]+:[0-9]+|Test [a-zA-Z0-9_]+\(\) (recorded an issue|failed))' "$log" | sort -u | head -35 || true
        return 1
    fi
}
candidate=3f55b814e10a9ad390b6fb312805c06cd14fbe0c
tree=ae87d747911c1c38a2b6f60d4e530854e5e1b1df
if [[ "${1:-}" == static || "${1:-}" == static-edges ]]; then
    candidate=306f2aa0ae21e612f7e218a14958ac79da7ff52e
    tree=1962f4674167b3ef7378bc41b6ead40805a1bf5c
fi
git fetch -q --no-tags --depth=1 "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY.git" "$candidate"
[[ "$(git rev-parse "$candidate^{tree}")" == "$tree" ]]
mkdir "$work/product"
git archive "$candidate" | tar -x -C "$work/product"
status=0
if [[ "${1:-}" != motion && "${1:-}" != static-edges ]]; then
    check 'Product build' xcodebuild -quiet -project "$work/product/Hotbar.xcodeproj" -scheme Hotbar \
        -configuration Debug -derivedDataPath "$work/product-build" -disableAutomaticPackageResolution build || status=1
    check 'Product tests' swift test --package-path "$work/product/HotbarCore" || status=1
    grep -oE 'Test run with [0-9]+ tests in [0-9]+ suites passed' "$log" || true
fi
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
    local target="$work/build/Build/Products/Debug/Hotbar.app"
    if [[ "${1:-}" == --hidden ]]; then
        local side=product
        if [[ "$2" == base ]]; then side=base; fi
        target="$work/$side-release/Build/Products/Release/Hotbar.app"
        [[ -d "$target" ]] || return 1
    fi
    "$driver" tray-finder --immediate --app "$target" "$@" >"$log" 2>&1 || code=$?
    grep -E '^((PASS|OBSERVED) [a-zA-Z ,;_]+|rejection point [0-9]+|\{"signals":\["[a-zA-Z",]*\]\}|hotbar-drive: (setup|refused): [a-zA-Z ,;]+)$' "$log" || true
    grep -E '^MOTION ((press|lift) -?[0-9]+ (fixed|reduced|absent|installed|moving) -?[0-9]+|remaining [0-9]+|(card|row) (name|status|failure) (fits|clipped) (aligned|shifted)|reduceMotion|motionEnabled|reduceTransparency|transparencyEnabled|belowThreshold|systemPreference|positiveControl|shelfKey|staticGrip)$' "$log" | uniq || true
    grep -E '^IDLE (base|product|held) seconds [0-9.]+ cpu [0-9.]+ interrupts [0-9.]+ package [0-9.]+ mb [0-9.]+$' "$log" || true
    echo "Finder driver exit $code"
    return "$code"
}
if [[ "${1:-}" != motion && "${1:-}" != static-edges ]]; then
    echo 'Same-session repeat'
    trial || status=1
    echo 'Independent different-content conflict'
    trial --conflict yes || status=1
fi
echo 'Quick re-grab at the left edge, 45 ms target'
trial --early yes || status=1
echo 'Quick re-grab at the right edge, 105 ms target'
trial --late yes || status=1
if [[ "${1:-}" == motion ]]; then
    echo 'Separate motion-enabled grip control, 45 ms target'
    trial --early yes --motion-control yes || status=1
    echo 'Separate motion-enabled grip control, 105 ms target'
    trial --late yes --motion-control yes || status=1
    exit "$status"
fi
app="$work/product-build/Build/Products/Debug/Hotbar.app"
cases=(K7 A1 A2 A3 A4 A5 A8 A9 H2 H3 K3 K6)
if [[ "${1:-}" == static || "${1:-}" == static-edges ]]; then
    cases+=(R4)
    release="$work/product-build/Build/Products/Release/Hotbar.app"
    if check 'Release build' xcodebuild -quiet -project "$work/product/Hotbar.xcodeproj" -scheme Hotbar \
        -configuration Release -derivedDataPath "$work/product-build" -disableAutomaticPackageResolution build; then
        check 'Release version and languages' python3 -I Tools/TrayHandoff/Hosted/bundle.py "$release" || status=1
        for marker in NSFilePromiseProvider FileTrayPanel; do
            if LC_ALL=C grep -aFq "$marker" "$release/Contents/MacOS/Hotbar"; then
                echo "$marker passed"
            else
                echo "$marker failed"
                status=1
            fi
        done
        if [[ "${1:-}" == static ]]; then
            check 'Release welcome and quit' swift "$work/product/Tools/Distribution/smoke.swift" "$release" || status=1
            check 'Release Portuguese welcome and quit' swift "$work/product/Tools/Distribution/smoke.swift" "$release" pt-BR || status=1
        fi
    else
        status=1
    fi
fi
if [[ "${1:-}" == static-edges ]]; then exit "$status"; fi
if [[ -d "$app" ]]; then
    trap '"$driver" cleanup >/dev/null 2>&1' EXIT
    check 'Isolated launch' "$driver" launch --app "$app" --out "$work/evidence"
    check 'Preflight' "$driver" doctor --app "$app"
    check 'Shelf and Companion cases' "$driver" run "${cases[@]}" --immediate || status=1
    check 'Cleanup' "$driver" cleanup
    trap - EXIT
    python3 -I - "$work/evidence/summary.json" "${1:-}" <<'PY' || status=1
import json, sys
summary = json.load(open(sys.argv[1]))
rows = {case["id"]: case["status"] for case in summary["cases"]}
expected = "K7 A1 A2 A3 A4 A5 A8 A9 H2 H3 K3 K6".split()
if sys.argv[2] == "static":
    expected.append("R4")
for code in expected:
    print(code, "passed" if rows.get(code) == "pass" else "not passed")
if (summary["aborted"] or summary["dry_run"] or not summary["hosted_ci"] or summary["screenshots"] != "off"
        or not summary["settings_match_snapshot"] or rows != dict.fromkeys(expected, "pass")):
    sys.exit(1)
PY
else
    status=1
fi
if [[ "${1:-}" == static ]]; then exit "$status"; fi
if check 'Warm opening' bash Tools/TrayHandoff/Hosted/open.sh "$work" "$driver"; then
    grep -E '^(VM cores [0-9]+ load [0-9.]+|(base|product) [1-5] ((show|commit)_us p50 [0-9.]+ p95 [0-9.]+|visible [0-9]+ hz [0-9.]+ first [0-9.]+ worst -?[0-9]+ [0-9]+))$' "$log"
else
    status=1
fi
for phase in base product held; do
    echo "Hidden Release $phase"
    trial --hidden "$phase" || status=1
done
exit "$status"
