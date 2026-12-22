import Carbon
import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

struct KeyShortcutTests {
    @Test func parsesModifiersAndKey() throws {
        let s = try #require(KeyShortcut("cmd+shift+c"))
        #expect(s.keyCode == 8)
        #expect(s.modifiers == [.command, .shift])
        #expect(s.eventFlags.contains(.maskCommand))
        #expect(s.eventFlags.contains(.maskShift))
    }

    @Test func parsesNamedKeysAndAliases() throws {
        #expect(try #require(KeyShortcut("return")).keyCode == 36)
        #expect(try #require(KeyShortcut("Escape")).keyCode == 53)
        #expect(try #require(KeyShortcut("command+option+i")).modifiers == [.command, .option])
        #expect(try #require(KeyShortcut("cmd+\\")).keyCode == 42)
        #expect(try #require(KeyShortcut("cmd++")).keyCode == 24)
    }

    @Test func rejectsNonsense() {
        #expect(KeyShortcut("") == nil)
        #expect(KeyShortcut("cmd+") == nil)
        #expect(KeyShortcut("hyper+n") == nil)
        #expect(KeyShortcut("cmd+f13") == nil)
    }
}

struct ShortcutMapTests {
    @Test func everyCommandHasAValidDefault() {
        // The lock command is handled by the helper itself and has no shortcut.
        for command in ClaudeCommands.all where command.id != ClaudeCommands.lockID && command.id != ClaudeCommands.usageID {
            #expect(ShortcutMap.default.shortcut(for: command.id) != nil, "no default for \(command.id)")
        }
    }

    @Test func verifiedMenuShortcuts() {
        // From Claude desktop 2.31226.1 menu definitions.
        #expect(ShortcutMap.default.shortcut(for: "claude.newchat") == KeyShortcut("cmd+n"))
        #expect(ShortcutMap.default.shortcut(for: "claude.sidebar") == KeyShortcut("cmd+b"))
        #expect(ShortcutMap.default.shortcut(for: "claude.search") == KeyShortcut("cmd+k"))
    }

    @Test func overridesReplaceDefaultsAndIgnoreBadEntries() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("csm-\(UUID()).json")
        try Data(#"{"claude.accept":"cmd+option+c","claude.stop":"not a key"}"#.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let map = ShortcutMap.load(overridesAt: url)
        #expect(map.shortcut(for: "claude.accept") == KeyShortcut("cmd+option+c"))
        #expect(map.shortcut(for: "claude.stop") == KeyShortcut("escape"))
    }

    @Test func missingOverrideFileKeepsDefaults() {
        let map = ShortcutMap.load(overridesAt: URL(fileURLWithPath: "/nonexistent/shortcuts.json"))
        #expect(map.shortcut(for: "claude.newchat") == KeyShortcut("cmd+n"))
    }
}

/// A recipe's keystroke names a letter; it goes to the place of that letter on the keyboard layout in use.
@MainActor
struct KeyboardLayoutTests {
    func layout(_ name: String) throws -> TISInputSource {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout." + name] as CFDictionary
        let list = try #require(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        return try #require(list.first)
    }

    @Test func undoIsNotCloseOnABelgianKeyboard() throws {
        let belgian = try layout("Belgian"), us = try layout("US"), german = try layout("German")
        func place(_ text: String, _ source: TISInputSource) throws -> CGKeyCode { KeyboardLayout.placed(try #require(KeyShortcut(text)), on: source).keyCode }
        #expect(try place("cmd+z", belgian) == 13 && place("cmd+z", us) == 6 && place("cmd+z", german) == 16)
        #expect(try place("m", belgian) == 41 && place("a", belgian) == 12 && place("q", belgian) == 0)
        // Letters in the same place, other keys and the modifiers stay as they are.
        #expect(try place("cmd+y", belgian) == 16 && place("return", belgian) == 36 && place("cmd+opt+up", belgian) == 126)
        let moved = KeyboardLayout.placed(try #require(KeyShortcut("cmd+shift+z")), on: belgian)
        #expect(moved.modifiers == [.command, .shift] && moved.description == "cmd+shift+z")
    }
}
