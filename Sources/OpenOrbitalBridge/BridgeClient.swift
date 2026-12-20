import Foundation

/// The helper's side of the bridge: one connection to the app, made when a tool first needs it and again after it was
/// lost, and requests matched to answers by number (docs/history/DESIGN-mcp.md 1.2–1.4). The app is checked before a byte is sent
/// to it, so a process that made the socket first cannot feed the AI. `request` blocks its caller (a tool call's own
/// thread) and may be called from several threads.
public final class BridgeClient: @unchecked Sendable {
    /// Why there is no answer. The helper has no way to tell a closed app from a switched-off one (it looks at no running
    /// apps): both are `unreachable`.
    public enum Failure: Error, Hashable, Sendable {
        case unreachable
        case notTrusted
        /// The app was updated, or this helper is from another version: the AI client must start the helper again.
        case restartClient
        case busy
        /// The app did not answer in time.
        case timedOut
        /// The app's own no.
        case refused(BridgeError)
    }

    private let places: [SocketPlace]
    private let helper: BridgeBuild
    private let allows: @Sendable (PeerCredentials) -> Bool
    private let isStale: @Sendable () -> Bool
    /// How long the hello may take, and how long past a request's own wait an answer may take.
    private let patience: TimeInterval

    private let connecting = NSLock()
    private let lock = NSLock()
    private var session: Session?

    /// - Parameters:
    ///   - allows: whether the process that serves the socket is the app.
    ///   - isStale: true when the bundle on disk is another version than this process was started from.
    public init(places: [SocketPlace], helper: BridgeBuild, patience: TimeInterval = 10, isStale: @escaping @Sendable () -> Bool = { false },
                allows: @escaping @Sendable (PeerCredentials) -> Bool) {
        self.places = places; self.helper = helper; self.patience = patience; self.isStale = isStale; self.allows = allows
    }

    /// Asks the app. `waitMs`: how long the app may hold the answer back (a long poll).
    public func request(_ op: BridgeOp, _ args: JSONObject = JSONObject(), waitMs: Int = 0, client: BridgeClientInfo) -> Result<JSONValue, Failure> {
        if isStale() { return .failure(.restartClient) }
        // The app lets an idle connection go (`BridgeServer.idle`) and says so. A request that crosses with that was never
        // run and is asked over a new connection. One that may have run (the connection just broke) is never repeated.
        for _ in 0..<5 {
            switch connected(client) {
            case .failure(let failure): return .failure(failure)
            case .success(let session):
                if let answer = session.request(op, args, waitMs: min(max(waitMs, 0), BridgeLimits.maxWaitMs), patience: patience) { return answer }
            }
        }
        return .failure(.unreachable)
    }

    /// The app's version, once connected.
    public var app: BridgeBuild? { lock.withLock { session }?.app }

    public func close() { lock.withLock { () -> Session? in defer { session = nil }; return session }?.close() }

    private func connected(_ client: BridgeClientInfo) -> Result<Session, Failure> {
        connecting.lock(); defer { connecting.unlock() }
        if let open = lock.withLock({ session }), open.isOpen { return .success(open) }
        var failure = Failure.unreachable
        for place in places {
            guard let descriptor = try? place.connect() else { continue }
            guard let credentials = PeerCredentials(socket: descriptor) else { Darwin.close(descriptor); continue }
            guard credentials.uid == getuid(), allows(credentials) else { Darwin.close(descriptor); failure = .notTrusted; continue }
            let made = Session(LocalSocketConnection(descriptor: descriptor, credentials: credentials,
                                                     limits: .init(maxLine: BridgeLimits.maxLine, maxUnsent: BridgeLimits.maxUnsent)))
            switch made.hello(helper, client, patience: patience) {
            case .success:
                lock.withLock { session = made }
                return .success(made)
            case .failure(let reason):
                made.close()
                return .failure(reason)
            }
        }
        return .failure(failure)
    }

    /// One connection and what waits on it.
    private final class Session: @unchecked Sendable {
        private let connection: LocalSocketConnection
        private let condition = NSCondition()
        private var greeting: Result<BridgeBuild, Failure>?
        private var answers: [Int: Result<JSONValue, BridgeError>] = [:]
        private var waiting: Set<Int> = []
        private var lastID = 0
        private var closed = false
        /// The app said it leaves: what is not answered was not run.
        private var leaving = false

        init(_ connection: LocalSocketConnection) { self.connection = connection }

        var isOpen: Bool { condition.lock(); defer { condition.unlock() }; return !closed && !leaving }
        var app: BridgeBuild? { condition.lock(); defer { condition.unlock() }; return try? greeting?.get() }
        func close() { connection.close() }

        func hello(_ helper: BridgeBuild, _ client: BridgeClientInfo, patience: TimeInterval) -> Result<BridgeBuild, Failure> {
            connection.start(onLine: { [weak self] in self?.received($0) }, onClose: { [weak self] _ in self?.ended() })
            connection.send(HelperMessage.hello(versions: [BridgeLimits.version], helper: helper, client: client).line)
            let deadline = Date().addingTimeInterval(patience)
            condition.lock(); defer { condition.unlock() }
            while greeting == nil, !closed { if !condition.wait(until: deadline) { return .failure(.timedOut) } }
            return greeting ?? .failure(.unreachable)
        }

        /// Nil when the app certainly did not run it.
        func request(_ op: BridgeOp, _ args: JSONObject, waitMs: Int, patience: TimeInterval) -> Result<JSONValue, Failure>? {
            condition.lock()
            lastID += 1
            let id = lastID
            waiting.insert(id)
            condition.unlock()
            let line = HelperMessage.request(id: id, op: op.rawValue, args: args, waitMs: waitMs).line
            guard line.count <= BridgeLimits.maxLine else { forget(id); return .failure(.refused(BridgeError("tooBig"))) }
            guard connection.send(line) else { forget(id); return nil }      // closed already: nothing was sent
            let deadline = Date().addingTimeInterval(Double(waitMs) / 1000 + patience)
            condition.lock(); defer { condition.unlock() }
            while answers[id] == nil, !closed, !leaving {
                if !condition.wait(until: deadline) { waiting.remove(id); return .failure(.timedOut) }
            }
            waiting.remove(id)
            guard let answer = answers.removeValue(forKey: id) else { return leaving ? nil : .failure(.unreachable) }
            return answer.mapError { .refused($0) }
        }

        private func forget(_ id: Int) { condition.lock(); waiting.remove(id); condition.unlock() }

        private func received(_ line: Data) {
            guard let message = AppMessage(line: line) else { connection.close(); return }
            condition.lock(); defer { condition.broadcast(); condition.unlock() }
            switch message {
            case .welcome(let version, let app):
                guard greeting == nil else { return }
                greeting = version == BridgeLimits.version ? .success(app) : .failure(.restartClient)
            case .refused(let reason, _):
                guard greeting == nil else { return }
                greeting = .failure(reason == .busy ? .busy : reason == .notTrusted ? .notTrusted : .restartClient)
            case .leaving: leaving = true
            case .answer(let id, let result):
                if waiting.contains(id) { answers[id] = result }     // an answer nobody waits for any more is dropped
            }
        }

        private func ended() {
            condition.lock(); closed = true; condition.broadcast(); condition.unlock()
        }
    }
}
