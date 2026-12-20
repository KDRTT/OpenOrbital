import AppKit
import OSLog
import TDxNavlib

/// Opens a Navlib session while the target app is in front and closes it when
/// it is not. Closing (not `focus = false`) is what hands the device back.
@MainActor
public final class HelperController {
    private var configuration: HelperConfiguration
    private let log = Logger(subsystem: "com.kdrtt.openorbital", category: "helper")
    private var session: TDxNavlibSession?
    private var observer: NSObjectProtocol?
    /// Process of the target app while it is in front; key presses are sent only here.
    private var targetPID: pid_t?
    private var shortcuts = ShortcutMap.default
    private let usageSource: UsageSource?
    private var usagePercent: Int?
    private var usageTimer: Timer?

    /// Called when the display lock changes (the lock LED follows it).
    public var onLockChanged: ((Bool) -> Void)?
    public var isLocked: Bool { configuration.holdAlways }

    /// Called with the command when a key is pressed while the target app is in front.
    public var onCommand: ((ClaudeCommand) -> Void)?

    public init(configuration: HelperConfiguration = .default, usage: UsageSource? = StatusLineUsageSource()) {
        var configuration = configuration
        #if DEBUG
        if ProcessInfo.processInfo.environment["CSM_HOLD_ALWAYS"] == "1" { configuration.holdAlways = true }   // developer only
        #endif
        self.configuration = configuration
        usageSource = usage
    }

    public func start() {
        guard TDxNavlibSession.isAvailable() else {
            report("3DxWare driver not found — install it from 3dconnexion.com")
            return
        }
        shortcuts = ShortcutMap.load(overridesAt: ShortcutMap.overridesURL)
        if !KeystrokeSender.isTrusted {
            report("Accessibility permission missing — keys will show but not act. Asking macOS…")
            KeystrokeSender.requestTrust()
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            let pid = app?.processIdentifier
            MainActor.assumeIsolated { self?.frontmostChanged(to: bundleID, pid: pid) }
        }
        let front = NSWorkspace.shared.frontmostApplication
        frontmostChanged(to: front?.bundleIdentifier, pid: front?.processIdentifier)
        if usageSource != nil {
            usageTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshUsage() }
            }
        }
    }

    private func refreshUsage() {
        guard let usageSource, let session else { return }
        let percent = usageSource.currentPercent()
        guard percent != usagePercent else { return }
        usagePercent = percent
        try? session.publishActionSet(ClaudeCommands.actionSetID, label: ClaudeCommands.actionSetLabel,
                                      commands: publishedCommands())
        report("usage tile: \(percent.map(String.init) ?? "--")%")
    }

    public func stop() {
        usageTimer?.invalidate(); usageTimer = nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        release()
    }

    private func frontmostChanged(to bundleID: String?, pid: pid_t?) {
        let decision = FocusPolicy.decide(frontmostBundleID: bundleID, isHolding: session != nil,
                                          configuration: configuration)
        report("frontmost: \(bundleID ?? "nil") → \(decision)")
        switch decision {
        case .claim:
            targetPID = pid
            claim()
        case .keep:
            // Keystrokes go only to the target app, never to the settings or other apps.
            targetPID = bundleID == configuration.targetBundleID ? pid : nil
        case .release:
            targetPID = nil
            release()
        }
    }

    private func claim() {
        guard session == nil else { return }
        do {
            let session = try TDxNavlibSession(profileName: configuration.profileName)
            session.onCommand = { [weak self] id in self?.handle(commandID: id) }
            try session.publishActionSet(ClaudeCommands.actionSetID, label: ClaudeCommands.actionSetLabel,
                                         commands: publishedCommands())
            try session.setFocused(true)
            self.session = session
            report("target in front: session open, commands published")
        } catch {
            report("could not claim the device: \(error.localizedDescription)")
        }
    }

    private func publishedCommands() -> [TDxCommand] {
        if IconExperiment.isEnabled { return IconExperiment.commands() }
        return ClaudeCommands.commands(locked: configuration.holdAlways, usagePercent: usagePercent).map {
            let icon = $0.id == ClaudeCommands.usageID ? IconRenderer.usagePNG(percent: usagePercent)
                                                      : IconRenderer.png(glyph: $0.glyph)
            return TDxCommand(identifier: $0.id, label: $0.label, detail: $0.detail,
                              iconData: icon, iconFilePath: nil)
        }
    }

    /// Lock: hold the display on the Claude keys in every app, or follow the front app again.
    public func setLocked(_ locked: Bool) {
        guard configuration.holdAlways != locked else { return }
        configuration.holdAlways = locked
        report(locked ? "display locked: staying on the Claude keys" : "display unlocked: following the front app")
        if let session {
            // Same session, new label and icon for the lock key.
            try? session.publishActionSet(ClaudeCommands.actionSetID, label: ClaudeCommands.actionSetLabel,
                                          commands: publishedCommands())
        }
        let front = NSWorkspace.shared.frontmostApplication
        frontmostChanged(to: front?.bundleIdentifier, pid: front?.processIdentifier)
        onLockChanged?(locked)
    }

    private func toggleLock() { setLocked(!configuration.holdAlways) }

    /// For the lock key on the device.
    public func toggleLockFromDevice() { guard !macLocked else { return }; toggleLock() }

    private func release() {
        guard let session else { return }
        session.close()
        self.session = nil
        report("target in back: session closed")
    }

    /// The Mac is locked: commands are dropped (a keystroke posted to an app's process would reach it behind the lock screen).
    public var macLocked = false

    private func handle(commandID: String) {
        guard !macLocked else { report("command \(commandID) dropped: Mac locked"); return }
        if commandID == ClaudeCommands.lockID {
            toggleLock()
            return
        }
        if commandID == ClaudeCommands.usageID { return }  // display-only tile
        guard let command = ClaudeCommands.command(withID: commandID) else {
            report("unknown command \(commandID)")
            return
        }
        onCommand?(command)
        guard let pid = targetPID else { return }
        guard let shortcut = shortcuts.shortcut(for: command.id) else {
            report("command \(command.id): no shortcut configured")
            return
        }
        if KeystrokeSender.send(shortcut, to: pid) {
            report("command \(command.id) → \(shortcut)")
        } else {
            report("command \(command.id): not sent (Accessibility permission missing)")
        }
    }

    private func report(_ message: String) {
        log.info("\(message, privacy: .public)")
        FileHandle.standardError.write(Data("[OpenOrbital] \(message)\n".utf8))
    }
}
