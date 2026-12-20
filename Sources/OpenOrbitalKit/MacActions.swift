import AppKit

/// The Mac's own actions a special action can run. Public API only (docs/history/PLAN-app-layouts.md, decisions of 2026-12-13):
/// the Mac is locked by posting ⌃⌘Q, never through a private framework. Both run on a background queue, so the main
/// thread (which carries the cap and the screen) never waits on them.
public enum MacActions {
    private static let queue = DispatchQueue(label: "OpenOrbital.macActions", qos: .userInitiated)

    /// ⌃⌘Q, the keyboard shortcut that locks the Mac.
    static let lockShortcut = KeyShortcut("ctrl+cmd+q")!

    /// Posts ⌃⌘Q to the whole system (as the keyboard does). False, and nothing posted, without Accessibility access:
    /// macOS would drop the event without saying so.
    public static func lockMac(log: (@Sendable (String) -> Void)? = nil) -> Bool {
        guard KeystrokeSender.isTrusted else { log?("lock the Mac: not sent, Accessibility access missing"); return false }
        let shortcut = lockShortcut
        queue.async {
            guard let source = CGEventSource(stateID: .hidSystemState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false)
            else { log?("lock the Mac: could not make the key events"); return }
            down.flags = shortcut.eventFlags
            up.flags = shortcut.eventFlags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            log?("lock the Mac: posted ctrl+cmd+q")
        }
        return true
    }

    /// Puts the displays to sleep (`pmset displaysleepnow`, a tool every Mac has). The Mac asks for the password on wake
    /// only when the user's settings say so.
    public static func sleepDisplay(log: (@Sendable (String) -> Void)? = nil) -> Bool {
        let tool = URL(fileURLWithPath: "/usr/bin/pmset")
        guard FileManager.default.isExecutableFile(atPath: tool.path) else { return false }
        queue.async {
            let task = Process()
            task.executableURL = tool
            task.arguments = ["displaysleepnow"]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run(); log?("sleep the display: pmset started") } catch { log?("sleep the display: \(error.localizedDescription)") }
        }
        return true
    }
}
