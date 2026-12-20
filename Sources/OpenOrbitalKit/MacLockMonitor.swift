import AppKit
import CoreGraphics

/// Tells when the Mac is locked: the lock screen (also from the screen saver or sleep when a password is required) and
/// a switch to another user. The devices must never act on a locked Mac.
@MainActor
public final class MacLockMonitor {
    public private(set) var isLocked: Bool
    public var onChange: ((Bool) -> Void)?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    public init() {
        isLocked = Self.sessionIsLocked()
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        add(distributed, "com.apple.screenIsLocked") { $0.set(true) }
        add(distributed, "com.apple.screenIsUnlocked") { $0.set(Self.sessionIsLocked()) }
        add(workspace, NSWorkspace.sessionDidResignActiveNotification.rawValue) { $0.set(true) }
        add(workspace, NSWorkspace.sessionDidBecomeActiveNotification.rawValue) { $0.set(Self.sessionIsLocked()) }
    }

    /// The window server's own answer: locked, or not on the console (another user is active).
    public static func sessionIsLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if (session["CGSSessionScreenIsLocked"] as? Bool) == true { return true }
        if let onConsole = session[kCGSessionOnConsoleKey as String] as? Bool, !onConsole { return true }
        return false
    }

    private func add(_ center: NotificationCenter, _ name: String, _ action: @escaping @MainActor (MacLockMonitor) -> Void) {
        let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, token))
    }

    private func set(_ locked: Bool) {
        guard locked != isLocked else { return }
        isLocked = locked
        onChange?(locked)
    }
}
