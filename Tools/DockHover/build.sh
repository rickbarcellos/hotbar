set -eu
test "$GITHUB_ACTIONS" = true && test "$RUNNER_ENVIRONMENT" = github-hosted || exit 1
out=$1
mkdir -p "$out/Hotbar"
cp -R Hotbar.xcodeproj HotbarCore "$out/"
for file in Hotbar/*; do
    if [ "$file" != Hotbar/main.swift ]; then cp -R "$file" "$out/Hotbar/"; fi
done
cp Tools/DockHover/main.swift "$out/Hotbar/"
cd "$out"
xcodebuild -quiet -project Hotbar.xcodeproj -scheme Hotbar -configuration Debug \
    -derivedDataPath build PRODUCT_BUNDLE_IDENTIFIER=app.hotbar.test.hover build
