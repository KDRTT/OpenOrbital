import AppKit
import OpenOrbitalCore

// What a `StandaloneController` needs from the Mac, shared by own mode and by the added devices without it.

public extension StandaloneController.Hooks {
    /// The real ones. `handBack`: what "hand back to 3DxWare" does.
    @MainActor static func live(handBack: @escaping () -> Void) -> StandaloneController.Hooks {
        StandaloneController.Hooks(
            send: { KeystrokeSender.send($0, to: $1) },
            scroll: { ScrollPoster.post(pixels: $0, to: $1) },
            handBack: handBack,
            now: { ProcessInfo.processInfo.systemUptime },
            pid: { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier },
            media: { MediaKeyPoster.post($0) },
            open: { Opener.open($0) },
            system: { action in
                let log: @Sendable (String) -> Void = { NSLog("[OpenOrbital] %@", $0); AppLog.log(.error, $0) }
                switch action {
                case .lockMac: return MacActions.lockMac(log: log)
                case .sleepDisplay: return MacActions.sleepDisplay(log: log)
                case .handBack: return false            // the controller calls `handBack` for it
                }
            })
    }
}

/// Tells a controller which app is in front (now, and whenever it changes) and which apps quit, until `stop`.
@MainActor
final class AppFollower {
    private var observers: [NSObjectProtocol] = []

    init(_ controller: StandaloneController) {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak controller] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier, pid = app?.processIdentifier, name = app?.localizedName
            MainActor.assumeIsolated { controller?.frontmostChanged(bundleID: id, pid: pid, name: name) }
        })
        // NSWorkspace posts this on the main thread; reading the bundle id of the app that quit asks nothing of it.
        // The app's context goes (`StandaloneController.appTerminated`).
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak controller] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if let id { controller?.appTerminated(bundleID: id) } }
        })
        let front = NSWorkspace.shared.frontmostApplication
        controller.frontmostChanged(bundleID: front?.bundleIdentifier, pid: front?.processIdentifier, name: front?.localizedName)
    }

    func stop() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
    }
}
