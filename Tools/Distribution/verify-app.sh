#!/bin/bash
set -euo pipefail

app=$1
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/Hotbar"
resources="$app/Contents/Resources"
value() { plutil -extract "$1" raw -o - "$plist"; }

[[ "$(value CFBundleIdentifier)" == app.hotbar.Hotbar ]]
[[ "$(value CFBundleExecutable)" == Hotbar ]]
[[ "$(value CFBundlePackageType)" == APPL ]]
[[ "$(value CFBundleShortVersionString)" == 0.1.0 ]]
[[ "$(value CFBundleVersion)" == 3 ]]
[[ "$(value CFBundleDevelopmentRegion)" == en ]]
python3 -I - "$resources" <<'PY'
import pathlib, plistlib, subprocess, sys

def table(code):
    path = pathlib.Path(sys.argv[1], code + ".lproj", "Localizable.strings")
    data = subprocess.check_output(["plutil", "-convert", "binary1", "-o", "-", path])
    return plistlib.loads(data)

en, pt = table("en"), table("pt-BR")
if len(en) != 240 or en.keys() != pt.keys() or not all(v.strip() for v in [*en.values(), *pt.values()]):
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
[[ ! -e "$app/Contents/Frameworks" && ! -e "$app/Contents/PlugIns" ]]
[[ -z "$(find "$app" \( -name '*.dSYM' -o -name '*.swift' -o -name '*.json' -o -name '*.p12' -o -name '*.p8' -o -type l \) -print)" ]]
[[ "$(find "$app/Contents/MacOS" -type f | wc -l)" -eq 1 ]]
if value SUFeedURL >/dev/null 2>&1; then exit 1; fi
codesign --verify --deep --strict "$app"
