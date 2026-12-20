import AppKit

/// The core providers a recipe can name (docs/history/PLAN-open-platform.md). A provider's code runs only while a recipe in use
/// names it. This is also the seam a store build uses to leave a provider out ("Two build targets").
public enum BuiltInProvider: String, CaseIterable, Sendable {
    case solidcraft, claude, music

    /// True while a recipe in use names this provider.
    public func isOn(in registry: RecipeRegistry = .shared) -> Bool { registry.providers.contains(rawValue) }
}

/// What the Claude module needs from the Mac in own mode: the Claude app's chats and voice, Claude Code's hooks and
/// status line (files in the home folder). Made only when the Claude module is made, so nothing here runs while the
/// Claude recipe is off.
@MainActor
public struct ClaudeParts {
    public var hooks: ClaudeHooks
    public var usage: UsageSource?
    public var sessions: SessionSource?
    /// Changes which usage window is read (the setting changed).
    public var setUsageWindow: (UsageWindow) -> Void

    public init(hooks: ClaudeHooks, usage: UsageSource?, sessions: SessionSource?, setUsageWindow: @escaping (UsageWindow) -> Void = { _ in }) {
        self.hooks = hooks; self.usage = usage; self.sessions = sessions; self.setUsageWindow = setUsageWindow
    }

    /// The link that opens a Code-tab chat in the Claude app. The id comes from a file in Claude's folder: it is encoded
    /// as a query value, so it can't add parameters or change the link.
    nonisolated static func sessionURL(_ id: String) -> URL? {
        // Only unreserved characters stay as they are (RFC 3986): "&", "=", "+", "#" and the rest are percent-encoded.
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let value = id.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        var parts = URLComponents()
        parts.scheme = "claude"; parts.host = "code"; parts.path = "/continue"
        parts.percentEncodedQuery = "session=\(value)&source=spacemouse"
        return parts.url
    }

    /// The real ones (moved here from `OwnRoute`).
    public static func live(window: UsageWindow) -> ClaudeParts {
        let combined = CombinedUsageSource(app: ClaudeAppUsageSource(window: window), statusLine: StatusLineUsageSource(window: window))
        var usage: UsageSource = combined
        #if DEBUG
        if ProcessInfo.processInfo.environment["CSM_FAKE_USAGE"] == "1" { usage = FakeUsageSource() }   // developer only
        #endif
        let voice = ClaudeVoiceControl()
        let attentionFile = AttentionFile()
        var sessionAttention = SessionAttention()
        let claudePID: () -> pid_t? = {
            NSRunningApplication.runningApplications(withBundleIdentifier: HelperConfiguration.default.targetBundleID).first?.processIdentifier
        }
        let hooks = ClaudeHooks(
            openSession: { id in ClaudeParts.sessionURL(id).map { NSWorkspace.shared.open($0) } ?? false },
            toggleVoice: { done in
                guard let pid = claudePID() else { done(nil); return }
                voice.toggle(pid: pid, done: done)
            },
            voiceState: { voice.isRecording() },
            waitingSessions: {
                let now = ProcessInfo.processInfo.systemUptime
                for record in attentionFile.pollRecords() { sessionAttention.apply(record, at: now) }
                return sessionAttention.waiting(at: now)
            },
            planName: { combined.app.planName },
            acknowledgeSession: { sessionAttention.acknowledge($0) })
        var sessions: SessionSource = DesktopSessionSource()
        #if DEBUG
        if ProcessInfo.processInfo.environment["CSM_FAKE_SESSIONS"] == "1" { sessions = FakeSessionSource(OwnRoute.demoSessions) }   // developer only
        #endif
        return ClaudeParts(hooks: hooks, usage: usage, sessions: sessions, setUsageWindow: { combined.window = $0 })
    }
}
