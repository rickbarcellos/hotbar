#!/bin/bash
set -euo pipefail

app=$1
image=$2
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Hotbar.app"
ln -s /Applications "$stage/Applications"
cp Tools/Distribution/FinderLayout "$stage/.DS_Store"
hdiutil create -quiet -volname Hotbar -fs HFS+ -format UDZO -srcfolder "$stage" "$image"
