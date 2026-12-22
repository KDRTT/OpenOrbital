import CoreGraphics
import Foundation

/// A keyboard shortcut such as "cmd+shift+c" or "return".
public struct KeyShortcut: Equatable, Sendable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)
    }

    public let keyCode: CGKeyCode
    public let modifiers: Modifiers
    public let description: String

    /// Parses "cmd+shift+c", "return", "escape", "cmd+\\" … Case-insensitive.
    public init?(_ text: String) {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "cmd++" means the plus key.
        if text.hasSuffix("++") { parts.removeLast(2); parts.append("+") }
        guard let keyName = parts.popLast(), let code = Self.keyCodes[keyName] else { return nil }
        var modifiers: Modifiers = []
        for part in parts {
            switch part {
            case "cmd", "command": modifiers.insert(.command)
            case "shift": modifiers.insert(.shift)
            case "opt", "option", "alt": modifiers.insert(.option)
            case "ctrl", "control": modifiers.insert(.control)
            default: return nil
            }
        }
        self.keyCode = code
        self.modifiers = modifiers
        self.description = text.lowercased()
    }

    private init(keyCode: CGKeyCode, modifiers: Modifiers, description: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.description = description
    }

    /// The same shortcut on another key position (`KeyboardLayout`).
    public func at(_ keyCode: CGKeyCode) -> KeyShortcut { KeyShortcut(keyCode: keyCode, modifiers: modifiers, description: description) }

    /// The letter of the shortcut's key, when it is a letter key.
    public var letter: Character? {
        guard let name = description.split(separator: "+").last, name.count == 1, let c = name.first, ("a"..."z").contains(c) else { return nil }
        return c
    }

    public var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        return flags
    }

    /// US-layout virtual key codes (Carbon kVK_*). Covers what Claude's shortcuts use.
    static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
        "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "enter": 36,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45,
        "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "escape": 53, "esc": 53,
        "+": 24, "left": 123, "right": 124, "down": 125, "up": 126,
    ]
}

/// Which shortcut each command sends to Claude.
public struct ShortcutMap: Sendable {
    public private(set) var shortcuts: [String: KeyShortcut]

    /// Defaults for Claude desktop 2.31226.1 (checked 2026-10-16).
    /// newchat / sidebar / search come from Claude's own menu definitions (verified).
    /// send / copy / stop live in the claude.ai page and are NOT verified yet.
    public static let defaultText: [String: String] = [
        "claude.newchat": "cmd+n",        // File › New Chat (verified)
        "claude.sidebar": "cmd+b",        // View › Show/Hide Sidebar (verified)
        "claude.search": "cmd+k",         // Command Palette… (verified)
        "claude.send": "return",          // unverified
        "claude.accept": "tab",           // Tab accepts the grey prompt suggestion (documented in user reports, not yet verified here)
        "claude.stop": "escape",          // unverified
    ]

    public static let `default` = ShortcutMap(text: defaultText)

    public init(text: [String: String]) {
        shortcuts = text.compactMapValues(KeyShortcut.init)
    }

    public func shortcut(for commandID: String) -> KeyShortcut? { shortcuts[commandID] }

    /// Defaults, overridden by a JSON file `{ "claude.copy": "cmd+shift+c", … }`.
    /// A missing or broken file leaves the defaults in place.
    public static func load(overridesAt url: URL) -> ShortcutMap {
        var text = defaultText
        if let data = try? Data(contentsOf: url),
           let overrides = try? JSONDecoder().decode([String: String].self, from: data) {
            for (id, value) in overrides where KeyShortcut(value) != nil { text[id] = value }
        }
        return ShortcutMap(text: text)
    }

    public static var overridesURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenOrbital/shortcuts.json")
    }
}
