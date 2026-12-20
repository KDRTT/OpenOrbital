#!/bin/bash
# Claude Code status line command for OpenOrbital.
# Claude Code runs this and sends JSON on stdin (including the plan's rate-limit usage, for subscribers).
# It saves the usage numbers where the SpaceMouse app reads them, and prints a short status text.
# Nothing leaves this Mac. Remove the "statusLine" entry from ~/.claude/settings.json to turn it off.
dir="$HOME/Library/Application Support/OpenOrbital"
mkdir -p "$dir"
input=$(cat)

# Keep the last raw input (for checking the format). Owner-only.
umask 077
printf '%s' "$input" > "$dir/statusline-last.json.tmp" && mv "$dir/statusline-last.json.tmp" "$dir/statusline-last.json"

five=$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)
week=$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty' 2>/dev/null)
five_reset=$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.resets_at // empty' 2>/dev/null)
week_reset=$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.resets_at // empty' 2>/dev/null)

if [ -n "$five$week" ]; then
  jq -n --arg five "$five" --arg week "$week" --arg fr "$five_reset" --arg wr "$week_reset" --argjson now "$(date +%s)" '
    {updated: $now,
     five_hour: (if $five == "" then null else ($five|tonumber) end),
     seven_day: (if $week == "" then null else ($week|tonumber) end),
     five_hour_resets_at: (if $fr == "" then null else $fr end),
     seven_day_resets_at: (if $wr == "" then null else $wr end)}' \
    > "$dir/usage.json.tmp" && mv "$dir/usage.json.tmp" "$dir/usage.json"
fi

model=$(printf '%s' "$input" | jq -r '.model.display_name // empty' 2>/dev/null)
out="${model:-Claude}"
[ -n "$five" ] && out="$out · 5h ${five%.*}%"
[ -n "$week" ] && out="$out · wk ${week%.*}%"
printf '%s' "$out"
