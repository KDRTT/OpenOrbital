import AppKit
import OpenOrbitalCore

/// Posts the keyboard's media keys (play/pause, next, previous, volume, mute) as system events, so whichever player has
/// them acts, as with the keys on a Mac keyboard. Needs Accessibility, like the keystrokes.
enum MediaKeyPoster {
    /// The `NX_KEYTYPE_*` codes (IOKit's ev_keymap.h).
    static func code(_ key: MediaKey) -> Int {
        switch key {
        case .volumeUp: 0
        case .volumeDown: 1
        case .mute: 7
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
    }

    static func post(_ key: MediaKey) -> Bool {
        var posted = true
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                                 modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                                 timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                                 data1: (code(key) << 16) | (state << 8), data2: -1),
                  let cgEvent = event.cgEvent else { posted = false; continue }
            cgEvent.post(tap: .cghidEventTap)
        }
        return posted && AXIsProcessTrusted()
    }
}

/// Opens an app by bundle id, or a link.
enum Opener {
    /// Only what a layout may hold (an https, http or mailto link, or a bundle id), whoever asks: a second barrier
    /// behind the controller's check, so no stored or added action can open `file:`, an app's own scheme or anything else.
    static func isAllowed(_ thing: String) -> Bool { LayoutValidator.isAllowedOpen(thing) }

    static func open(_ thing: String) -> Bool {
        guard isAllowed(thing) else { return false }
        if thing.contains(":"), let url = URL(string: thing) { return NSWorkspace.shared.open(url) }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: thing) else { return false }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}
