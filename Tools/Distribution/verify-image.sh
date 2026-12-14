#!/bin/bash
set -euo pipefail

image=$1
original=$2
copy=$3
mount=$(mktemp -d)
hdiutil verify -quiet "$image"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$image"
trap 'hdiutil detach -quiet "$mount"' EXIT
[[ "$(readlink "$mount/Applications")" == /Applications ]]
[[ -d "$mount/Hotbar.app" && ! -L "$mount/Hotbar.app" ]]
[[ "$(ls -1 "$mount")" == $'Applications\nHotbar.app' ]]
cmp Tools/Distribution/FinderLayout "$mount/.DS_Store"
diff -qr "$original" "$mount/Hotbar.app"
ditto "$mount/Hotbar.app" "$copy"
hdiutil detach -quiet "$mount"
trap - EXIT
bash Tools/Distribution/verify-app.sh "$copy"
