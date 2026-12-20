import Foundation
import OpenOrbitalBridge

// `read_app_menus` (docs/history/DESIGN-mcp.md 3.6, stage E7): the assistant asks to read one app's menu shortcuts; the request waits
// here and as a line in the app's menu. The user clicks the line, sees the app's name, what will be sent and then the exact
// list, and sends it or not. Consent is per app and per request: nothing is remembered as allowed. This desk reads nothing
// itself; the window's model hands it the list the user saw.

/// What an assistant asked; its name is shown quoted.
public struct MenuRequest: Sendable, Equatable, Identifiable {
    /// `m-` and 64 random bits in hex.
    public let id: String
    public let bundleID: String
    /// The name the assistant gives itself, cleaned and cut.
    public let client: String
    let made: TimeInterval
}

public final class MenuDesk: @unchecked Sendable {
    /// A request nobody answers goes after this long, and an answer is kept as long.
    public static let lifetime: TimeInterval = 600
    public static let declineQuiet: TimeInterval = DeclineMemory.duration
    static let clientLimit = 60

    private enum State { case asked, sent(JSONValue), declined }
    private struct Entry { var request: MenuRequest; var state: State; var decided: TimeInterval = 0 }

    private let clock: @Sendable () -> TimeInterval
    private let random: @Sendable () -> UInt64
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var quiet: [String: TimeInterval] = [:]
    /// Requests that went, so a late call hears `requestExpired`.
    private var gone: [String] = []
    private var isOpen = false
    private let waiters = ChangeWaiters()
    private var listener: (@Sendable () -> Void)?

    public convenience init() {
        self.init(clock: { ProcessInfo.processInfo.systemUptime }, random: { .random(in: .min ... .max) })
    }

    init(clock: @escaping @Sendable () -> TimeInterval, random: @escaping @Sendable () -> UInt64 = { .random(in: .min ... .max) }) {
        self.clock = clock; self.random = random
    }

    // MARK: The app's side

    public func onChange(_ body: @escaping @Sendable () -> Void) { lock.withLock { listener = body } }
    public func open() { lock.withLock { isOpen = true } }

    /// The switch went off: what waits goes; answers already sent stay sent.
    public func close() {
        lock.withLock {
            isOpen = false
            for (id, entry) in entries { if case .asked = entry.state { entries[id] = nil; gone.append(id) } }
        }
        waiters.wakeAll()
        told()
    }

    /// The request that waits for the user, oldest first (one at a time).
    public var waiting: MenuRequest? {
        lock.withLock {
            expire(clock())
            return entries.values.first { if case .asked = $0.state { true } else { false } }?.request
        }
    }

    /// Send: the user saw exactly this list. False when the request no longer waits.
    @discardableResult
    public func send(_ id: String, list: MenuList, appName: String) -> Bool {
        let ok = lock.withLock { () -> Bool in
            expire(clock())
            guard let entry = entries[id], case .asked = entry.state else { return false }
            entries[id]?.state = .sent(MenuFilter.answer(list, app: entry.request.bundleID, name: appName))
            entries[id]?.decided = clock()
            return true
        }
        waiters.wakeAll(); told()
        return ok
    }

    /// Don't Send: this app is not asked about again for ten minutes.
    public func declined(_ id: String) {
        lock.withLock {
            guard let entry = entries[id], case .asked = entry.state else { return }
            entries[id]?.state = .declined
            entries[id]?.decided = clock()
            quiet[entry.request.bundleID.lowercased()] = clock() + Self.declineQuiet
        }
        waiters.wakeAll(); told()
    }

    // MARK: The assistant's side

    /// `read_app_menus`: a new request without `requestId`, else that one's state. `running`: the app runs now.
    func poll(_ args: JSONObject, client: String, running: Bool, waitMs: Int) async -> Result<JSONValue, BridgeError> {
        guard let app = args["app"]?.stringValue else { return .failure(BridgeError("badArguments", ["argument": "app"])) }
        let id: String
        if let given = args["requestId"]?.stringValue {
            id = given
            let known: BridgeError? = lock.withLock {
                expire(clock())
                guard let entry = entries[id] else { return BridgeError(gone.contains(id) ? "requestExpired" : "unknownRequest") }
                guard entry.request.bundleID == app else { return BridgeError("unknownRequest") }
                return nil
            }
            if let known { return .failure(known) }
        } else {
            guard running else { return .failure(BridgeError("appNotRunningTarget")) }
            let client = UntrustedText.clean(client, limit: Self.clientLimit).text
            let made: Result<String, BridgeError> = lock.withLock {
                let now = clock()
                expire(now)
                guard isOpen else { return .failure(BridgeError("assistantsOff")) }
                if let until = quiet[app.lowercased()], now < until {
                    return .failure(BridgeError("notAskedAgain", ["seconds": .int(Int((until - now).rounded(.up)))]))
                }
                if let open = entries.values.first(where: { if case .asked = $0.state { true } else { false } }) {
                    // The same assistant's same question gets the same request; any other waits until this one is answered: the
                    // window names one assistant, and only a call that gives that name gets what the user sends.
                    return open.request.bundleID == app && open.request.client == client ? .success(open.request.id) : .failure(BridgeError("requestOpen"))
                }
                let made = String(format: "m-%016llx", random())
                entries[made] = Entry(request: MenuRequest(id: made, bundleID: app, client: client, made: now), state: .asked)
                return .success(made)
            }
            switch made {
            case .failure(let error): return .failure(error)
            case .success(let made): id = made
            }
            told()
        }
        if waitMs > 0, lock.withLock({ isAsked(id) }) {
            await waiters.wait(ms: waitMs) { [weak self] in self?.lock.withLock { self?.isAsked(id) } ?? false }
        }
        return lock.withLock {
            expire(clock())
            guard let entry = entries[id] else { return .failure(BridgeError("requestExpired")) }
            switch entry.state {
            case .asked: return .success(["state": "waitingForUser", "requestId": .string(id)])
            case .sent(let answer): return .success(answer)
            case .declined: return .failure(BridgeError("declined"))
            }
        }
    }

    /// Requests that wait (`get_status`).
    var waitingCount: Int { waiting == nil ? 0 : 1 }
    var waiterCount: Int { waiters.count }

    // MARK: With the lock held

    private func isAsked(_ id: String) -> Bool { if case .asked = entries[id]?.state { true } else { false } }

    private func expire(_ now: TimeInterval) {
        for (id, entry) in entries {
            let since = { if case .asked = entry.state { entry.request.made } else { entry.decided } }()
            if now - since >= Self.lifetime { entries[id] = nil; gone.append(id) }
        }
        gone = Array(gone.suffix(32))
        quiet = quiet.filter { now < $0.value }
    }

    private func told() { lock.withLock { listener }?() }
}
