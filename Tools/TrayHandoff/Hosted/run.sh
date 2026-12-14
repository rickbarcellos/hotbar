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
exit "$status"
