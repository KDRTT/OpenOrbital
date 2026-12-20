import Foundation

/// Adds Claude Code hooks (in ~/.claude/settings.json) that tell the app when Claude needs attention.
/// Merges with hooks the user already has, never removes theirs, makes a backup first, and can take its own entries out again.
public enum HookInstaller {
    public enum Result: Equatable, Sendable {
        case installed(backup: URL?)
        case alreadyInstalled
        case failed(String)
    }

    /// Claude Code event name, and the argument our script gets.
    static let hooks: [(claude: String, argument: AttentionEvent)] = [
        ("Notification", .notification), ("Stop", .stop), ("UserPromptSubmit", .userPromptSubmit), ("PreToolUse", .preToolUse),
    ]

    static let marker = "OpenOrbital/attention.sh"

    static func command(for event: AttentionEvent) -> String {
        "\"$HOME/Library/Application Support/OpenOrbital/attention.sh\" \(event.rawValue)"
    }

    /// The script. Same text as scripts/claude-attention.sh (a test keeps them identical).
    public static let script: String = scriptBody + "\n"
    private static let scriptBody = #"""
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
    """#

    public static func scriptURL(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/OpenOrbital/attention.sh")
    }

    /// Writes the newest script over our own installed copy (never touches settings.json). Call at start-up.
    @discardableResult
    public static func refreshScriptIfInstalled(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let url = scriptURL(home: home)
        guard let current = try? String(contentsOf: url, encoding: .utf8), current != script else { return false }
        guard (try? script.write(to: url, atomically: true, encoding: .utf8)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return true
    }

    public static func isInstalled(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard let object = readSettings(home: home) else { return false }
        return hooks.allSatisfy { entry in contains(object, claude: entry.claude) }
    }

    public static func install(home: URL = FileManager.default.homeDirectoryForCurrentUser, date: Date = Date()) -> Result {
        let fm = FileManager.default
        let settings = StatusLineInstaller.settingsURL(home: home)
        var object: [String: Any] = [:]
        if let data = try? Data(contentsOf: settings) {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failed("~/.claude/settings.json is not valid JSON; left it alone.")
            }
            object = parsed
        }
        if hooks.allSatisfy({ contains(object, claude: $0.claude) }) { return .alreadyInstalled }
        do {
            let scriptURL = scriptURL(home: home)
            try fm.createDirectory(at: scriptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            var backup: URL?
            if fm.fileExists(atPath: settings.path) {
                backup = try backUp(settings, kind: "hooks", date: date)
            } else {
                try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
            }

            var all = object["hooks"] as? [String: Any] ?? [:]
            for entry in hooks where !contains(object, claude: entry.claude) {
                var groups = all[entry.claude] as? [[String: Any]] ?? []
                groups.append(["hooks": [["type": "command", "command": command(for: entry.argument)]]])
                all[entry.claude] = groups
            }
            object["hooks"] = all
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            try (data + Data("\n".utf8)).write(to: settings, options: .atomic)
            return .installed(backup: backup)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// A copy of the settings file next to it, `settings.json.bak-<kind>-<date>` (one a day: an existing one is kept).
    private static func backUp(_ settings: URL, kind: String, date: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let candidate = settings.deletingLastPathComponent().appendingPathComponent("settings.json.bak-\(kind)-\(formatter.string(from: date))")
        if !FileManager.default.fileExists(atPath: candidate.path) { try FileManager.default.copyItem(at: settings, to: candidate) }
        return candidate
    }

    /// Takes only our own hook entries out; everything else stays. The file is copied first, as `install` does.
    @discardableResult
    public static func uninstall(home: URL = FileManager.default.homeDirectoryForCurrentUser, date: Date = Date()) -> Bool {
        let settings = StatusLineInstaller.settingsURL(home: home)
        guard var object = readSettings(home: home), var all = object["hooks"] as? [String: Any] else { return false }
        guard (try? backUp(settings, kind: "hooks-removed", date: date)) != nil else { return false }
        for (event, value) in all {
            let groups = (value as? [[String: Any]] ?? []).compactMap { group -> [String: Any]? in
                let kept = (group["hooks"] as? [[String: Any]] ?? []).filter { !(($0["command"] as? String) ?? "").contains(marker) }
                if kept.isEmpty { return nil }
                var copy = group; copy["hooks"] = kept; return copy
            }
            if groups.isEmpty { all.removeValue(forKey: event) } else { all[event] = groups }
        }
        if all.isEmpty { object.removeValue(forKey: "hooks") } else { object["hooks"] = all }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return false }
        return (try? (data + Data("\n".utf8)).write(to: settings, options: .atomic)) != nil
    }

    private static func readSettings(home: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: StatusLineInstaller.settingsURL(home: home)) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func contains(_ object: [String: Any], claude: String) -> Bool {
        let groups = ((object["hooks"] as? [String: Any])?[claude] as? [[String: Any]]) ?? []
        return groups.contains { group in
            ((group["hooks"] as? [[String: Any]]) ?? []).contains { (($0["command"] as? String) ?? "").contains(marker) }
        }
    }
}
