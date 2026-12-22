import Carbon
import OpenOrbitalCore

/// Where a letter is on the Mac's keyboard layout. A recipe names the letter an app listens to ("cmd+z": Undo), and
/// `KeyShortcut` holds that letter's place on a US keyboard. On another layout the same place is another letter: on a
/// Belgian or French keyboard the US place of Z is W, so Undo arrived as Command-W, Close. A recipe's keystroke is
/// therefore moved to the place that types its letter. A keystroke the user recorded is a place already and stays as it is.
@MainActor
enum KeyboardLayout {
    /// The shortcut on the place that types its letter now; unchanged for other keys, and when the layout has no such
    /// letter (Greek, Cyrillic: apps then read the US place themselves).
    static func placed(_ shortcut: KeyShortcut) -> KeyShortcut {
        guard shortcut.letter != nil, let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return shortcut }
        return placed(shortcut, on: source)
    }

    static func placed(_ shortcut: KeyShortcut, on source: TISInputSource) -> KeyShortcut {
        guard let letter = shortcut.letter, let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return shortcut }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        if types(letter, at: shortcut.keyCode, data) { return shortcut }
        return (0..<UInt16(51)).first { types(letter, at: $0, data) }.map(shortcut.at) ?? shortcut
    }

    /// True when the key at `code` types `letter` without a modifier. The letter keys are all below 51 (Delete).
    private static func types(_ letter: Character, at code: UInt16, _ layout: Data) -> Bool {
        layout.withUnsafeBytes { bytes in
            guard let table = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return false }
            var dead: UInt32 = 0, length = 0
            var text = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(table, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, text.count, &length, &text)
            return status == noErr && String(utf16CodeUnits: text, count: length) == String(letter)
        }
    }
}
