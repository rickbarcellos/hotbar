#!/bin/bash
# Prints how setup would sort this Mac's apps, as counts only: never an app's name, ID or path. It builds the app's own
# reader and sorter in a temporary folder, sends nothing, writes nothing else and doesn't open Hotbar.
# Usage: Tools/OrganizeCheck/check.sh   (needs Xcode)
# With HOTBAR_CHECK_BINARY set, it only builds, and leaves the binary there.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/Sources/organize-check"
cp "$ROOT/Tools/OrganizeCheck/main.swift" "$ROOT"/Hotbar/{AppUsageReader,LibraryFile}.swift "$T/Sources/organize-check/"
cat > "$T/Package.swift" <<SWIFT
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "organize-check",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "$ROOT/HotbarCore")],
    targets: [.executableTarget(
        name: "organize-check", dependencies: ["HotbarCore"],
        swiftSettings: [.defaultIsolation(MainActor.self), .enableUpcomingFeature("NonisolatedNonsendingByDefault")])]
)
SWIFT
swift build -c release --package-path "$T" > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
if [ -n "${HOTBAR_CHECK_BINARY:-}" ]; then
  cp "$T/.build/release/organize-check" "$HOTBAR_CHECK_BINARY"
else
  "$T/.build/release/organize-check"
fi
