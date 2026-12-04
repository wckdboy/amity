#!/bin/zsh
# Renders the app's body and world offscreen into PNG sheets in App/Snapshot/out (gitignored).
# Usage: App/Snapshot/render.sh [name]
set -euo pipefail
here="${0:A:h}"
build="$here/.build"
mkdir -p "$build" "$here/out"
xcrun -sdk macosx metal -c "$here/../Phren/Creature.metal" -o "$build/creature.air"
xcrun -sdk macosx metallib "$build/creature.air" -o "$build/creature.metallib"
swift build --package-path "$here" -c release
"$build/release/Snapshot" "$here/out" "$build/creature.metallib" "${1:-phren}"
