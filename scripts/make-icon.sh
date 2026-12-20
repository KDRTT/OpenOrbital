#!/bin/bash
# Builds Resources/AppIcon.icns from the 1024 px master (Resources/icon/AppIcon-1024.png, designed in Sketch:
# docs/mockups/SpaceMouse Screens.sketch, page "App icon").
set -euo pipefail
cd "$(dirname "$0")/.."

MASTER=Resources/icon/AppIcon-1024.png
SET=build/AppIcon.iconset
rm -rf "$SET"; mkdir -p "$SET"
for size in 16 32 128 256 512; do
  sips -z $size $size "$MASTER" --out "$SET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$MASTER" --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns ($(du -h Resources/AppIcon.icns | cut -f1))"
