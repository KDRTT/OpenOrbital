import Foundation

/// Serves one Unix socket in the user's folder (docs/history/DESIGN-mcp.md 1.2; built once, for the MCP helper and for stage F's
/// motion stream): the folder 0700 and the socket 0600, the peer's user and code checked before a byte is read from it or
/// sent to it, a limited number of connections, and the limits of `LocalSocketConnection` on each. What the lines mean is
/// the caller's: the MCP bridge asks for the signed helper, the motion stream looks up which app connected.
///
/// The check is slow (it reads code signatures), so it runs on its own queue; a connection that is being checked counts
/// toward the limit. Nothing here runs on the main thread. Every method may be called from anywhere, also from the
/// callbacks (`check`, `accepted`, `log`).
public final class LocalSocketListener: @unchecked Sendable {
    /// What the caller's check says about a peer of the same user.
    public enum Verdict: Sendable {
        case accept
        /// Closed, after this line when there is one.
        case refuse(line: Data?)
    }

    public struct Configuration: Sendable {
        public var limits: LocalSocketConnection.Limits
        /// The most connections at once, those still being checked included.
        public var maxConnections: Int
        /// Sent to a connection over `maxConnections`, which is then closed.
        public var busyLine: Data?

        public init(limits: LocalSocketConnection.Limits, maxConnections: Int, busyLine: Data? = nil) {
            self.limits = limits; self.maxConnections = maxConnections; self.busyLine = busyLine
        }
    }

    /// What happened, for a log. Holds no text from the peer.
    public enum Event: Hashable, Sendable {
        case accepted(pid: pid_t)
        case refusedOtherUser
        /// It closed before the kernel could say who it is.
        case peerGone
        case refused(pid: pid_t)
        case busy
        case acceptFailed(Int32)
    }

    public let place: SocketPlace
    private let configuration: Configuration
    private let check: @Sendable (PeerCredentials) -> Verdict
    private let accepted: @Sendable (LocalSocketConnection) -> Void
    private let log: @Sendable (Event) -> Void
    private let delay: LocalSocketConnection.Delay
    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.listener", qos: .userInitiated)
    /// Marks `queue`, so that a call from one of its own callbacks runs at once instead of waiting for itself.
    private let onQueue = DispatchSpecificKey<Bool>()
    private let checking = DispatchQueue(label: "com.kdrtt.openorbital.listener.check", qos: .userInitiated)

    // On `queue` only.
    private var source: DispatchSourceRead?
    private var file: SocketPlace.FileID?
    /// Held while serving: what tells other copies that the socket is alive.
    private var lock: Int32?
    private var connections: [UInt64: Entry] = [:]
    private var beingChecked = 0
    /// Counts the starts, so a check that ends after a stop (or a new start) admits nobody.
    private var generation = 0

    private struct Entry { weak var connection: LocalSocketConnection? }

    /// - Parameters:
    ///   - check: whether this peer (already the same user) may connect; runs off the main thread.
    ///   - accepted: a checked connection. The caller calls `start` on it at once.
    public init(place: SocketPlace, configuration: Configuration, delay: @escaping LocalSocketConnection.Delay = LocalSocketConnection.realDelay,
                log: @escaping @Sendable (Event) -> Void = { _ in }, check: @escaping @Sendable (PeerCredentials) -> Verdict,
                accepted: @escaping @Sendable (LocalSocketConnection) -> Void) {
        self.place = place; self.configuration = configuration; self.delay = delay; self.log = log
        self.check = check; self.accepted = accepted
        queue.setSpecific(key: onQueue, value: true)
    }

    private func sync<T>(_ body: () throws -> T) rethrows -> T {
        try DispatchQueue.getSpecific(key: onQueue) == true ? body() : queue.sync(execute: body)
    }

    deinit { stopOnQueue() }

    /// Makes the folder and the socket and starts to accept. Throws `SocketPlace.Problem`; `inUse` when another process
    /// serves it. Nothing when it runs already.
    public func start() throws {
        try sync {
            guard source == nil else { return }
            let (descriptor, file, lock) = try place.listen()
            self.file = file
            self.lock = lock
            generation += 1
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptWaiting(descriptor) }
            source.setCancelHandler { Darwin.close(descriptor) }
            self.source = source
            source.activate()
        }
    }

    /// Stops accepting, removes the socket file and closes every connection. Done when it returns, except that each
    /// connection reports its close on its own queue.
    public func stop() { sync { stopOnQueue() } }

    private func stopOnQueue() {
        guard let source else { return }
        generation += 1
        if let file { place.remove(file) }
        file = nil
        if let lock { SocketPlace.unlock(lock) }       // only after the file is gone: the next one finds a clean place
        lock = nil
        source.cancel()
        self.source = nil
        for entry in connections.values { entry.connection?.close() }
        connections = [:]
    }

    public var isRunning: Bool { sync { source != nil } }
    /// Connections open now.
    public var connectionCount: Int { sync { connections.values.filter { $0.connection.map { !$0.hasClosed } ?? false }.count } }

    // MARK: On the queue

    private func acceptWaiting(_ descriptor: Int32) {
        // `log` and `accepted` may stop the listener (or start it anew) in between.
        let round = generation
        while round == generation, source != nil {
            let peer = accept(descriptor, nil, nil)
            if peer < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                if errno != EAGAIN {
                    // Out of descriptors, for instance: the source would fire at once again, so it rests a second.
                    log(.acceptFailed(errno))
                    guard let source else { return }
                    source.suspend()
                    queue.asyncAfter(deadline: .now() + 1) { source.resume() }
                }
                return
            }
            admit(peer)
        }
    }

    private func admit(_ descriptor: Int32) {
        guard SocketPlace.prepare(descriptor), let credentials = PeerCredentials(socket: descriptor) else {
            Darwin.close(descriptor)
            log(.peerGone)
            return
        }
        guard credentials.uid == getuid() else {
            Darwin.close(descriptor)
            log(.refusedOtherUser)
            return
        }
        connections = connections.filter { $0.value.connection.map { !$0.hasClosed } ?? false }
        guard connections.count + beingChecked < configuration.maxConnections else {
            refuse(descriptor, configuration.busyLine)
            log(.busy)
            return
        }
        beingChecked += 1
        let round = generation
        checking.async { [weak self, check] in
            let verdict = check(credentials)
            guard let self else { Darwin.close(descriptor); return }
            self.queue.async { self.checked(descriptor, credentials, verdict, round) }
        }
    }

    private func checked(_ descriptor: Int32, _ credentials: PeerCredentials, _ verdict: Verdict, _ round: Int) {
        beingChecked -= 1
        guard round == generation, source != nil else { Darwin.close(descriptor); return }
        switch verdict {
        case .refuse(let line):
            refuse(descriptor, line)
            log(.refused(pid: credentials.pid))
        case .accept:
            let connection = LocalSocketConnection(descriptor: descriptor, credentials: credentials, limits: configuration.limits, needsPeer: true, delay: delay)
            connections[connection.id] = Entry(connection: connection)
            log(.accepted(pid: credentials.pid))
            guard round == generation else { return }
            accepted(connection)
        }
    }

    /// One try to write the line (a fresh socket has room for it), then closed.
    private func refuse(_ descriptor: Int32, _ line: Data?) {
        if let line { _ = (line + [0x0A]).withUnsafeBytes { write(descriptor, $0.baseAddress!, $0.count) } }
        Darwin.close(descriptor)
    }
}
