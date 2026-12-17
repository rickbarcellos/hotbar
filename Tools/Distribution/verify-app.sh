#!/bin/bash
set -euo pipefail

app=$1
kind=${2:-plain}
[[ "$kind" == plain || "$kind" == release ]]
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/Hotbar"
resources="$app/Contents/Resources"
value() { plutil -extract "$1" raw -o - "$plist"; }
project=$(python3 -IB -c 'import sys; sys.path.insert(0, "Tools/Updates"); import rehearsal; print(*rehearsal.project_version())')
read -r version build <<< "$project"

[[ "$(value CFBundleIdentifier)" == app.hotbar.Hotbar ]]
[[ "$(value CFBundleExecutable)" == Hotbar ]]
[[ "$(value CFBundlePackageType)" == APPL ]]
[[ "$(value CFBundleShortVersionString)" == "$version" ]]
[[ "$(value CFBundleVersion)" == "$build" ]]
[[ "$(value CFBundleDevelopmentRegion)" == en ]]
python3 -I - "$resources" <<'PY'
import pathlib, plistlib, subprocess, sys

def table(folder, code):
    path = pathlib.Path(folder, code + ".lproj", "Localizable.strings")
    data = subprocess.check_output(["plutil", "-convert", "binary1", "-o", "-", path])
    return plistlib.loads(data)

en, pt = table(sys.argv[1], "en"), table(sys.argv[1], "pt-BR")
if en != table("Hotbar", "en") or pt != table("Hotbar", "pt-BR") or en.keys() != pt.keys():
    sys.exit(1)
if not all(v.strip() for v in [*en.values(), *pt.values()]):
    sys.exit(1)
for key, translation in [("Get started", "Começar"), ("Add page", "Adicionar página"), ("Page for %@", "Página de %@")]:
    if en.get(key) != key or pt.get(key) != translation:
        sys.exit(1)
PY
[[ "$(value LSMinimumSystemVersion)" == 26.0 ]]
[[ "$(lipo -archs "$binary")" == arm64 ]]
xcrun vtool -show-build "$binary" | grep -Eq 'minos 26\.0$'
[[ "$(value CFBundleIconName)" == AppIcon ]]
[[ "$(value CFBundleIconFile)" == AppIcon || "$(value CFBundleIconFile)" == AppIcon.icns ]]
[[ -s "$resources/AppIcon.icns" && -s "$resources/Assets.car" ]]
xcrun assetutil --info "$resources/Assets.car" >/dev/null
[[ ! -e "$app/Contents/PlugIns" ]]
[[ -z "$(find "$app" \( -name '*.dSYM' -o -name '*.swift' -o -name '*.json' -o -name '*.p12' -o -name '*.p8' \) -print)" ]]
[[ "$(find "$app/Contents/MacOS" -type f | wc -l)" -eq 1 ]]
if [[ "$kind" == plain ]]; then
    [[ ! -e "$app/Contents/Frameworks" && -z "$(find "$app" -type l -print)" ]]
    if value SUFeedURL >/dev/null 2>&1; then exit 1; fi
else
    [[ "$(ls "$app/Contents/Frameworks")" == Sparkle.framework ]]
    [[ "$(value SUFeedURL)" == https://updates.gethotbar.app/appcast.xml ]]
    if value HotbarUpdateRehearsal >/dev/null 2>&1; then exit 1; fi
fi
codesign --verify --deep --strict "$app"
