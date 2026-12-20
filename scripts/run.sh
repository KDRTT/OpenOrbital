#!/bin/bash
# Builds, stops any running copy, and runs the helper in the foreground so its
# log lines ([OpenOrbital] …) show in this terminal. Ctrl-C to stop.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh
pkill -x OpenOrbital || true
exec build/OpenOrbital.app/Contents/MacOS/OpenOrbital
