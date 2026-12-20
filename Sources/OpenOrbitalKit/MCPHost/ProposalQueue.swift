import Foundation
import OpenOrbitalBridge

// Proposals of AI assistants (docs/history/DESIGN-mcp.md 3.13–3.15): kept in memory only, shown as a line in the app's menu, and
// decided by the user on the review sheet. Nothing here adds a recipe, changes a screen or opens a window: the queue
// holds what was sent, limits how much can wait, and tells the assistant what the user decided.

/// One proposal. What it holds passed the validators; the recipe's exact bytes are what would be approved.
public struct Proposal: Sendable, Identifiable {
    public enum Content: Sendable {
        case recipe(ValidatedRecipe, bytes: Data)
        case layout(ValidatedLayout, device: String, scope: LayoutScope)
        /// A version 2 screen file: every screen of one app.
        case screens(ValidatedScreenSet, device: String)
    }

    /// `p-` and 64 random bits in hex.
    public let id: String
    public let content: Content
    /// The name the assistant gives itself, and its message: shown quoted, never as the app's words.
    public let client: String
    public let message: String
    let connection: UInt64
    let made: TimeInterval

    public var subject: ReviewSubject {
        switch content {
        case .recipe(let recipe, _): .recipe(recipe)
        case .layout(let layout, let device, let scope): .layout(layout, device: device, scope: scope)
        case .screens(let set, let device): .screens(set, device: device)
        }
    }

    public var source: ReviewSource { .proposal(id: id, client: client, message: message) }
    var key: DeclineMemory.Key { DeclineMemory.Key(subject)! }
}

public final class ProposalQueue: @unchecked Sendable {
    /// What became of a proposal (`get_proposal_status`).
    public enum State: String, Sendable {
        case waiting, installed, replaced, declined, expired, superseded, failed
    }

    /// How the review ended.
    public enum Outcome: Sendable {
        /// Approved and done: a recipe added, or a screen replaced.
        case done
        /// Approved, but it could not be done.
        case failed
        case declined(reply: String?)
        /// The sheet closed without a decision: it waits again.
        case undecided
    }

    public static let maxWaitingPerConnection = 3
    public static let maxWaiting = 5
    /// For the whole app, not per connection: an assistant that connects again gets no new allowance.
    static let perHour = [RateLimiter.Window(seconds: 3600, calls: 20)]
    static let lifetime: TimeInterval = 24 * 3600
    /// Decided proposals remembered for a later question.
    static let maxDecided = 50

    private struct Entry {
        var proposal: Proposal
        var state = State.waiting
        var inReview = false
        var reply: String?
        var decided: TimeInterval = 0
        var asked: TimeInterval = -.infinity
    }

    private let clock: @Sendable () -> TimeInterval
    private let random: @Sendable () -> UInt64
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    /// In the order they came.
    private var order: [String] = []
    private var declines = DeclineMemory()
    private var hourly = RateLimiter(every: ProposalQueue.perHour, each: [:])
    private var waiters: [UInt64: (id: String, done: CheckedContinuation<Void, Never>)] = [:]
    private var lastWaiter: UInt64 = 0
    private var listener: (@Sendable () -> Void)?
    /// The switch is on. Only then is anything queued.
    private var isOpen = false

    public convenience init() {
        self.init(clock: { ProcessInfo.processInfo.systemUptime }, random: { .random(in: .min ... .max) })
    }

    init(clock: @escaping @Sendable () -> TimeInterval, random: @escaping @Sendable () -> UInt64 = { .random(in: .min ... .max) }) {
        self.clock = clock; self.random = random
    }

    /// Called (on any thread) after the waiting proposals changed: the app redraws its menu's dot.
    public func onChange(_ body: @escaping @Sendable () -> Void) { lock.withLock { listener = body } }

    // MARK: Proposing

    /// The switch went on (before the server starts).
    public func open() { lock.withLock { isOpen = true } }

    /// Puts a checked proposal in the queue, when the switch is on and the request came since (`isServed`): the two are asked
    /// under the lock `dropWaiting` takes, so nothing slips in behind it. A waiting one for the same recipe, or the same screen, gives way to it.
    func add(_ content: Proposal.Content, client: String, message: String, connection: UInt64, isServed: () -> Bool) -> Result<Proposal, BridgeError> {
        let result: Result<Proposal, BridgeError> = lock.withLock {
            guard isOpen, isServed() else { return .failure(BridgeError("assistantsOff")) }
            let now = clock()
            expire(now)
            let id = String(format: "p-%016llx", random())
            let proposal = Proposal(id: id, content: content, client: client, message: message, connection: connection, made: now)
            declines.forget(endedBy: now)
            if let wait = declines.blocked(proposal.key, at: now) { return .failure(BridgeError("declinedRecently", ["seconds": .int(Int(wait.rounded(.up)))])) }
            let waiting = entries.values.filter { $0.state == .waiting }
            let same = waiting.first { $0.proposal.key == proposal.key }
            if same?.inReview == true { return .failure(BridgeError("inReview")) }
            let others = waiting.filter { $0.proposal.id != same?.proposal.id }
            guard others.count < Self.maxWaiting, others.filter({ $0.proposal.connection == connection }).count < Self.maxWaitingPerConnection else {
                return .failure(BridgeError("tooManyProposals"))
            }
            if let seconds = hourly.admit("", now: now) { return .failure(BridgeError("rateLimited", ["seconds": .int(seconds)])) }
            if let same { settle(same.proposal.id, .superseded, at: now) }
            entries[id] = Entry(proposal: proposal)
            order.append(id)
            return .success(proposal)
        }
        told()
        return result
    }

    // MARK: The app's side

    /// What waits for the user, oldest first.
    public var waiting: [Proposal] {
        lock.withLock {
            expire(clock())
            return order.compactMap { entries[$0] }.filter { $0.state == .waiting }.map(\.proposal)
        }
    }

    /// The user opened it: nothing replaces or ends it until `endReview`. Nil when it no longer waits, or is open already.
    public func beginReview(_ id: String) -> Proposal? {
        lock.withLock {
            expire(clock())
            guard let entry = entries[id], entry.state == .waiting, !entry.inReview else { return nil }
            entries[id]?.inReview = true
            return entry.proposal
        }
    }

    public func endReview(_ id: String, _ outcome: Outcome) {
        lock.withLock {
            guard let entry = entries[id], entry.inReview else { return }
            entries[id]?.inReview = false
            let now = clock()
            switch outcome {
            case .done: if case .recipe = entry.proposal.content { settle(id, .installed, at: now) } else { settle(id, .replaced, at: now) }
            case .failed: settle(id, .failed, at: now)
            case .declined(let reply):
                entries[id]?.reply = reply
                declines.declined(entry.proposal.key, at: now)
                settle(id, .declined, at: now)
            case .undecided: break
            }
        }
        told()
    }

    /// The switch went off: what waits is dropped (a sheet on screen stays, for the user to answer). Declines are kept.
    public func dropWaiting() {
        lock.withLock {
            let now = clock()
            isOpen = false
            for id in order where entries[id]?.state == .waiting && entries[id]?.inReview == false { settle(id, .expired, at: now) }
        }
        told()
    }

    // MARK: The assistant's side

    /// The state now, or after at most `waitMs` when it still waits.
    func status(_ id: String, waitMs: Int) async -> Result<JSONValue, BridgeError> {
        let first: Result<State, BridgeError> = lock.withLock {
            let now = clock()
            expire(now)
            guard let entry = entries[id] else { return .failure(BridgeError("unknownProposal")) }
            guard now - entry.asked >= 1 else { return .failure(BridgeError("rateLimited", ["seconds": 1])) }
            entries[id]?.asked = now
            return .success(entry.state)
        }
        switch first {
        case .failure(let error): return .failure(error)
        case .success(.waiting) where waitMs > 0: await decided(id, within: waitMs)
        case .success: break
        }
        return lock.withLock {
            guard let entry = entries[id] else { return .failure(BridgeError("unknownProposal")) }
            var answer: JSONObject = ["proposalId": .string(id), "state": .string(entry.state.rawValue)]
            if case .recipe(let recipe, _) = entry.proposal.content { answer["id"] = .string(recipe.id) }
            if let reply = entry.reply { answer["reply"] = ["fromUser": .string(UntrustedText.clean(reply, limit: ReviewReply.limit).text)] }
            return .success(.object(answer))
        }
    }

    /// Returns when the proposal no longer waits, the time is up, or the assistant went away.
    private func decided(_ id: String, within waitMs: Int) async {
        let number = lock.withLock { () -> UInt64 in lastWaiter += 1; return lastWaiter }
        await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                let now = lock.withLock { () -> Bool in
                    guard entries[id]?.state == .waiting, !Task.isCancelled else { return true }
                    waiters[number] = (id, done)
                    return false
                }
                if now { done.resume(); return }
                // Only now there is something to wake.
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(waitMs) * 1_000_000)
                    self?.wake(number)
                }
            }
        } onCancel: { wake(number) }
    }

    private func wake(_ number: UInt64) { lock.withLock { waiters.removeValue(forKey: number) }?.done.resume() }

    /// Assistants waiting for an answer now (tests).
    var waiterCount: Int { lock.withLock { waiters.count } }

    // MARK: With the lock held

    private func expire(_ now: TimeInterval) {
        for id in order where entries[id]?.state == .waiting && entries[id]?.inReview == false && now - entries[id]!.proposal.made >= Self.lifetime {
            settle(id, .expired, at: now)
        }
        order.removeAll { id in
            guard let entry = entries[id], entry.state != .waiting, now - entry.decided >= Self.lifetime else { return false }
            entries[id] = nil
            return true
        }
    }

    private func settle(_ id: String, _ state: State, at now: TimeInterval) {
        entries[id]?.state = state
        entries[id]?.decided = now
        for (number, waiter) in waiters where waiter.id == id { waiters[number] = nil; waiter.done.resume() }
        let decided = order.filter { entries[$0]?.state != .waiting }
        for old in decided.prefix(max(0, decided.count - Self.maxDecided)) { entries[old] = nil; order.removeAll { $0 == old } }
    }

    private func told() { lock.withLock { listener }?() }
}

// MARK: - The operations

extension HostServices {
    static let messageLimit = 280

    private func message(_ args: JSONObject) -> String? {
        guard let text = args["message"]?.stringValue, text.unicodeScalars.count <= Self.messageLimit else { return nil }
        return UntrustedText.clean(text, limit: Self.messageLimit).text
    }

    /// Nothing can be added while the settings are a newer version's, or without a folder for recipes.
    private var cannotAdd: BridgeError? { approvals == nil || SettingsFormat.isReadOnly(settings) ? BridgeError("cannotAdd") : nil }

    func proposeRecipe(_ call: MCPCall) -> Answer {
        if let cannotAdd { return .failure(cannotAdd) }
        guard let recipe = call.args["recipe"], recipe.objectValue != nil else { return Self.bad("recipe") }
        guard let message = message(call.args) else { return Self.bad("message") }
        let checked: ValidatedRecipe, bytes: Data
        switch readRecipe(recipe) {
        case .failure(let error): return .failure(error)
        case .success(let found): (checked, bytes) = found
        }
        if checked.device != nil, !RecipeInbox.acceptsDeviceRecipes { return .failure(BridgeError("deviceRecipesLater")) }
        if let clash = clash(checked) { return .failure(BridgeError("clash", clash.objectValue ?? [:])) }
        let approved = approvals?.approvedRecipe(checked.id)
        if let approved, approved.recipe.header.kind != checked.recipe.header.kind { return .failure(BridgeError("otherKind")) }
        if approved != nil, settings.recipesApproved[checked.id]?.sha256 == RecipeHash.sha256(bytes) { return .failure(BridgeError("alreadyAdded")) }
        return proposals.add(.recipe(checked, bytes: bytes), client: call.client.name, message: message, connection: call.connection, isServed: call.isServed).map { proposal in
            var answer: JSONObject = ["proposalId": .string(proposal.id), "state": "waiting", "isUpdate": .bool(approved != nil)]
            if let prefix = takenPrefix(checked) { answer["takesIconPrefix"] = .string(prefix) }
            return .object(answer)
        }
    }

    func proposeLayout(_ call: MCPCall) -> Answer {
        if let cannotAdd { return .failure(cannotAdd) }
        guard let key = call.args["device"]?.stringValue else { return Self.bad("device") }
        if case .failure(let error) = screenDevice(key) { return .failure(error) }
        guard let scope = Self.scope(call.args["app"]?.stringValue) else { return Self.bad("app") }
        guard var file = call.args["layout"]?.objectValue else { return Self.bad("layout") }
        guard let message = message(call.args) else { return Self.bad("message") }
        // The review works out what the keys can do from the app the file names (a keystroke to the app in front is risky in
        // Terminal), so the file must name the app whose screen it replaces: left out, it is filled in; another is refused.
        if file["app"] == nil || file["app"] == .null { file["app"] = scope.app.map { .string($0) } }
        guard file["app"]?.stringValue == scope.app else { return .failure(BridgeError("appMismatch")) }
        guard !KeptLinks.isMisplaced(in: .object(file)) else { return .failure(BridgeError("misplacedKeptLink")) }
        // Checked as it was sent, so an answer can quote only the assistant's own words; then the user's own links go back
        // into its actions. Whatever they are, the answer is the same.
        switch readLayout(.object(file), device: key) {
        case .failure(let error): return .failure(error)
        case .success(.one(var checked)):
            guard let whole = links.restored(checked.file) else { return .failure(BridgeError("unknownKeptLink")) }
            checked.file = whole
            let target = checked.file.context.flatMap { context in scope.app.map { LayoutScope.appContext($0, context: context) } } ?? scope
            return proposals.add(.layout(LayoutValidator.judged(checked, for: target), device: key, scope: target), client: call.client.name, message: message, connection: call.connection, isServed: call.isServed).map { proposal in
                ["proposalId": .string(proposal.id), "state": "waiting", "unavailable": .array(checked.unavailable.prefix(64).map { Self.unavailable($0) })]
            }
        case .success(.set(let checked)):
            // Version 2: every screen and the library with the user's own links put back, then judged again.
            var screens: [LayoutFile] = []
            for screen in checked.file.screens {
                guard let whole = links.restored(screen) else { return .failure(BridgeError("unknownKeptLink")) }
                screens.append(whole)
            }
            let shelf = LayoutFile(name: "", app: checked.file.app, device: key, blocks: [], keys: [:], builtBlocks: checked.file.builtBlocks)
            guard let library = links.restored(shelf) else { return .failure(BridgeError("unknownKeptLink")) }
            let set = checked.with(screens: screens, builtBlocks: library.builtBlocks)
            return proposals.add(.screens(set, device: key), client: call.client.name, message: message, connection: call.connection, isServed: call.isServed).map { proposal in
                ["proposalId": .string(proposal.id), "state": "waiting", "unavailable": .array(set.unavailable.prefix(64).map { Self.unavailable($0) })]
            }
        }
    }

    func proposalStatus(_ call: MCPCall) async -> Answer {
        guard let id = call.args["proposalId"]?.stringValue else { return Self.bad("proposalId") }
        return await proposals.status(id, waitMs: call.waitMs)
    }
}
