import AppKit
import ApplicationServices

/// Sends a keyboard shortcut to one app's process. Needs Accessibility permission
/// (System Settings › Privacy & Security › Accessibility).
public enum KeystrokeSender {
    /// True when the helper may post keyboard events.
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends the user to the Accessibility settings.
    public static func requestTrust() {
        // Value of kAXTrustedCheckOptionPrompt; the global itself trips Swift 6 concurrency checks.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Posts key-down and key-up for `shortcut` to the process `pid` only.
    @discardableResult
    public static func send(_ shortcut: KeyShortcut, to pid: pid_t) -> Bool {
        guard isTrusted,
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false)
        else { return false }
        down.flags = shortcut.eventFlags
        up.flags = shortcut.eventFlags
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}
