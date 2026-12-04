#!/bin/zsh
# Renders the app's 3D renderer offscreen into PNG sheets in App/Snapshot/out (gitignored), and
# prints GPU frame times measured at iPhone resolution.
# Usage: App/Snapshot/render.sh [name]
set -euo pipefail
here="${0:A:h}"
build="$here/.build"
mkdir -p "$build" "$here/out"
xcrun -sdk macosx metal -c "$here/../Phren/Renderer.metal" -o "$build/renderer.air"
xcrun -sdk macosx metal -c "$here/../Phren/Egg.metal" -o "$build/egg.air"
xcrun -sdk macosx metal -c "$here/../Phren/Room.metal" -o "$build/room.air"
xcrun -sdk macosx metallib "$build/renderer.air" "$build/egg.air" "$build/room.air" -o "$build/phren.metallib"
swift build --package-path "$here" -c release
"$build/release/Snapshot" "$here/out" "$build/phren.metallib" "${1:-phren}"
