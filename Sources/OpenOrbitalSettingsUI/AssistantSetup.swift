import Foundation

/// How each assistant is told about the helper (docs/history/DESIGN-mcp.md 1.1 and its fact check): the exact text to run or to
/// paste, with the real path of this Mac's helper. The app never writes another app's configuration itself; the user
/// copies the text. The names and file paths are the assistants' own, so they are not translated.
public enum AssistantSetup: String, CaseIterable, Identifiable, Sendable {
    case claudeCode, claudeDesktop, codex, cursor, geminiCLI, grokBuild, vsCode

    public var id: String { rawValue }

    /// What the General page starts on (the pictures of each assistant's text set it; nothing else does).
    nonisolated(unsafe) public static var initial = AssistantSetup.claudeCode

    public var name: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .claudeDesktop: "Claude Desktop"
        case .codex: "Codex CLI"
        case .cursor: "Cursor"
        case .geminiCLI: "Gemini CLI"
        case .grokBuild: "Grok Build CLI"
        case .vsCode: "VS Code"
        }
    }

    /// The file the text goes into; nil when the text is a command for Terminal.
    public var file: String? {
        switch self {
        case .claudeCode, .codex, .grokBuild: nil
        case .claudeDesktop: "~/Library/Application Support/Claude/claude_desktop_config.json"
        case .cursor: "~/.cursor/mcp.json"
        case .geminiCLI: "~/.gemini/settings.json"
        case .vsCode: ".vscode/mcp.json"
        }
    }

    /// The text to copy, for the helper at this path.
    public func text(helper path: String) -> String {
        switch self {
        case .claudeCode: "claude mcp add --transport stdio --scope user open-orbital -- " + Self.shell(path)
        case .codex: "codex mcp add open-orbital -- " + Self.shell(path)
        case .grokBuild: "grok mcp add open-orbital -- " + Self.shell(path)
        case .claudeDesktop, .cursor, .geminiCLI:
            "{\n  \"mcpServers\": {\n    \"open-orbital\": {\n      \"command\": \(Self.json(path))\n    }\n  }\n}"
        case .vsCode:
            "{\n  \"servers\": {\n    \"open-orbital\": {\n      \"type\": \"stdio\",\n      \"command\": \(Self.json(path))\n    }\n  }\n}"
        }
    }

    /// The path as one word for a shell: as it is when nothing in it means something there, else in single quotes.
    static func shell(_ path: String) -> String {
        let plain = path.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || "/._-+".unicodeScalars.contains($0)) }
        return plain ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The path as a JSON string.
    static func json(_ path: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: path, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }
}
