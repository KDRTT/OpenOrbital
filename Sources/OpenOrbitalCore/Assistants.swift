import Foundation

// "Let AI assistants help" (docs/history/DESIGN-mcp.md, stage E): the stored switch, and what the General page shows about it.

public extension AppSettings {
    static let assistantsKey = "assistants.enabled"

    /// AI assistants may reach the app through the MCP helper. Off by default, and never in a backup: another Mac, or an
    /// imported file, never turns it on (`StoredKeys.neverInBackup`).
    var assistantsEnabled: Bool {
        get { defaults.bool(forKey: Self.assistantsKey) }
        set { if newValue { defaults.set(true, forKey: Self.assistantsKey) } else { defaults.removeObject(forKey: Self.assistantsKey) } }
    }
}

/// One call of an assistant, as the "Assistant activity" list shows it: never what was asked or answered.
public struct AssistantCall: Hashable, Sendable, Identifiable {
    public var id: Int
    public var date: Date
    /// The tool's name (`list_devices`), from the fixed list.
    public var tool: String
    /// The name the assistant gives itself; nobody checks it.
    public var client: FileText

    public init(id: Int, date: Date, tool: String, client: FileText) { self.id = id; self.date = date; self.tool = tool; self.client = client }
}

/// What the app's side of the link to the helper is doing.
public enum AssistantsState: Hashable, Sendable {
    case off
    case serving
    /// Another copy of the app serves the helper.
    case servedElsewhere
    /// The socket could not be made.
    case failed
}
