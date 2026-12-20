import AppKit
import Carbon.HIToolbox
import ExcavatorCore

/// What the keys bound by place are called on the user's own keyboard layout: on a Belgian keyboard the drive keys read
/// Z / S, Q / D, A / E, and the arm's down key M. Read with the layout's own table (UCKeyTranslate), again whenever the layout changes.
@MainActor
enum KeyLabels {
    /// The key codes the HUD shows: the hands' keys and H (Home).
    static let homeCode: UInt16 = 4
    /// The key at the ANSI R place (reset view) and the one at the C place (cab view).
    static let resetViewCode: UInt16 = 15
    static let cabCode: UInt16 = 8
    /// The key at the ANSI T place: hide or show the panels' labels.
    static let labelsCode: UInt16 = 17
    static let codes: [UInt16] = KeyboardHands.bindings.map(\.code) + [homeCode, resetViewCode, cabCode, labelsCode]
    /// An ANSI keyboard's letters, when a layout gives none (an input method without a key table).
    static let ansi: [UInt16: String] = [13: "W", 1: "S", 0: "A", 2: "D", 12: "Q", 14: "E", 34: "I", 40: "K", 38: "J", 37: "L",
                                         32: "U", 31: "O", 35: "P", 41: ";", 43: ",", 47: ".", 4: "H", 15: "R", 8: "C", 17: "T"]

    static func current() -> [UInt16: String] {
        var labels: [UInt16: String] = [:]
        for code in codes { labels[code] = character(for: code) ?? ansi[code] ?? "?" }
        return labels
    }

    private static func character(for code: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(base.assumingMemoryBound(to: UCKeyboardLayout.self), code, UInt16(kUCKeyActionDisplay), 0,
                                  UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text.uppercased()
    }

    /// Calls `changed` whenever the user picks another keyboard layout.
    static func observe(_ changed: @escaping @MainActor () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { changed() } }
    }
}
