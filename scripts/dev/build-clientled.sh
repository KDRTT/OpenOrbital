#!/bin/bash
# DEV ONLY: builds build/ClientLED.app, a tiny app that sets the LED through the driver's client API.
set -euo pipefail
cd "$(dirname "$0")/../.."
APP=build/ClientLED.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cc -O1 -F/Library/Frameworks -I/Library/Frameworks/3DconnexionClient.framework/Headers -framework Foundation -framework 3DconnexionClient \
   -o "$APP/Contents/MacOS/ClientLED" scripts/dev/clientled.m
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.kdrtt.clientled</string><key>CFBundleName</key><string>ClientLED</string>
<key>CFBundleExecutable</key><string>ClientLED</string><key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/></dict></plist>
PLIST
ID="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)"
codesign --force --options runtime --timestamp=none --entitlements Resources/OpenOrbital.entitlements --sign "${ID:--}" "$APP"
echo "Built $APP"
