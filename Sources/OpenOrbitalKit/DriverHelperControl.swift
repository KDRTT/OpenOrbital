import AppKit

/// 3DconnexionHelper owns the screen interface while it runs. Own mode needs it stopped; the official route needs it running.
@MainActor
public protocol DriverHelperControl: AnyObject {
    /// Quits 3DconnexionHelper so the screen interface is free. True when nothing holds it any more.
    func releaseDevice() async -> Bool
    /// Starts 3DconnexionHelper if it is not running and waits until it is. True when it runs.
    func ensureRunning() async -> Bool
}

/// The real thing: talks to the running app and starts it with `/usr/bin/open` (what `NSWorkspace.openApplication`
/// failed to do from our accessory app on 2026-10-16).
@MainActor
public final class LiveDriverHelper: DriverHelperControl {
    public static let bundleID = "com.3dconnexion.driver.helper"
    public static let path = "/Applications/3DconnexionHelper.app"

    private let path: String
    /// Is 3DconnexionHelper installed? (Tests answer no without looking.)
    private let isInstalled: () -> Bool

    public init(path: String = LiveDriverHelper.path, isInstalled: (() -> Bool)? = nil) {
        self.path = path
        self.isInstalled = isInstalled ?? { FileManager.default.fileExists(atPath: path) }
    }

    /// 3DconnexionHelper runs now (as `running()` sees it). Only looks.
    public static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    private func running() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
    }

    public func releaseDevice() async -> Bool {
        for app in running() {
            app.terminate()
            for _ in 0..<40 where !app.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
            if !app.isTerminated { app.forceTerminate() }
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        let free = running().isEmpty
        AppLog.log(.helper, free ? "3DconnexionHelper quit (own screen mode takes the device)" : "3DconnexionHelper would not quit")
        return free
    }

    /// Never waits on the main thread: `open` runs as its own process and is awaited through its termination handler, and
    /// the helper is looked for between short sleeps. On a Mac without 3DxWare there is nothing to start: true at once, so
    /// no false "did not start again".
    public func ensureRunning() async -> Bool {
        if !running().isEmpty { return true }
        guard isInstalled() else { return true }
        for _ in 1...3 {
            await Self.open(path)
            for _ in 0..<30 {
                if !running().isEmpty { AppLog.log(.helper, "3DconnexionHelper started (hand-back)"); return true }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        AppLog.log(.helper, "3DconnexionHelper did not start (hand-back failed)")
        return false
    }

    /// Runs `/usr/bin/open path` and returns when it has ended (or could not start).
    private static func open(_ path: String) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = [path]
            open.standardOutput = FileHandle.nullDevice
            open.standardError = FileHandle.nullDevice
            open.terminationHandler = { _ in done.resume() }
            do { try open.run() } catch { open.terminationHandler = nil; done.resume() }
        }
    }
}
