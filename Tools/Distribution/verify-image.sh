#!/bin/bash
set -euo pipefail

image=$1
original=$2
copy=$3
kind=${4:-plain}
mount=$(mktemp -d)
hdiutil verify -quiet "$image"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$image"
trap 'hdiutil detach -quiet "$mount"' EXIT
[[ "$(readlink "$mount/Applications")" == /Applications ]]
[[ -d "$mount/Hotbar.app" && ! -L "$mount/Hotbar.app" ]]
[[ "$(ls -1 "$mount")" == $'Applications\nHotbar.app' ]]
python3 -I Tools/Distribution/finder-layout.py "$mount" | cmp - "$mount/.DS_Store"
cmp "$original/Contents/Resources/AppIcon.icns" "$mount/.VolumeIcon.icns"
[[ -s "$mount/.background.tiff" ]]
diff -qr "$original" "$mount/Hotbar.app"
ditto "$mount/Hotbar.app" "$copy"
hdiutil detach -quiet "$mount"
trap - EXIT
bash Tools/Distribution/verify-app.sh "$copy" "$kind"
