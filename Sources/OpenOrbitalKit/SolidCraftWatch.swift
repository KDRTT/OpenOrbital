import AppKit
import OpenOrbitalCore

/// Whether SolidCraft is installed and open, for the setup guide, the device pages and the diagnostic report. It follows
/// macOS's launch and quit notices; it never asks SolidCraft anything (no Accessibility, no Apple events), so nothing here
/// can wait on another app.
@MainActor
public final class SolidCraftWatch {
    public private(set) var isRunning = false
    public private(set) var isInstalled = false
    /// SolidCraft opened or quit.
    public var onChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private let bundleID: String

    public init(bundleID: String = SolidCraftLink.bundleID) { self.bundleID = bundleID }

    public func start() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let self, app?.bundleIdentifier == self.bundleID else { return }
                MainActor.assumeIsolated { self.refresh() }
            })
        }
    }

    public func stop() {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
    }

    private func refresh() {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        let installed = running || NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        guard running != isRunning || installed != isInstalled else { return }
        isRunning = running; isInstalled = installed
        AppLog.log(.app, running ? "SolidCraft is open" : (installed ? "SolidCraft is not open" : "SolidCraft is not installed"))
        onChange?()
    }

    /// SolidCraft's version from its bundle, nil when it is not installed.
    public var version: String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String
    }
}
