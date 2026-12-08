#!/bin/bash
# Builds Release, opens and closes the shelf 101 times on timer ticks (the first is a warm-up)
# on the display under the pointer, then checks the CSV against the open target.
# The shelf flashes above the Dock for about 20 seconds. Keep the pointer on one display.
# Usage: Tools/Bench/bench.sh [out.csv]
set -euo pipefail
cd "$(dirname "$0")/../.."
derived=build/bench/DerivedData
out="${1:-build/bench/open_$(date +%Y%m%d_%H%M%S).csv}"
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
xcodebuild -project Hotbar.xcodeproj -scheme Hotbar -configuration Release -derivedDataPath "$derived" -quiet build
open -g -n -W --env HOTBAR_BENCH="$out" "$derived/Build/Products/Release/Hotbar.app"
python3 Tools/Bench/analyze.py "$out"
