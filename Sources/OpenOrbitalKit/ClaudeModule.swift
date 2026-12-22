import Foundation
import OpenOrbitalCore
import OpenOrbitalProviders

/// What the Claude screen needs from the Claude app and Claude Code. The app passes the real ones; tests fake them.
public struct ClaudeHooks {
    /// Opens a Code-tab session in the Claude app (by its `local_…` id). False when it could not be asked.
    public var openSession: (String) -> Bool
    /// Toggles voice input in Claude and calls back (on the main thread) with the new recording state, or nil when it could
    /// not be done. The real one works off the main thread (Accessibility calls into Claude).
    public var toggleVoice: @MainActor (@escaping @MainActor @Sendable (Bool?) -> Void) -> Void
    /// Recording state as far as known right now (nil = unknown).
    public var voiceState: () -> Bool?
    /// Claude Code session ids (the CLI ones the hooks report) that wait for you.
    public var waitingSessions: () -> Set<String>
    /// Plan of the account the Claude app is on ("Pro", "Max"), if known.
    public var planName: () -> String?
    /// You opened this Claude Code session (CLI id): it no longer counts as waiting for you.
    public var acknowledgeSession: (String) -> Void
    /// Wall clock, to compare with the chat's focus time written by the Claude app.
    public var wallClock: () -> Date
    public init(openSession: @escaping (String) -> Bool = { _ in false },
                toggleVoice: @escaping @MainActor (@escaping @MainActor @Sendable (Bool?) -> Void) -> Void = { $0(nil) }, voiceState: @escaping () -> Bool? = { nil },
                waitingSessions: @escaping () -> Set<String> = { [] }, planName: @escaping () -> String? = { nil },
                acknowledgeSession: @escaping (String) -> Void = { _ in },
                wallClock: @escaping () -> Date = Date.init) {
        self.openSession = openSession; self.toggleVoice = toggleVoice; self.voiceState = voiceState
        self.waitingSessions = waitingSessions; self.planName = planName; self.acknowledgeSession = acknowledgeSession
        self.wallClock = wallClock
    }
}

/// The Claude screen (V1 key): the newest chats on six keys, the Claude commands (see `ClaudeScreen`), voice on key 6,
/// the usage tile, and tilt scrolling while Claude is the active app.
/// The Claude screen as a layout (its recipe puts it on V1 by default). With chats on, keys 1–3 and 7–9 are the chats
/// and the usage moves next to the status on keys 10–11; with chats off, those keys are Claude commands and a wide usage
/// gauge. The blocks are the Claude provider's (`ProviderScreens`).
enum ClaudeScreen {
    static let layerID = "claude"

    static func layout(showSessions: Bool, device: String = DeviceKind.spaceMouseEnterprise.settingsKey) -> Layout {
        ProviderScreens.claude(layer: layerID, showSessions: showSessions, device: device)
    }
}

@MainActor
final class ClaudeModule: OwnModule {
    static let provider = BuiltInProvider.claude.rawValue
    var provider: String? { Self.provider }
    private unowned let host: StandaloneController
    private let configuration: HelperConfiguration
    private let shortcuts: ShortcutMap
    private let usage: UsageSource?
    private let sessionSource: SessionSource?
    private let hooks: ClaudeHooks
    /// Session ids on keys 7, 8, 9. A session keeps its key while it stays in the newest three,
    /// so tiles do not jump under your finger when another chat becomes active.
    private var slots: [String] = []
    private var slotSessions: [String: ClaudeSession] = [:]
    /// The chat you just picked counts as open at once, until the app's own focus data catches up.
    private var picked: (id: String, until: TimeInterval)?
    /// A chat we asked the Claude app to open, until we have seen it become the focused chat (or retried once).
    private var pendingOpen: (id: String, pressedAt: Date, since: TimeInterval, retried: Bool)?
    private var claudePID: pid_t?

    init(host: StandaloneController, hooks: ClaudeHooks, configuration: HelperConfiguration, shortcuts: ShortcutMap,
         usage: UsageSource?, sessions: SessionSource?, showSessions: Bool) {
        self.host = host; self.hooks = hooks; self.configuration = configuration; self.shortcuts = shortcuts
        self.usage = usage; self.sessionSource = sessions
        host.state.showSessions = showSessions && sessions != nil
    }

    var defaultScreen: Layout? { ClaudeScreen.layout(showSessions: host.state.showSessions) }
    var layerID: String? { ClaudeScreen.layerID }
    var appBundleID: String? { configuration.targetBundleID }
    /// A chat waits for you (the blue mark; the LED ring pulses too). Ends when no chat waits any more.
    var callsForUser: Bool { host.state.chatsNeedingYou > 0 }
    var activePID: pid_t? { claudePID }
    /// Tilting scrolls Claude while the cap's focus is on Claude (Claude in front or locked into, by default).
    var tiltScrollPID: pid_t? { host.capApp == configuration.targetBundleID ? host.pid(ofCapApp: configuration.targetBundleID) : nil }

    func start() {
        refreshUsage()
        refreshSessions()
    }

    func activeAppChanged(bundleID: String?, pid: pid_t?) {
        let isClaude = bundleID == configuration.targetBundleID
        claudePID = isClaude ? pid : nil
        host.state.claudeInFront = isClaude
    }

    func refreshUsage() {
        guard let usage else { return }
        host.state.usageWindow = usage.shownWindow()
        host.state.usagePercent = usage.currentPercent()
        host.state.planName = hooks.planName()
    }

    /// Setting: six keys show the newest Claude sessions.
    func setShowSessions(_ value: Bool) {
        host.state.showSessions = value && sessionSource != nil
        refreshSessions()
    }

    /// Reads the newest six sessions and assigns them to the chat keys (stable slots).
    func refreshSessions() {
        guard host.state.showSessions, let sessionSource else { host.state.sessions = []; return }
        let newest = Self.oncePerID(sessionSource.latest(Self.chatCount))
        let ids = Set(newest.map(\.id))
        var next = slots.map { ids.contains($0) ? $0 : "" }              // keep survivors where they were
        var fresh = newest.map(\.id).filter { !next.contains($0) }.makeIterator()
        for index in next.indices where next[index].isEmpty { if let id = fresh.next() { next[index] = id } }
        while next.count < Self.chatCount, let id = fresh.next() { next.append(id) }
        slots = next.filter { !$0.isEmpty }
        // A source may list an id twice (two files of one chat): the newest activity counts, never a crash.
        slotSessions = Dictionary(newest.map { ($0.id, $0) }, uniquingKeysWith: { $0.lastActivity >= $1.lastActivity ? $0 : $1 })
        let nowTime = host.hooks.now()
        verifyPendingOpen(newest, now: nowTime)
        let focusedID: String?
        if let picked, picked.until > nowTime, ids.contains(picked.id) { focusedID = picked.id }
        else { focusedID = newest.max { $0.lastFocused < $1.lastFocused }?.id }
        var waiting = hooks.waitingSessions()
        // Looking at it counts as giving it your attention: the open chat, while Claude is in front (or the device is locked to it).
        if host.state.claudeInFront, let focusedID, let cli = slotSessions[focusedID]?.cliID, waiting.contains(cli) {
            hooks.acknowledgeSession(cli)
            waiting.remove(cli)
        }
        host.state.sessions = slots.compactMap { id in
            guard let s = slotSessions[id] else { return nil }
            let needsYou = s.cliID.map { waiting.contains($0) } ?? false
            return SessionTile(title: s.title, working: s.working && !needsYou, needsYou: needsYou, current: s.id == focusedID)
        }
        host.state.chatsNeedingYou = host.state.sessions.filter(\.needsYou).count
        if let recording = hooks.voiceState() { host.state.recording = recording }
    }

    /// After asking the Claude app to open a chat: if its focus time moved, it worked; if not after about a second
    /// (the link can be dropped while the app is in the background), ask once more.
    private func verifyPendingOpen(_ newest: [ClaudeSession], now: TimeInterval) {
        guard let pending = pendingOpen else { return }
        if let session = newest.first(where: { $0.id == pending.id }), session.lastFocused >= pending.pressedAt.addingTimeInterval(-0.3) {
            host.keyTrace?("open verified after \(Int((now - pending.since) * 1000)) ms"); pendingOpen = nil; return
        }
        guard now - pending.since >= 1.0 else { return }
        if pending.retried { host.keyTrace?("open NOT confirmed after retry"); pendingOpen = nil; return }
        host.keyTrace?("open not confirmed after \(Int((now - pending.since) * 1000)) ms: asking again")
        _ = hooks.openSession(pending.id)
        pendingOpen = (pending.id, pending.pressedAt, now, true)
    }

    /// Each id once, where it first comes, with the newest of its entries (two files of one chat must not give two keys).
    static func oncePerID(_ sessions: [ClaudeSession]) -> [ClaudeSession] {
        let newest = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { $0.lastActivity >= $1.lastActivity ? $0 : $1 })
        var seen = Set<String>()
        return sessions.compactMap { seen.insert($0.id).inserted ? newest[$0.id] : nil }
    }

    /// How many chats the chats block shows.
    static let chatCount = 6

    func blockKeyPressed(_ block: Block, key number: Int) -> Bool {
        switch block.kind {
        case "claude.chats": openChat(at: block.keys.firstIndex(of: number) ?? 0); return true
        case "claude.voice": toggleVoice(); return true
        case "claude.usage", "claude.status", "claude.usageAndStatus": return true          // shows only
        default: return false
        }
    }

    private func openChat(at index: Int) {
        guard index < slots.count, let session = slotSessions[slots[index]] else { return }
        let opened = hooks.openSession(session.id)
        if opened {
            let alreadyOpen = host.state.sessions.indices.contains(index) && host.state.sessions[index].current
            pendingOpen = alreadyOpen ? nil : (session.id, hooks.wallClock(), host.hooks.now(), false)
            picked = (session.id, host.hooks.now() + 4)
            if let cli = session.cliID { hooks.acknowledgeSession(cli) }
            refreshSessions()
        }
        if opened { host.state.confirm(tr("device.claude.note.openingChat", "Opening chat")) }
        else { host.state.note = tr("device.claude.note.openFailed", "Could not open the chat") }
    }

    /// Voice input on or off.
    private func toggleVoice() {
        hooks.toggleVoice { [weak self] recording in
            guard let self else { return }
            if let recording {
                self.host.state.recording = recording
                self.host.state.note = recording ? tr("device.claude.note.listening", "Listening…") : tr("device.claude.note.voiceStopped", "Voice stopped")
            } else { self.host.state.note = tr("device.claude.note.needChatOrAccess", "Open a Claude chat · allow Accessibility") }
        }
    }

    func run(command id: String) -> Bool {
        guard let command = ClaudeCommands.command(withID: id) else { return false }
        guard let pid = claudePID else { host.state.note = tr("device.claude.note.bringToFront", "Bring Claude to the front"); return true }
        guard let shortcut = shortcuts.shortcut(for: command.id) else { return true }
        if host.hooks.send(shortcut, pid) { host.state.confirm(host.state.providerLabels[id] ?? command.label) }
        else { host.state.note = tr("device.claude.note.allowAccess", "Allow Accessibility") }
        return true
    }

    func beforeRedraw() {
        let blinking = host.state.sessions.contains { $0.needsYou }
        host.state.blink = blinking && Int(host.hooks.now() * 2.5) % 2 == 0
    }
}
