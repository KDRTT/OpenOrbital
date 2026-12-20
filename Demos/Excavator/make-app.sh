#!/bin/bash
# Builds build/Moon Excavator.app (release, ad-hoc signed), so the app has its bundle id and Open Orbital can send it keys.
# The icon is drawn by the app itself (Sources/Excavator/AppIcon.swift): `-make-icon` writes the icon set, iconutil makes the .icns.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin="$(swift build -c release --show-bin-path)"
app="build/Moon Excavator.app"
rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Excavator" "$app/Contents/MacOS/Excavator"
cp Info.plist "$app/Contents/Info.plist"
"$bin/Excavator" -make-icon build >/dev/null
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app" >/dev/null
echo "built $app"
