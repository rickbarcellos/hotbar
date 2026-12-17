#!/bin/bash
set -euo pipefail

app=$1
image=$2
tools=Tools/Distribution
stage=$(mktemp -d)
volume="$stage/Hotbar"
trap 'rm -rf "$stage"' EXIT
hdiutil create -quiet -volname Hotbar -fs HFS+ -size 96m "$stage/base.dmg"
mkdir "$volume"
hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$stage/base.dmg"
trap 'hdiutil detach -quiet "$volume" && rm -rf "$stage"' EXIT
ditto "$app" "$volume/Hotbar.app"
ln -s /Applications "$volume/Applications"
cp "$app/Contents/Resources/AppIcon.icns" "$volume/.VolumeIcon.icns"
xcrun SetFile -a C "$volume"
tiffutil -cathidpicheck "$tools/Wash.png" "$tools/Wash@2x.png" -out "$volume/.background.tiff"
python3 -I "$tools/finder-layout.py" "$volume" > "$volume/.DS_Store"
hdiutil detach -quiet "$volume"
trap 'rm -rf "$stage"' EXIT
hdiutil convert -quiet "$stage/base.dmg" -format UDZO -o "$image"
