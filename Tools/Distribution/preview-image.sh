#!/bin/bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
umask 077
work=$(mktemp -d)
out="$RUNNER_TEMP/installer-preview"
mkdir "$out"
tools=Tools/Distribution
app="$work/build/Build/Products/Release/Hotbar.app"
copy="$work/installed/Hotbar.app"
image="$work/Hotbar.dmg"
mount=/Volumes/Hotbar
[[ ! -e "$mount" ]]
style=$(defaults read -g AppleInterfaceStyle 2>/dev/null || true)
restore() {
    if [[ -n "$style" ]]; then
        defaults write -g AppleInterfaceStyle -string "$style"
    else
        defaults delete -g AppleInterfaceStyle 2>/dev/null || true
    fi
    killall Finder 2>/dev/null || true
    if [[ -d "$mount" ]]; then hdiutil detach -quiet "$mount"; fi
}
trap restore EXIT

check() {
    local title=$1
    shift
    if "$@" >"$work/log" 2>&1; then
        echo "$title passed"
    else
        echo "$title failed at step $(grep -c '^+ ' "$work/log")"
        grep -oE '(error: |setup: |refused: ).+' "$work/log" | grep -Ev '[/@]' | head -8 || true
        exit 1
    fi
}
check 'Release' xcodebuild -quiet -project Hotbar.xcodeproj -scheme Hotbar -configuration Release \
    -derivedDataPath "$work/build" CURRENT_PROJECT_VERSION=2 build
check 'Bundle' bash -ex "$tools/verify-app.sh" "$app"
check 'Disk image' bash -ex "$tools/make-image.sh" "$app" "$image"
check 'Mount, copy, eject and verify' bash -ex "$tools/verify-image.sh" "$image" "$app" "$copy"
check 'Finder icon' swift "$tools/check-icon.swift" "$copy"
check 'Copied app opens first-run and quits' swift "$tools/smoke.swift" "$copy"
check 'Driver' swift build -c release --package-path Tools/HotbarDrive
for mode in light dark; do
    if [[ "$mode" == dark ]]; then
        defaults write -g AppleInterfaceStyle -string Dark
    else
        defaults delete -g AppleInterfaceStyle 2>/dev/null || true
    fi
    killall Finder 2>/dev/null || true
    sleep 4
    check 'Mount for Finder' hdiutil attach -quiet -readonly -nobrowse "$image"
    [[ -d "$mount/Hotbar.app" && -L "$mount/Applications" ]]
    check 'Open volume' open "$mount"
    sleep 3
    check "Finder window only ($mode)" .agents/skills/verify-hotbar/scripts/hd installer-window "$work/$mode.png"
    check "Encrypt $mode" openssl cms -encrypt -binary -aes-256-gcm -outform DER -in "$work/$mode.png" \
        -out "$out/$mode.cms" -recip "$tools/PreviewRecipient.pem" \
        -keyopt rsa_padding_mode:oaep -keyopt rsa_oaep_md:sha256
    shasum -a 256 "$work/$mode.png" | cut -d' ' -f1
    check 'Eject' hdiutil detach -quiet "$mount"
done
