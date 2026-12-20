import ApplicationServices
import AppKit

/// Starts and stops voice input in the Claude desktop app. The app has no keyboard shortcut for it (checked 2026-10-25),
/// only the microphone control in the prompt box, which macOS Accessibility exposes as a checkbox named
/// "Press and hold to record" (value 1 = recording). A single press toggles it. Needs the Accessibility permission
/// that the app already asks for. Electron only builds its accessibility tree after `AXManualAccessibility` is set.
///
/// Every Accessibility call into Claude runs on a serial queue of its own (CLAUDE.md: never block the main thread on
/// another app): a toggle answers through its completion on the main thread, and the recording state the screen polls is
/// the last one read, refreshed in the background.
public final class ClaudeVoiceControl: @unchecked Sendable {
    /// Elements looked at, at most, in one search of Claude's windows (as `MenuReader.maxNodes`).
    static let maxNodes = 4000
    /// Seconds one Accessibility message to Claude may take (set on every element before it is asked anything).
    static let messagingTimeout: Float = 0.5
    /// Seconds one search of Claude's windows may take in all.
    static let searchTime: TimeInterval = 3

    private let lock = NSLock()
    private var cached: Bool?
    private var refreshing = false
    // Touched only on `queue`.
    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.claude-voice", qos: .userInitiated)
    private var element: AXUIElement?
    private var preparedPID: pid_t?

    public init() {}

    /// The recording state as last read (nil when unknown); asks for a fresh reading in the background. Never searches and
    /// never waits, so the screen can poll it.
    public func isRecording() -> Bool? {
        lock.lock()
        let value = cached, start = !refreshing
        if start { refreshing = true }
        lock.unlock()
        if start {
            queue.async { [self] in
                let now = readState()
                lock.lock(); cached = now; refreshing = false; lock.unlock()
            }
        }
        return value
    }

    /// Presses the microphone control; `done` gets the new recording state on the main thread (nil when it cannot be found
    /// or pressed).
    public func toggle(pid: pid_t, done: @escaping @MainActor @Sendable (Bool?) -> Void) {
        queue.async { [self] in
            let result = toggleNow(pid: pid)
            lock.lock(); cached = result; lock.unlock()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
        }
    }

    // MARK: On `queue` only

    private func readState() -> Bool? {
        guard let element, let value = Self.attribute(element, "AXValue") else { element = nil; return nil }
        return (value as? NSNumber)?.boolValue
    }

    private func toggleNow(pid: pid_t) -> Bool? {
        if element == nil || readState() == nil { element = find(pid: pid) }
        guard let element else { return nil }
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        guard AXUIElementPerformAction(element, "AXPress" as CFString) == .success else { self.element = nil; return nil }
        Thread.sleep(forTimeInterval: 0.15)                      // the checkbox needs a moment to flip (off the main thread)
        return readState()
    }

    private func find(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)
        if preparedPID != pid {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, true as CFTypeRef)
            preparedPID = pid
            Thread.sleep(forTimeInterval: 1.0)                   // first time: let the page build its tree
        }
        let deadline = ProcessInfo.processInfo.systemUptime + Self.searchTime
        for _ in 0..<2 {
            if let windows = Self.attribute(app, "AXWindows") as? [AXUIElement] {
                var budget = Self.maxNodes
                for window in windows { if let hit = Self.search(window, depth: 0, budget: &budget, until: deadline) { return hit } }
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return nil
    }

    /// Depth first, at most `budget` elements in all and until `deadline` (system uptime): a huge chat or a slow Claude must
    /// not keep the search going.
    static func search(_ element: AXUIElement, depth: Int, budget: inout Int, until deadline: TimeInterval) -> AXUIElement? {
        guard depth <= 45, budget > 0, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        budget -= 1
        if attribute(element, "AXRole") as? String == "AXCheckBox",
           (attribute(element, "AXDescription") as? String)?.lowercased().contains("record") == true { return element }
        for child in (attribute(element, "AXChildren") as? [AXUIElement]) ?? [] {
            if let hit = search(child, depth: depth + 1, budget: &budget, until: deadline) { return hit }
            if budget <= 0 { return nil }
        }
        return nil
    }

    /// Every element gets the short timeout before it is asked (a timeout set on the app's element does not reach the
    /// elements it hands out).
    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
