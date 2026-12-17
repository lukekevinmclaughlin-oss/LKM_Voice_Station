#!/bin/sh
# Screenshots of every drawing over FixtureApp, into .scratch/draw-shots.
# Offscreen only: FixtureApp renders its own window content (never shown) and
# voice-station-client composites the drawings with ImageRenderer. No screen capture, no model.
set -eu
cd "$(dirname "$0")/.."
OUT="../.scratch/draw-shots"
mkdir -p "$OUT"
swift build --product FixtureApp >/dev/null
swift build --product voice-station-client >/dev/null
.build/debug/FixtureApp --render "$OUT/fixture-light.png"
.build/debug/FixtureApp --render "$OUT/fixture-dark.png" --dark
.build/debug/voice-station-client draw-shots --fixture "$OUT/fixture-light.png" --fixture-dark "$OUT/fixture-dark.png" --out "$OUT"
