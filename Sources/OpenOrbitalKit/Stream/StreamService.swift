import Foundation
import OpenOrbitalBridge
import OpenOrbitalCore

/// The motion stream's socket: it exists while own screen mode runs, and opening it touches no device. Everything it decides
/// is `StreamHub`'s; this joins the hub to stage E's listener and to a timer.
@MainActor
public final class StreamService {
    /// The most connections at once, with those still being checked or waiting for the user.
    nonisolated static let maxConnections = 8
    public nonisolated static let socketName = "motion.sock"

    public let hub: StreamHub
    private let place: SocketPlace?
    private let read: @Sendable (PeerCredentials) -> StreamProgram?
    private let clock: @Sendable () -> TimeInterval
    private let delay: LocalSocketConnection.Delay
    private var listener: LocalSocketListener?
    private var timer: Timer?
    public var log: ((String) -> Void)?

    /// `~/Library/Application Support/OpenOrbital/motion.sock`, the path clients know; nil when the home folder's path is too
    /// long for a socket (the stream is then not served).
    public nonisolated static func userPlace(home: String? = MCPPaths.homeFolder()) -> SocketPlace? {
        home.map { SocketPlace(folder: URL(fileURLWithPath: $0).appendingPathComponent("Library/Application Support/OpenOrbital", isDirectory: true), name: socketName) }
            .flatMap { $0.fits ? $0 : nil }
    }

    /// `read` says which program is at the other end, off the main thread.
    public init(hub: StreamHub, place: SocketPlace?, clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                delay: @escaping LocalSocketConnection.Delay = LocalSocketConnection.realDelay,
                read: @escaping @Sendable (PeerCredentials) -> StreamProgram? = { StreamProgram.read($0) }) {
        self.hub = hub; self.place = place; self.clock = clock; self.delay = delay; self.read = read
        hub.onTicking = { [weak self] in self?.tick($0) }
    }

    public var isServing: Bool { listener?.isRunning ?? false }

    func start() {
        guard listener == nil else { return }
        guard let place else { log?("motion stream: the home folder's path is too long for a socket"); return }
        let programs = Programs(), read = read, clock = clock, hub = hub
        let listener = LocalSocketListener(
            place: place,
            configuration: .init(limits: .init(maxLine: StreamLimits.maxLine, maxUnsent: StreamLimits.maxUnsent, firstLineWithin: StreamLimits.helloTimeout,
                                                 sendBuffer: StreamLimits.sendBuffer),
                                 maxConnections: Self.maxConnections, busyLine: Data(StreamServerMessage.bye(.limit).line.utf8)),
            delay: delay,
            check: { peer in
                guard let program = read(peer) else { return .refuse(line: Data(StreamServerMessage.bye(.removed).line.utf8)) }
                programs.put(program, for: peer)
                return .accept
            },
            accepted: { connection in
                guard let program = programs.take(connection.credentials) else { connection.start(onLine: { _ in }); connection.close(); return }
                let client = StreamClient(id: connection.id, program: program, pipe: connection)
                @Sendable func onMain(_ body: @escaping @MainActor @Sendable (StreamHub) -> Void) {
                    DispatchQueue.main.async { MainActor.assumeIsolated { body(hub) } }
                }
                onMain { $0.add(client) }
                connection.start(onLine: { line in
                    for outcome in client.receive(line, now: clock()) {
                        onMain { hub in
                            hub.received(outcome, from: client.id)
                            // A client the hub no longer knows is still closed with its last line (once: `close`).
                            if case .close(let last) = outcome { client.close(last) }
                        }
                    }
                }, onClose: { _ in onMain { $0.gone(client.id) } })
            })
        do {
            try listener.start()
            self.listener = listener
        } catch { log?("motion stream: no socket (\(error))") }
    }

    /// Everybody hears it, then the socket goes.
    func stop() {
        hub.stop()
        listener?.stop()
        listener = nil
    }

    private func tick(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        let timer = Timer(timeInterval: 0.01, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.hub.tick() } }
        RunLoop.main.add(timer, forMode: .common)           // also while a menu or an alert is open: a rest must arrive
        self.timer = timer
    }

    /// What the check found, until the connection is there. One process can connect more than once at a time.
    private final class Programs: @unchecked Sendable {
        private let lock = NSLock()
        private var found: [(peer: PeerCredentials, program: StreamProgram)] = []
        func put(_ program: StreamProgram, for peer: PeerCredentials) {
            lock.withLock { found = Array((found + [(peer, program)]).suffix(2 * StreamService.maxConnections)) }
        }
        func take(_ peer: PeerCredentials) -> StreamProgram? {
            lock.withLock { found.firstIndex { $0.peer == peer }.map { found.remove(at: $0).program } }
        }
    }
}
