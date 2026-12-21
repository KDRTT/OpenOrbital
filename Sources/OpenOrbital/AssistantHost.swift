import AppKit
import OpenOrbitalBridge
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// The app's side of "Let AI assistants help" (docs/history/DESIGN-mcp.md, stage E): it serves the MCP helper while the switch is
/// on, and keeps the General page's list of what assistants asked. The controller only tells it when the settings changed
/// and when the app quits.
@MainActor
final class AssistantHost {
    let model = AssistantsModel()
    /// What assistants proposed, in memory only.
    let proposals = ProposalQueue()
    /// What an assistant asked to watch, and the session the user started (stage E6).
    let watch = WatchDesk()
    let watchModel: AssistantWatchModel
    private(set) lazy var watchWindow = WatchWindow(model: watchModel)
    /// What an assistant asked to read of an app's menus, and the list the user sent (stage E7).
    let menus = MenuDesk()
    private(set) lazy var menusWindow = MenusWindow(model: AssistantMenusModel(desk: menus, reader: { await MenuReader.read(bundleID: $0) },
                                                                               appName: AssistantHost.appName, now: { ProcessInfo.processInfo.systemUptime }))
    private var lessonObserver: NSObjectProtocol?
    /// Shows a proposal's review sheet and does what the user decides.
    private let review: @MainActor (Proposal) async -> ProposalOutcome
    private let settings: AppSettings
    private let server: BridgeServer

    /// `changed`: the waiting proposals changed (the menu-bar icon's dot).
    /// `diagnostics`: the report for `get_diagnostics` (the same as Help › Save Diagnostic Report…), with this many log lines.
    init(settings: AppSettings, approvals: RecipeApprovals?, learning: LearningAccess, changed: @escaping @MainActor () -> Void,
         diagnostics: @escaping @Sendable (Int) async -> JSONValue? = { _ in nil },
         review: @escaping @MainActor (Proposal) async -> ProposalOutcome) {
        self.settings = settings
        self.review = review
        let start = Date()
        watchModel = AssistantWatchModel(desk: watch, access: learning, known: AddDeviceWindow.known, now: { Date().timeIntervalSince(start) })
        let info = Bundle.main.infoDictionary
        let build = BridgeBuild(version: info?["CFBundleShortVersionString"] as? String ?? "0", build: info?["CFBundleVersion"] as? String ?? "0")
        // Read when a helper first connects, off the main thread: an ad-hoc build checks its whole seal for it.
        let policy = HelperPolicy()
        let model = model
        server = BridgeServer(place: MCPPaths.socketCandidates().first, build: build,
                              services: HostServices(build: build, settings: settings, approvals: approvals, proposals: proposals, watch: watch, menus: menus,
                                                     diagnostics: diagnostics),
                              called: { op, client in
                                  DispatchQueue.main.async { MainActor.assumeIsolated { model.called(tool: op.tool, client: client.name) } }
                              },
                              log: { line in if ProcessInfo.processInfo.environment["CSM_DEBUG"] == "1" { NSLog("[OpenOrbital] %@", line) } },
                              allows: { PeerCheck.allows($0, policy.value) })
        model.review = { [weak self] in self?.open($0) }
        proposals.onChange { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.model.proposals = self.lines.map { ($0.id, $0.title) }
                    changed()
                }
            }
        }
        watch.onChange { DispatchQueue.main.async { MainActor.assumeIsolated { changed() } } }
        menus.onChange { DispatchQueue.main.async { MainActor.assumeIsolated { changed() } } }
        // The assistant stopped, the switch went off, or the assistant went away: the session ends in the app too.
        let watchModel = watchModel
        watch.onStop { _ in DispatchQueue.main.async { MainActor.assumeIsolated { watchModel.stop() } } }
        // A lesson of "Add a Device…" keeps new watch requests away.
        let watch = watch
        lessonObserver = NotificationCenter.default.addObserver(forName: LearningSession.didChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { watch.lessonRuns(LearningSession.anyListening && !watchModel.isWatching) }
        }
    }

    /// The menu's lines for an assistant's requests, and the session that runs.
    var requestLines: [ProposalLine] {
        var lines: [ProposalLine] = []
        if let watching = watch.watching { lines.append(.watching(watching.request.id, device: watching.device.name)) }
        else if let asked = watch.waiting { lines.append(.watchRequest(asked.id)) }
        if let asked = menus.waiting { lines.append(.menusRequest(asked.id, app: Self.appName(asked.bundleID), bundleID: asked.bundleID)) }
        return lines
    }

    /// Something waits for the user (the menu-bar icon's dot).
    var asksUser: Bool { !proposals.waiting.isEmpty || watch.waiting != nil || menus.waiting != nil }

    /// The user clicked a request's line.
    func answer(_ id: String) {
        if id.hasPrefix("w-") { watchWindow.show() }
        if id.hasPrefix("m-") { menusWindow.show() }
    }

    /// An app's name as macOS shows it; nil when it is not installed.
    nonisolated static func appName(_ bundle: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        }
    }

    /// The menu's line for each waiting proposal.
    var lines: [ProposalLine] {
        proposals.waiting.map { proposal in
            ProposalLine(proposal) { bundle in
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map {
                    FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
                }
            }
        }
    }

    /// The user clicked a proposal's line: its sheet opens, and the assistant hears the answer.
    func open(_ id: String) {
        guard let proposal = proposals.beginReview(id) else { return }
        Task {
            let outcome: ProposalQueue.Outcome = switch await review(proposal) {
            case .done: .done
            case .failed: .failed
            case .declined(let reply): .declined(reply: reply)
            case .undecided: .undecided
            }
            proposals.endReview(id, outcome)
        }
    }

    /// Serves, or stops, as the switch says. With settings of a newer Open Orbital nothing is served (nothing could be added).
    func follow() {
        let on = settings.assistantsEnabled && !SettingsFormat.isReadOnly(settings)
        guard on else {
            if model.state != .off { server.stop(); proposals.dropWaiting(); watch.close(); menus.close(); model.state = .off }
            return
        }
        guard model.state != .serving else { return }
        proposals.open()
        watch.open()
        menus.open()
        do { try server.start(); model.state = .serving }
        catch BridgeServer.StartProblem.servedElsewhere { model.state = .servedElsewhere }
        catch { NSLog("[OpenOrbital] assistants: %@", "\(error)"); AppLog.log(.error, "assistants: \(error)"); model.state = .failed }
    }

    /// The app quits: no socket is left behind.
    func stop() { server.stop(); watch.close(); menus.close(); model.state = .off }
}

/// Who may connect, worked out once.
private final class HelperPolicy: @unchecked Sendable {
    private let lock = NSLock()
    private var known: PeerPolicy?
    var value: PeerPolicy {
        lock.lock(); defer { lock.unlock() }
        if let known { return known }
        let made = PeerCheck.policyForHelpers(own: PeerCheck.ownIdentity())
        known = made
        return made
    }
}
