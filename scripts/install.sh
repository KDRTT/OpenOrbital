#!/bin/bash
# Builds the app and copies it to /Applications. A running copy is asked to quit first.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME=OpenOrbital
SRC="build/$APP_NAME.app"
DEST="/Applications/$APP_NAME.app"

./scripts/build.sh

if pgrep -x "$APP_NAME" >/dev/null; then
  # SIGTERM is the app's normal quit: it hands the device back first (it starts 3DconnexionHelper again and waits for it,
  # also after a mode switch in progress), which can take some seconds; the app gives up on it after 20. Wait for that;
  # never kill it harder.
  echo "Quitting the running copy (it hands the device back first)..."
  pkill -TERM -x "$APP_NAME" || true
  for _ in $(seq 1 150); do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.2; done
  if pgrep -x "$APP_NAME" >/dev/null; then
    echo "The running copy did not quit within 30 seconds; quit it from its menu and run this again." >&2
    exit 1
  fi
fi

rm -rf "$DEST"
ditto "$SRC" "$DEST"
codesign --verify --deep --strict "$DEST"
echo "Installed $DEST"

# The System Settings pane goes to the user's own PreferencePanes folder (no admin password).
PANE_SRC="build/$APP_NAME.prefPane"
PANE_DEST="$HOME/Library/PreferencePanes/$APP_NAME.prefPane"
mkdir -p "$HOME/Library/PreferencePanes"
rm -rf "$PANE_DEST"
ditto "$PANE_SRC" "$PANE_DEST"
codesign --verify --strict "$PANE_DEST"
echo "Installed $PANE_DEST (System Settings shows it after it is reopened)"
codesign -dv "$DEST" 2>&1 | grep -E "Identifier|TeamIdentifier" | head -2
lipo -archs "$DEST/Contents/MacOS/$APP_NAME" | xargs echo "architectures:"
