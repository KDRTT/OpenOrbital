import Foundation

/// One end of a Unix socket that carries lines, used by the app for each client and by the MCP helper for the app
/// (docs/history/DESIGN-mcp.md 1.2 and 1.3; stage F's motion stream uses the same class). It never waits on the other end: what
/// the peer does not read is kept up to `maxUnsent` bytes, then the connection closes. Every callback runs on the
/// connection's own serial queue; every method may be called from any thread.
public final class LocalSocketConnection: @unchecked Sendable {
    public struct Limits: Sendable {
        /// The longest line taken, without its newline. A longer one closes the connection.
        public var maxLine: Int
        /// The most bytes waiting because the peer does not read them. One more byte closes the connection.
        public var maxUnsent: Int
        /// The peer must send its first whole line within this time; nil: no limit.
        public var firstLineWithin: TimeInterval?
        /// The kernel's send buffer for this socket (`SO_SNDBUF`), in bytes; nil: macOS's own (about 8 kB). A sender of states
        /// keeps it small, so a peer that stops reading does not find seconds of old ones when it reads again.
        public var sendBuffer: Int?

        public init(maxLine: Int, maxUnsent: Int, firstLineWithin: TimeInterval? = nil, sendBuffer: Int? = nil) {
            self.maxLine = maxLine; self.maxUnsent = maxUnsent; self.firstLineWithin = firstLineWithin; self.sendBuffer = sendBuffer
        }
    }

    public enum CloseReason: Hashable, Sendable {
        /// The peer closed its end (or is gone).
        case peerClosed
        /// `close()` or `finish()` was called here.
        case closedHere
        case lineTooLong
        /// The peer does not read: `maxUnsent` was reached.
        case tooMuchUnsent
        /// No first line in time.
        case silent
        /// Another process holds the other end now (an `exec`, or the socket handed on): the one that was checked is gone.
        case peerChanged
        case failed(Int32)
    }

    /// Runs a block on a queue after a delay (tests run it by hand, so no test waits for a clock).
    public typealias Delay = @Sendable (TimeInterval, DispatchQueue, @escaping @Sendable () -> Void) -> Void
    public static let realDelay: Delay = { seconds, queue, body in queue.asyncAfter(deadline: .now() + seconds, execute: body) }

    /// How long `finish` waits for a peer that does not read the last lines.
    static let finishWithin: TimeInterval = 2

    /// A number no other connection of this process has or will have.
    public let id: UInt64
    /// What the kernel said about the peer when it connected.
    public let credentials: PeerCredentials
    public let limits: Limits
    /// True on the serving side: a line counts only while the checked peer is still there (see `isSamePeer`).
    private let needsPeer: Bool

    private let descriptor: Int32
    private let queue: DispatchQueue
    private let delay: Delay

    // On the queue only.
    private var framer: LineFramer
    private var onLine: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (CloseReason) -> Void)?
    private var gotLine = false
    /// The peer takes nothing any more; only what it sent is still read.
    private var broken = false
    private var reader: DispatchSourceRead?
    /// Exists only while something waits for room: a write source fires as long as there is room.
    private var writer: DispatchSourceWrite?
    /// Sources that have not let go of the descriptor yet; it is closed when the last one has.
    private var holds = 0

    // Under the lock.
    private let lock = NSLock()
    private var started = false
    private var outgoing = Data()
    /// How much of `outgoing` is written already.
    private var written = 0
    private var finishing = false
    /// Set by `close` and `finish` at once: no line is delivered after either, also not one of the same read.
    private var deaf = false
    private var closed = false
    private var drained: (@Sendable () -> Void)?

    private static let counter = NSLock()
    nonisolated(unsafe) private static var lastID: UInt64 = 0
    private static func nextID() -> UInt64 { counter.withLock { lastID += 1; return lastID } }

    /// Takes over a connected socket (it is closed with the connection). `needsPeer`: drop lines of a peer that is gone
    /// already (a server; a client still wants to read why it was refused).
    public init(descriptor: Int32, credentials: PeerCredentials, limits: Limits, needsPeer: Bool = false,
                delay: @escaping Delay = LocalSocketConnection.realDelay) {
        id = Self.nextID()
        self.needsPeer = needsPeer
        self.descriptor = descriptor; self.credentials = credentials; self.limits = limits; self.delay = delay
        _ = SocketPlace.prepare(descriptor)
        if var size = limits.sendBuffer.map(Int32.init) {
            _ = setsockopt(descriptor, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        }
        queue = DispatchQueue(label: "com.kdrtt.openorbital.socket.\(id)", qos: .userInitiated)
        framer = LineFramer(maxLine: limits.maxLine)
    }

    /// Only a connection that was never started gets here with its descriptor open: a started one is kept alive by its
    /// read source until it closes.
    deinit { if !started { Darwin.close(descriptor) } }

    /// Starts reading, once. `onLine` gets each line without its newline; `onClose` is called once, last. A started
    /// connection lives until it closes, also when nobody holds it.
    public func start(onLine: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (CloseReason) -> Void = { _ in }) {
        let first = lock.withLock { () -> Bool in defer { started = true }; return !started }
        guard first else { return }
        queue.async { [self] in
            self.onLine = onLine; self.onClose = onClose
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { self.readable() }
            source.setCancelHandler { self.released() }
            reader = source
            holds += 1
            source.activate()
            if isClosed { cancelSources(); report(.closedHere); return }
            if let limit = limits.firstLineWithin {
                delay(limit, queue) { [weak self] in if let self, !self.gotLine { self.end(.silent) } }
            }
            flush()
        }
    }

    /// True once the connection is closed (or closing at once).
    public var hasClosed: Bool { isClosed }

    // MARK: Sending

    /// Bytes waiting because the peer has not read them yet. A sender of states (stage F's motion) sends only at 0, and
    /// asks `whenDrained` for the next chance, so a slow peer gets the newest state and never a backlog.
    public var unsentBytes: Int { lock.withLock { outgoing.count - written } }

    /// Calls `body` once, on the connection's queue, when nothing waits any more (at once when nothing waits now). Only
    /// the last body given counts; none is called after the close.
    public func whenDrained(_ body: @escaping @Sendable () -> Void) {
        lock.withLock { drained = body }
        queue.async { [self] in runDrained() }
    }

    /// Queues one line (the newline is added). False when the connection is closed or closing, or when the line would pass
    /// `maxUnsent`: the connection then closes with `tooMuchUnsent`. A line must not hold a newline.
    @discardableResult
    public func send(_ line: Data) -> Bool {
        let result: (taken: Bool, full: Bool) = lock.withLock {
            guard !closed, !finishing else { return (false, false) }
            guard outgoing.count - written + line.count + 1 <= limits.maxUnsent else { return (false, true) }
            outgoing.append(line)
            outgoing.append(0x0A)
            return (true, false)
        }
        if result.full { queue.async { [self] in end(.tooMuchUnsent) } }
        if result.taken { queue.async { [self] in flush() } }
        return result.taken
    }

    /// Sends what waits (and `last`, when given), then closes. From now on no line is delivered. A peer that does not read it is closed after
    /// `finishWithin` seconds.
    public func finish(_ last: Data? = nil) {
        if let last { send(last) }
        lock.withLock { finishing = true; deaf = true }
        queue.async { [self] in flush() }
        delay(Self.finishWithin, queue) { [weak self] in self?.end(.closedHere) }
    }

    /// Closes now; what waits is dropped, and no line is delivered from now on.
    public func close() {
        lock.withLock { deaf = true }
        queue.async { [self] in end(.closedHere) }
    }

    // MARK: On the queue

    /// Whether the process at the other end is still the one that was checked: the kernel's audit token changes when that
    /// process runs another program (`exec`) or another process uses the socket. Asked again for every line.
    ///
    /// What stays possible: a program connects, writes, and becomes the real helper before the listener first asks who it
    /// is. The helper then passes the check and those lines count as its own. That program could as well have started the
    /// helper and spoken through it, so it gains nothing (docs/history/DESIGN-mcp.md 1.2): the user's click is the boundary.
    private var isSamePeer: Bool {
        guard let now = PeerCredentials(socket: descriptor) else { return !needsPeer }
        return now == credentials
    }

    private func readable() {
        guard !isClosed else { return }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        let count = read(descriptor, &chunk, chunk.count)
        if count < 0 {
            if errno == EAGAIN || errno == EINTR { return }
            end(errno == ECONNRESET ? .peerClosed : .failed(errno))
            return
        }
        guard count > 0 else { end(.peerClosed); return }
        let whole = chunk.withUnsafeBufferPointer { buffer in
            framer.feed(UnsafeBufferPointer(rebasing: buffer[..<count])) { line in
                guard !lock.withLock({ closed || deaf }) else { return }
                guard isSamePeer else { end(.peerChanged); return }
                gotLine = true
                onLine?(line)
            }
        }
        if !whole { end(.lineTooLong) }
    }

    private var isClosed: Bool { lock.withLock { closed } }

    private func flush() {
        guard reader != nil, !broken else { return }
        while true {
            let (chunk, stop) = lock.withLock { (outgoing.subdata(in: written..<min(written + 64 * 1024, outgoing.count)), closed) }
            if stop { return }
            if chunk.isEmpty { break }
            let count = chunk.withUnsafeBytes { write(descriptor, $0.baseAddress!, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == ENOBUFS { waitForRoom(); return }
                guard errno == EPIPE || errno == ECONNRESET else { end(.failed(errno)); return }
                // The peer is gone, but what it sent last (why it refused, for instance) may still wait here: the reader
                // takes it and then finds the end. A peer that only stopped reading is closed after a while.
                broken = true
                lock.withLock { outgoing = Data(); written = 0; finishing = true }
                writer?.cancel(); writer = nil
                delay(Self.finishWithin, queue) { [weak self] in self?.end(.peerClosed) }
                return
            }
            lock.withLock {
                written += count
                if written >= 1024 * 1024 || written == outgoing.count { outgoing.removeFirst(written); outgoing = Data(outgoing); written = 0 }
            }
        }
        writer?.cancel()
        writer = nil
        if lock.withLock({ finishing }) { end(.closedHere); return }
        runDrained()
    }

    private func waitForRoom() {
        guard writer == nil else { return }
        let source = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { self.flush() }
        source.setCancelHandler { self.released() }
        writer = source
        holds += 1
        source.activate()
    }

    private func released() {
        holds -= 1
        if holds == 0, reader == nil { Darwin.close(descriptor) }
    }

    private func cancelSources() {
        writer?.cancel(); writer = nil
        reader?.cancel(); reader = nil
    }

    private func runDrained() {
        let body = lock.withLock { () -> (@Sendable () -> Void)? in
            guard !closed, outgoing.isEmpty else { return nil }
            defer { drained = nil }
            return drained
        }
        body?()
    }

    private func end(_ reason: CloseReason) {
        let first = lock.withLock { () -> Bool in
            guard !closed else { return false }
            closed = true
            outgoing = Data(); written = 0
            drained = nil
            return true
        }
        guard first, reader != nil else { return }
        cancelSources()
        report(reason)
    }

    private func report(_ reason: CloseReason) {
        let body = onClose
        onClose = nil
        onLine = nil
        body?(reason)
    }
}
