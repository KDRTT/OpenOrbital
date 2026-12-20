import Foundation
import OpenOrbitalBridge

// The app's side of the MCP bridge (docs/history/DESIGN-mcp.md 1.2, 1.3 and 3.0): one Unix socket, only while the switch is on, for
// the app's own signed helper, and a closed list of operations that read or put something in front of the user. It knows
// no device, no setting and no window: `MCPHostServices` answers, and a test gives it fake ones.

/// One request of a helper, already checked: the operation exists and is built, and the limits allow it.
public struct MCPCall: Sendable {
    public var op: BridgeOp
    public var args: JSONObject
    /// How long the answer may be held back.
    public var waitMs: Int
    public var client: BridgeClientInfo
    /// The connection it came over (a number that is never used again).
    public var connection: UInt64
    /// False once the server was stopped after this request came (also when it runs again).
    public var isServed: @Sendable () -> Bool = { true }

    public init(op: BridgeOp, args: JSONObject = JSONObject(), waitMs: Int = 0, client: BridgeClientInfo = .init(name: "", version: ""), connection: UInt64 = 0) {
        self.op = op; self.args = args; self.waitMs = waitMs; self.client = client; self.connection = connection
    }
}

/// What answers the operations. Never runs on the main thread unless it goes there itself.
public protocol MCPHostServices: Sendable {
    func answer(_ call: MCPCall) async -> Result<JSONValue, BridgeError>
}

public final class BridgeServer: @unchecked Sendable {
    public enum StartProblem: Error, Hashable, Sendable {
        /// Another copy of the app serves the helper.
        case servedElsewhere
        case failed(SocketPlace.Problem)
    }

    /// The limits per operation and connection (design 3.2–3.15). Operations without a line have only the helper's own.
    static let opLimits: [String: [RateLimiter.Window]] = {
        let two = [RateLimiter.Window(seconds: 1, calls: 2)]
        return [BridgeOp.devicesList.rawValue: two, BridgeOp.devicesDescribe.rawValue: two, BridgeOp.appsList.rawValue: two,
                BridgeOp.layoutGet.rawValue: two, BridgeOp.recipeCheck.rawValue: two,
                BridgeOp.previewRender.rawValue: [.init(seconds: 1, calls: 1), .init(seconds: 600, calls: 60)],
                BridgeOp.proposeRecipe.rawValue: two, BridgeOp.proposeLayout.rawValue: two]
    }()
    static let everyOp = [RateLimiter.Window(seconds: 1, calls: 20), RateLimiter.Window(seconds: 60, calls: 600)]

    private let build: BridgeBuild
    private let services: MCPHostServices
    private let clock: @Sendable () -> Double
    private let called: @Sendable (BridgeOp, BridgeClientInfo) -> Void
    private let log: @Sendable (String) -> Void
    private let listener: LocalSocketListener?
    private let delay: LocalSocketConnection.Delay
    private let lock = NSLock()
    /// Counts the stops.
    private var stops = 0
    private var stopCount: Int { lock.withLock { stops } }
    private let timers = DispatchQueue(label: "com.kdrtt.openorbital.assistants.idle", qos: .utility)
    /// A helper that asks nothing for this long is let go, so assistants that are open but idle do not keep a fifth one out.
    /// The helper connects again by itself with the next call.
    static let idle: TimeInterval = 60

    /// - Parameters:
    ///   - place: where the socket goes (the first of `MCPPaths.socketCandidates()`); nil: it cannot be served.
    ///   - allows: whether the peer is the app's own helper (`PeerCheck`); called off the main thread.
    ///   - called: after each admitted call, for the activity list.
    public init(place: SocketPlace?, build: BridgeBuild, services: MCPHostServices,
                clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
                delay: @escaping LocalSocketConnection.Delay = LocalSocketConnection.realDelay,
                called: @escaping @Sendable (BridgeOp, BridgeClientInfo) -> Void = { _, _ in },
                log: @escaping @Sendable (String) -> Void = { _ in },
                allows: @escaping @Sendable (PeerCredentials) -> Bool) {
        self.build = build; self.services = services; self.clock = clock; self.called = called; self.log = log; self.delay = delay
        nonisolated(unsafe) weak var weakSelf: BridgeServer?
        listener = place.map { place in
            LocalSocketListener(
                place: place,
                configuration: .init(limits: .init(maxLine: BridgeLimits.maxLine, maxUnsent: BridgeLimits.maxUnsent, firstLineWithin: BridgeLimits.helloWithin),
                                     maxConnections: BridgeLimits.maxConnections, busyLine: AppMessage.refused(.busy, app: build).line),
                delay: delay, log: { log("assistants: \($0)") },
                check: { allows($0) ? .accept : .refuse(line: AppMessage.refused(.notTrusted, app: build).line) },
                accepted: { weakSelf?.accepted($0) })
        }
        weakSelf = self
    }

    /// Makes the socket. Nothing when it is there already.
    public func start() throws {
        guard let listener else { throw StartProblem.failed(.pathTooLong) }
        do { try listener.start() } catch let problem as SocketPlace.Problem {
            throw problem == .inUse ? StartProblem.servedElsewhere : StartProblem.failed(problem)
        }
    }

    /// Closes every connection and removes the socket.
    public func stop() {
        lock.withLock { stops += 1 }         // at once: what still runs is not served any more
        listener?.stop()
        lock.withLock { stops += 1 }         // and what was accepted in between neither
    }
    public var isRunning: Bool { listener?.isRunning ?? false }

    private func accepted(_ connection: LocalSocketConnection) {
        let session = Session(connection, self)
        connection.start(onLine: { session.received($0) }, onClose: { _ in session.ended() })
    }

    /// One helper. Its methods run on the connection's queue, except `answered`.
    private final class Session: @unchecked Sendable {
        private let connection: LocalSocketConnection
        private let server: BridgeServer
        private var client: BridgeClientInfo?
        private var limiter = RateLimiter(every: BridgeServer.everyOp, each: BridgeServer.opLimits)
        private let lock = NSLock()
        private var running: [Int: Task<Void, Never>] = [:]
        private var over = false
        /// Counts requests and answers: an idle time that ends in another count is not one.
        private var activity = 0
        /// The idle time ended: no request is taken any more. Decided under the lock that admits requests, so a request is
        /// either run and answered, or never run; the helper is told (`leaving`) and may ask again elsewhere.
        private var leaving = false
        private let stops: Int

        init(_ connection: LocalSocketConnection, _ server: BridgeServer) {
            self.connection = connection; self.server = server; stops = server.stopCount
        }

        func received(_ line: Data) {
            switch HelperMessage(line: line) {
            case nil:
                server.log("assistants: a line that is no message: closed")
                connection.close()
            case .hello(let versions, _, let info)?:
                guard client == nil else { connection.close(); return }
                guard let version = versions.filter(BridgeLimits.accepted.contains).max() else {
                    connection.finish(AppMessage.refused(.bridgeVersion, app: server.build).line)
                    return
                }
                client = info
                connection.send(AppMessage.welcome(version: version, app: server.build).line)
                restarted()
            case .request(let id, let op, let args, let waitMs)?:
                guard let client else { connection.close(); return }
                request(id, op, args, waitMs, client)
            }
        }

        private func request(_ id: Int, _ name: String, _ args: JSONObject, _ waitMs: Int, _ client: BridgeClientInfo) {
            func no(_ error: BridgeError) { connection.send(AppMessage.answer(id: id, .failure(error)).line) }
            guard let op = BridgeOp(rawValue: name) else { no(BridgeError("unknownOperation")); return }
            if let seconds = limiter.admit(op.rawValue, now: server.clock()) { no(BridgeError("rateLimited", ["seconds": .int(seconds)])); return }
            var call = MCPCall(op: op, args: args, waitMs: waitMs, client: client, connection: connection.id)
            call.isServed = { [server, stops] in server.stopCount == stops }
            lock.lock()
            guard !leaving else { lock.unlock(); return }
            guard running[id] == nil else { lock.unlock(); connection.close(); return }     // a number used twice
            guard running.count < BridgeLimits.maxInFlight else { lock.unlock(); no(BridgeError("tooManyRequests")); return }
            let services = server.services, admitted = call
            running[id] = Task.detached { [self] in
                let result = op.isBuilt ? await services.answer(admitted) : .failure(BridgeError("notYetAvailable"))
                answered(id, result)
            }
            activity += 1
            lock.unlock()
            server.called(op, client)
        }

        /// Something happened: the idle time starts over.
        private func restarted() {
            let count = lock.withLock { () -> Int in activity += 1; return activity }
            server.delay(BridgeServer.idle, server.timers) { [weak self] in
                guard let self else { return }
                let goes = self.lock.withLock { () -> Bool in
                    guard !self.leaving, self.activity == count, self.running.isEmpty else { return false }
                    self.leaving = true
                    return true
                }
                guard goes else { return }
                self.server.log("assistants: an idle helper is let go")
                self.connection.finish(AppMessage.leaving.line)
            }
        }

        private func answered(_ id: Int, _ result: Result<JSONValue, BridgeError>) {
            lock.lock()
            running[id] = nil
            activity += 1       // under this lock: an idle timer set earlier can't end the connection before the answer is sent
            let over = self.over
            lock.unlock()
            guard !over else { return }
            var line = AppMessage.answer(id: id, result).line
            if line.count > BridgeLimits.maxLine { line = AppMessage.answer(id: id, .failure(BridgeError("tooBig"))).line }
            connection.send(line)
            restarted()
        }

        /// The helper went away, or the switch went off: whatever waits for it stops waiting.
        func ended() {
            lock.lock()
            over = true
            let tasks = running.values
            running = [:]
            lock.unlock()
            for task in tasks { task.cancel() }
        }
    }
}
