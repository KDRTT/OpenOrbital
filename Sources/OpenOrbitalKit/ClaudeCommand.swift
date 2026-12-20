import Foundation

/// A Claude desktop action that can be put on a SpaceMouse key.
///
/// `id` is stored by 3DxWare in the user's key assignments, so it must never
/// change once released. Labels are short: the Enterprise display cell is small.
public struct ClaudeCommand: Equatable, Sendable {
    public let id: String
    public let label: String
    public let detail: String
    /// Text drawn on the generated icon.
    public let glyph: String

    public init(id: String, label: String, detail: String, glyph: String) {
        self.id = id
        self.label = label
        self.detail = detail
        self.glyph = glyph
    }
}

public enum ClaudeCommands {
    /// The action set id. Also the 3DxWare "environment" key assignments live under.
    public static let actionSetID = "claude.set"
    public static let actionSetLabel = "Claude"

    /// Order = suggested layout on function keys 1–6.
    public static let all: [ClaudeCommand] = [
        ClaudeCommand(id: "claude.newchat", label: "New chat", detail: "Start a new chat", glyph: "+"),
        ClaudeCommand(id: "claude.sidebar", label: "Sidebar", detail: "Toggle the sidebar", glyph: "☰"),
        ClaudeCommand(id: "claude.search", label: "Search", detail: "Search chats", glyph: "?"),
        ClaudeCommand(id: "claude.send", label: "Send", detail: "Send the message", glyph: "↑"),
        ClaudeCommand(id: "claude.accept", label: "Accept", detail: "Accept the grey suggestion in the prompt box (then send)", glyph: "⇥"),
        ClaudeCommand(id: "claude.stop", label: "Stop", detail: "Stop generating", glyph: "■"),
        lock(locked: false),
        usage(percent: nil),
    ]

    /// Handled by the helper itself, not sent to Claude: switches between following the
    /// front app and holding the display. The label shows what the next press does.
    public static let lockID = "claude.lock"

    public static func lock(locked: Bool) -> ClaudeCommand {
        ClaudeCommand(id: lockID,
                      label: locked ? "Unlock display" : "Lock display",
                      detail: "Hold the display on these keys, or follow the front app again",
                      glyph: locked ? "●" : "○")
    }

    /// A tile that shows the usage percentage. Pressing it does nothing; the label and
    /// icon are republished when the number changes.
    public static let usageID = "claude.usage"

    public static func usage(percent: Int?) -> ClaudeCommand {
        ClaudeCommand(id: usageID,
                      label: percent.map { "Usage \($0)%" } ?? "Usage",
                      detail: "Claude plan usage (display only)",
                      glyph: percent.map { "\($0)%" } ?? "--")
    }

    /// The command list to publish for the current lock state and usage reading.
    public static func commands(locked: Bool, usagePercent: Int? = nil) -> [ClaudeCommand] {
        all.map {
            switch $0.id {
            case lockID: return lock(locked: locked)
            case usageID: return usage(percent: usagePercent)
            default: return $0
            }
        }
    }

    public static func command(withID id: String) -> ClaudeCommand? {
        all.first { $0.id == id }
    }

    /// Navlib id rule (siappcmd_types.h): A–Z, a–z, 0–9, '_', '-', '.'.
    public static func isValidIdentifier(_ id: String) -> Bool {
        !id.isEmpty && id.unicodeScalars.allSatisfy { scalar in
            (scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)) || "_-.".unicodeScalars.contains(scalar)
        }
    }
}
