#!/bin/bash
# Sets up the real usage numbers: copies the status line script and adds "statusLine" to ~/.claude/settings.json.
# Makes a backup first. If you already have a status line it changes nothing and tells you how to combine them.
set -euo pipefail
cd "$(dirname "$0")/.."

DEST_DIR="$HOME/Library/Application Support/OpenOrbital"
SETTINGS="$HOME/.claude/settings.json"
mkdir -p "$DEST_DIR"
cp scripts/claude-statusline.sh "$DEST_DIR/statusline.sh"
chmod 755 "$DEST_DIR/statusline.sh"

[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
if python3 -c "import json,sys; sys.exit(0 if 'statusLine' in json.load(open('$SETTINGS')) else 1)"; then
  echo "You already have a statusLine in $SETTINGS; left it alone."
  echo "To feed the SpaceMouse app, call \"$DEST_DIR/statusline.sh\" from your own status line script (it reads the same JSON on stdin)."
  exit 0
fi

BACKUP="$SETTINGS.bak-$(date +%Y-%m-%d)"
cp "$SETTINGS" "$BACKUP"
python3 - "$SETTINGS" <<'PY'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
data["statusLine"] = {"type": "command", "command": '"$HOME/Library/Application Support/OpenOrbital/statusline.sh"'}
json.dump(data, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
echo "Done. Backup: $BACKUP"
echo "The numbers appear after the next Claude Code (terminal) session shows its status line. To undo, remove \"statusLine\" from $SETTINGS."
