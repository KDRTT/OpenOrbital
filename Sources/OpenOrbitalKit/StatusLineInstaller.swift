import Foundation

/// Puts Claude Code's status line to work for the usage tile: writes our small script and adds `statusLine` to
/// ~/.claude/settings.json. Never overwrites a status line the user already has. Always makes a backup first.
public enum StatusLineInstaller {
    public enum Result: Equatable, Sendable {
        case installed(backup: URL?)
        case alreadyInstalled
        case otherStatusLinePresent
        case failed(String)
    }

    /// The command stored in settings.json.
    public static let command = "\"$HOME/Library/Application Support/OpenOrbital/statusline.sh\""

    /// The script. Same text as scripts/claude-statusline.sh (a test keeps them identical).
    public static let script: String = scriptBody + "\n"
    private static let scriptBody = #"""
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
    """#

    public static func scriptURL(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/OpenOrbital/statusline.sh")
    }

    public static func settingsURL(home: URL) -> URL { home.appendingPathComponent(".claude/settings.json") }

    /// True when settings.json already points at our script.
    public static func isInstalled(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard let data = try? Data(contentsOf: settingsURL(home: home)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["statusLine"] as? [String: Any],
              let command = status["command"] as? String
        else { return false }
        return command.contains("OpenOrbital/statusline.sh")
    }

    public static func install(home: URL = FileManager.default.homeDirectoryForCurrentUser, date: Date = Date()) -> Result {
        let fm = FileManager.default
        let settings = settingsURL(home: home)
        var object: [String: Any] = [:]
        if let data = try? Data(contentsOf: settings) {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failed("~/.claude/settings.json is not valid JSON; left it alone.")
            }
            object = parsed
        }
        if let existing = object["statusLine"] as? [String: Any] {
            if (existing["command"] as? String)?.contains("OpenOrbital/statusline.sh") == true { return .alreadyInstalled }
            return .otherStatusLinePresent
        }
        do {
            let scriptURL = scriptURL(home: home)
            try fm.createDirectory(at: scriptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            var backup: URL?
            if fm.fileExists(atPath: settings.path) {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd"
                formatter.locale = Locale(identifier: "en_US_POSIX")
                backup = settings.deletingLastPathComponent().appendingPathComponent("settings.json.bak-\(formatter.string(from: date))")
                if let backup, !fm.fileExists(atPath: backup.path) { try fm.copyItem(at: settings, to: backup) }
            } else {
                try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            object["statusLine"] = ["type": "command", "command": command]
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            try (data + Data("\n".utf8)).write(to: settings, options: .atomic)
            return .installed(backup: backup)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
