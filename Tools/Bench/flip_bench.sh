#!/bin/bash
# Builds Release, writes a 6-page fixture, then opens Hotbar with the flip bench on the display under the pointer:
# the shelf opens and flips 100 times (50 trackpad-style, 50 wheel notches) for about a minute, and the CSV is checked.
# Keep the pointer on one display and leave the shelf alone until Hotbar quits. Outside clicks don't close it; any other
# close or a stalled run makes Hotbar quit with an error row, and Hotbar is stopped if it is still running after 200 s.
# Usage: Tools/Bench/flip_bench.sh [out.csv]
set -euo pipefail
cd "$(dirname "$0")/../.."
derived=build/bench/DerivedData
out="${1:-build/bench/flips_$(date +%Y%m%d_%H%M%S).csv}"
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
library="$(dirname "$out")/flip_library.json"
xcodebuild -project Hotbar.xcodeproj -scheme Hotbar -configuration Release -derivedDataPath "$derived" -quiet build
.agents/skills/verify-hotbar/scripts/hd fixture "$library" --pages 6
app="$PWD/$derived/Build/Products/Release/Hotbar.app"
rm -f "$out"
open -g -n --env HOTBAR_FLIP_BENCH="$out" --env HOTBAR_LIBRARY="$library" "$app"
for _ in $(seq 1 200); do pgrep -f "$app/Contents/MacOS/Hotbar" > /dev/null || break; sleep 1; done
pkill -f "$app/Contents/MacOS/Hotbar" || true
python3 Tools/Bench/analyze_flips.py "$out"
