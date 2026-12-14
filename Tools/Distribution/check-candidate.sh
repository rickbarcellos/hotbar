#!/bin/bash
set -euo pipefail

[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "$(uname -m)" == arm64 ]]
umask 077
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
if [[ "${HOTBAR_WINDOW_PROOF:-}" == 1 ]]; then
    cases+=(R1 R2 R3)
    out="$RUNNER_TEMP/language-preview"
    mkdir "$out"
fi
failures=0
check() {
    local title=$1
    shift
    if "$@" >"$log" 2>&1; then
        echo "$title passed"
    else
        echo "$title failed"
        grep -oE '[[:alnum:]]+\.swift:[0-9]+:[0-9]+: error: [[:alnum:] ._,()'"'"'-]+' "$log" | cut -c 1-140 | head -10 || true
        return 1
    fi
}
check 'Release build' xcodebuild -quiet -project "$project" -scheme Hotbar -configuration Release \
    -derivedDataPath "$work/build" build
check 'Bundle and architecture' bash -ex Tools/Distribution/verify-app.sh "$release" || {
    echo "Bundle check stopped at step $(grep -c '^+ ' "$log")"
    failures=1
}
if check 'Disk image creation' bash Tools/Distribution/make-image.sh "$release" "$image"; then
    bytes=$(stat -f %z "$image")
    bundle=$(find "$release" -type f -exec stat -f %z {} + | python3 -I -c 'import sys; print(sum(map(int, sys.stdin)))')
    echo "Bundle bytes $bundle; image bytes $bytes; remaining to exclusive limit $((4500000 - bytes))"
    if (( bytes >= 4500000 )); then failures=1; fi
    if ! check 'Mount, copy, eject and verify' bash -ex Tools/Distribution/verify-image.sh "$image" "$release" "$copy"; then
        echo "Image check stopped at step $(grep -c '^+ ' "$log")"
        failures=1
    fi
    check 'Finder icon colors' swift Tools/Distribution/check-icon.swift "$copy" || failures=1
    check 'Copied Release first-run window and quit' swift Tools/Distribution/smoke.swift "$copy" || failures=1
    if [[ "${HOTBAR_WINDOW_PROOF:-}" == 1 ]]; then
        check 'Copied Release Portuguese welcome and quit' swift Tools/Distribution/smoke.swift "$copy" pt-BR || failures=1
    fi
else
    failures=1
fi

debug="$work/build/Build/Products/Debug/Hotbar.app"
check 'Debug build' xcodebuild -quiet -project "$project" -scheme Hotbar -configuration Debug \
    -derivedDataPath "$work/build" build
check 'Driver build' swift build -c release --package-path Tools/HotbarDrive
if [[ "${HOTBAR_WINDOW_PROOF:-}" == 1 ]]; then
    [[ ! -e /Volumes/Hotbar ]]
    check 'Finder mount' hdiutil attach -quiet -readonly -nobrowse "$image"
    trap 'hdiutil detach -quiet /Volumes/Hotbar' EXIT
    [[ -d /Volumes/Hotbar/Hotbar.app && -L /Volumes/Hotbar/Applications ]]
    check 'Open volume' open /Volumes/Hotbar
    sleep 3
    check 'Isolate Finder window' "$hd" installer-window "$work/finder.png"
    check 'Eject volume' hdiutil detach -quiet /Volumes/Hotbar
    trap - EXIT
fi
trap '"$hd" cleanup >/dev/null 2>&1' EXIT
check 'Launch' "$hd" launch --app "$debug" --out "$evidence"
check 'Driver preflight' "$hd" doctor --app "$debug"
check 'Driver run' "$hd" run "${cases[@]}" --immediate
check 'Cleanup' "$hd" cleanup
trap - EXIT
if [[ "${HOTBAR_WINDOW_PROOF:-}" == 1 ]]; then
    for name in finder shortcut placement feedback pages; do
        src="$evidence/$name.png"
        if [[ "$name" == finder ]]; then src="$work/finder.png"; fi
        if [[ ! -f "$src" || -L "$src" ]]; then
            echo "Missing $name"
            failures=1
            continue
        fi
        check "Encrypt $name" openssl cms -encrypt -binary -aes-256-gcm -outform DER -in "$src" \
            -out "$work/$name.cms" -recip Tools/Distribution/PreviewRecipient.pem \
            -keyopt rsa_padding_mode:oaep -keyopt rsa_oaep_md:sha256
        mv "$work/$name.cms" "$out/"
        echo "$name sha256 $(shasum -a 256 "$src" | cut -d' ' -f1)"
    done
fi
python3 -I - "$evidence" "${cases[@]}" <<'PY'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
expected = sys.argv[2:]
summary = json.loads((root / "summary.json").read_text())
rows = {case["id"]: case["status"] for case in summary["cases"]}
for name in expected:
    status = rows.get(name, "missing")
    print(name, status)
    case = json.loads((root / "cases" / (name + ".json")).read_text())
    checks = case["checks"]
    if name.startswith("R") or status != "pass":
        print("Checks:", len(checks))
        for i, check in enumerate(checks):
            if not check["ok"] or (status != "pass" and i == len(checks) - 1):
                label = check["name"]
                if not re.fullmatch(r"locale [a-zA-Z0-9 ]+", label):
                    label = label.partition(":")[0] if label.startswith(("AX:", "app log:", "outside:")) else "driver"
                print("Check", i, label, check["ok"])
        if re.fullmatch(r"(setup: )?locale [a-zA-Z0-9 ]+", case["reason"]):
            print(case["reason"])
if (summary["aborted"] or summary["dry_run"] or not summary["hosted_ci"] or summary["screenshots"] != "off"
        or not summary["settings_match_snapshot"] or rows != dict.fromkeys(expected, "pass")):
    sys.exit(1)
PY
exit "$failures"
