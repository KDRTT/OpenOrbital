#!/bin/bash
# Builds a universal app signed with the Developer ID certificate and packs it into dist/OpenOrbital-<version>.dmg
# (app, the System Settings pane, a note, and a shortcut to /Applications), notarises and staples it when a notary profile exists (docs/RELEASE.md).
# REQUIRE_NOTARIZE=1 (use it for every release): the script fails instead of making a DMG that is not notarised.
set -euo pipefail
cd "$(dirname "$0")/.."
# A release is never a stub: forget any variable that would make one. scripts/build.sh checks the binary as well.
unset OPENORBITAL_NO_NAVLIB ALLOW_STUB

APP_NAME=OpenOrbital
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
[ -n "$IDENTITY" ] || IDENTITY="-"
SIGN_IDENTITY="$IDENTITY" ./scripts/build.sh

APP="build/$APP_NAME.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
STAGE="build/dmg-stage"
OUT="dist/$APP_NAME-$VERSION.dmg"

rm -rf "$STAGE"; mkdir -p "$STAGE" dist
ditto "$APP" "$STAGE/$APP_NAME.app"
# The project's licence and the notices of what it includes, beside the app.
cp LICENSE NOTICE "$STAGE/"
# The System Settings pane (built and signed by build.sh with the app's identity, hardened runtime and, for a Developer ID,
# a secure timestamp) goes in the image beside the app, so notarisation covers it. A note says how to install it.
ditto "build/$APP_NAME.prefPane" "$STAGE/$APP_NAME.prefPane"
cat > "$STAGE/Install the System Settings pane.txt" <<'NOTE'
Install the System Settings pane

Double-click OpenOrbital.prefPane to add Open Orbital to System Settings. macOS asks
whether to install it for this user only, or for everyone on this Mac.

The app works without the pane: it is only a second place for the same settings.
NOTE
ln -s /Applications "$STAGE/Applications"
rm -f "$OUT"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$OUT" >/dev/null
# A Developer ID signature carries a secure timestamp (notarisation wants it); an Apple Development one cannot.
case "$IDENTITY" in
  "-") ;;
  "Developer ID"*) codesign --force --timestamp --sign "$IDENTITY" "$OUT" ;;
  *) codesign --force --timestamp=none --sign "$IDENTITY" "$OUT" ;;
esac
rm -rf "$STAGE"

# Notarisation: needs a keychain profile made once with `xcrun notarytool store-credentials` (see docs/RELEASE.md).
PROFILE="${NOTARY_PROFILE:-openorbital-notary}"
if [ "$IDENTITY" != "-" ] && [ "${SKIP_NOTARIZE:-0}" != "1" ] \
   && xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  echo "Notarising (this takes a few minutes)..."
  xcrun notarytool submit "$OUT" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$OUT"
  xcrun stapler validate "$OUT"
  spctl -a -t open --context context:primary-signature -v "$OUT"
else
  echo "Not notarised (no keychain profile '$PROFILE', or SKIP_NOTARIZE=1)."
  if [ "${REQUIRE_NOTARIZE:-0}" = "1" ]; then
    echo "error: REQUIRE_NOTARIZE=1, so this is not a release. Removing $OUT." >&2
    rm -f "$OUT"
    exit 1
  fi
fi
# The checksum goes on the release page: print it and keep it next to the DMG.
(cd dist && shasum -a 256 "$(basename "$OUT")" | tee "$(basename "$OUT").sha256")
echo "Made $OUT ($(du -h "$OUT" | cut -f1))"
