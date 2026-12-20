#!/bin/bash
# Claude Code hook for OpenOrbital: tells the SpaceMouse app that Claude needs you, finished, or was answered.
# Usage in settings.json hooks: "$HOME/Library/Application Support/OpenOrbital/attention.sh" notification
# Events: notification | stop | userPromptSubmit | preToolUse. Nothing leaves this Mac.
input=$(cat)                        # Claude Code sends JSON on stdin; we keep only the session id
session=$(printf '%s' "$input" | sed -n 's/.*"session_id" *: *"\([^"]*\)".*/\1/p' | head -n 1)
dir="$HOME/Library/Application Support/OpenOrbital"
mkdir -p "$dir"
log="$dir/attention.log"
printf '{"event":"%s","time":%s,"session":"%s"}\n' "$1" "$(date +%s)" "$session" >> "$log"
# keep the file small
if [ "$(wc -c < "$log")" -gt 20000 ]; then tail -n 20 "$log" > "$log.tmp" && mv "$log.tmp" "$log"; fi
exit 0
