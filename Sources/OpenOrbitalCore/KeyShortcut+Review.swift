import Foundation

// How the review sheet writes a shortcut (orchestrator's ruling 2 on step B6): modifiers as the Mac's symbols, named keys
// as words, because few people read "↩" or "⎋". `KeyShortcut.symbols` stays as it is: the settings and the device use it.

public extension KeyShortcut {
    /// The named keys, as the review sheet writes them.
    static let reviewWords: [String: String] = [
        "return": "Return", "enter": "Enter", "escape": "Escape", "esc": "Escape", "tab": "Tab", "space": "Space",
        "delete": "Delete", "left": "Left Arrow", "right": "Right Arrow", "up": "Up Arrow", "down": "Down Arrow",
    ]

    /// "cmd+v" → "⌘V", "shift+return" → "⇧Return", "cmd+opt+left" → "⌥⌘Left Arrow". Text that is no shortcut is returned
    /// as is (the caller treats it as file text).
    static func reviewText(_ text: String) -> String {
        guard let shortcut = KeyShortcut(text) else { return text }
        var out = ""
        if shortcut.modifiers.contains(.control) { out += "⌃" }
        if shortcut.modifiers.contains(.option) { out += "⌥" }
        if shortcut.modifiers.contains(.shift) { out += "⇧" }
        if shortcut.modifiers.contains(.command) { out += "⌘" }
        let key = text.hasSuffix("++") ? "+" : String(text.lowercased().split(separator: "+").last ?? "")
        return out + (reviewWords[key] ?? key.uppercased())
    }
}
