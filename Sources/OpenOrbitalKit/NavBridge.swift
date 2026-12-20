import Foundation
import Network

/// SolidCraft's navigation bridge (SolidCraft docs/3d-mouse.md, "Device apps"): a device's own program moves
/// SolidCraft's view over `127.0.0.1:<port>`, so the device emulates no mouse and the pointer stays the user's.
/// SolidCraft connects, says hello, and reads one JSON object per line: `axis` (points, orbit or pan by `mode`),
/// `zoom` (steps), `mode`, `view`. Open Orbital is that program for the SpaceMouse Enterprise in own screen mode.

/// Turns the cap's six axes into bridge messages. Pure: motion and clock in, lines out.
public struct CapBridgeMapper: Sendable {
    /// Raw units the cap rests within (full deflection is about 350).
    public var deadZone = 20.0
    /// The sideways tilt needs more before it rolls the view (raw units), so incidental tilt does nothing.
    public var rollDeadZone = 60.0
    /// At full deflection, as fast as SolidCraft moves the view when it reads the cap itself (its `device_camera`:
    /// orbit 250 points a second, pan 0.6 view heights a second, zoom e^1.5 a second), measured 2026-11-29.
    public var orbitSpeed = 250.0
    /// Points per second; 0.6 of a view about 800 points tall.
    public var panSpeed = 480.0
    /// Zoom steps (8 % each, compounded, in SolidCraft) per second: 1.5 / 0.08.
    public var zoomSpeed = 18.75
    /// 1 is linear, as SolidCraft's own reading is; above 1 small deflections move more gently.
    public var curve = 1.0
    /// The rotation lock (the Lock key while SolidCraft is in front): the cap pans and zooms but doesn't turn the view.
    public var rotationLocked = false
    /// Speed factor from the settings (0.25…4).
    public var speed = 1.0
    /// Which cap axis drives each movement, which way, how fast (Settings › SpaceMouse › Cap).
    public var axes = BridgeAxes.defaults

    private var last: TimeInterval?

    public init() {}

    func normalized(_ raw: Int) -> Double {
        let value = Double(raw)
        guard abs(value) > deadZone else { return 0 }
        let t = min((abs(value) - deadZone) / (350 - deadZone), 1)
        return (value < 0 ? -1 : 1) * pow(t, curve)
    }

    /// The movement's share of full speed for this report, −1…1 times its own speed, after source and invert.
    public func amount(_ movement: BridgeMovement, report: [Int]) -> Double {
        let setting = axes.setting(for: movement)
        let raw = report.indices.contains(setting.source.index) ? report[setting.source.index] : 0
        return normalized(raw) * (setting.invert ? -1 : 1) * min(max(setting.speed, 0.25), 4)
    }

    /// The lines for one motion report (the device's raw frame: x right, y towards the user, z down; pitch tilts
    /// forward and back, roll left and right, yaw twists). Empty at rest.
    public mutating func lines(x: Int, y: Int, z: Int, pitch: Int, roll: Int, yaw: Int, now: TimeInterval) -> [String] {
        defer { last = now }
        guard let last else { return [] }
        let dt = min(max(now - last, 0), 0.05)
        let scale = dt * min(max(speed, 0.25), 4)
        let report = [x, y, z, pitch, roll, yaw]
        let turn = rotationLocked ? 0 : orbitSpeed * scale
        let orbit = (amount(.orbitX, report: report) * turn, amount(.orbitY, report: report) * turn)
        let pan = (amount(.panX, report: report) * panSpeed * scale, amount(.panY, report: report) * panSpeed * scale)
        let zoom = amount(.zoom, report: report) * zoomSpeed * scale
        // About the line of sight, as fast as an orbit turns (needs SolidCraft's roll message; older versions ignore it).
        // Only a deliberate sideways tilt: pushing or turning the cap tilts it a little as well, and that must not
        // make the view wobble. The tilt has to be clearly the biggest turn and beyond a wider dead zone.
        let rollSource = axes.setting(for: .roll).source.index
        let rollRaw = abs(Double(report[rollSource]))
        let otherTurns = [3, 4, 5].filter { $0 != rollSource }.map { abs(Double(report[$0])) }.max() ?? 0
        let deliberate = rollRaw > rollDeadZone && rollRaw > otherTurns * 1.5
        let roll = rotationLocked || !deliberate ? 0 : amount(.roll, report: report) * orbitSpeed * scale
        var out: [String] = []
        if pan.0 != 0 || pan.1 != 0 {
            out.append(#"{"t":"mode","mode":"pan","on":true}"#)
            out.append(Self.axis(pan.0, pan.1))
            out.append(#"{"t":"mode","mode":"pan","on":false}"#)
        }
        if orbit.0 != 0 || orbit.1 != 0 { out.append(Self.axis(orbit.0, orbit.1)) }
        if zoom != 0 { out.append(String(format: #"{"t":"zoom","d":%.4f}"#, zoom)) }
        if roll != 0 { out.append(String(format: #"{"t":"roll","d":%.3f}"#, roll)) }
        return out
    }

    public mutating func reset() { last = nil }

    static func axis(_ x: Double, _ y: Double) -> String { String(format: #"{"t":"axis","x":%.3f,"y":%.3f}"#, x, y) }

    /// The standard view a view key asks for, by the key printed on it: a short press the first name (T, F, R, ISO1),
    /// a long press the second (B, BK, L). SolidCraft's bridge has one isometric view, so ISO2 is ISO1 for now.
    public static func view(for key: EnterpriseKeyID, long: Bool = false) -> String? {
        switch key {
        case .topBottom: long ? "bottom" : "top"
        case .frontBack: long ? "back" : "front"
        case .rightLeft: long ? "left" : "right"
        case .iso: "iso"
        case .fit: "fit"
        default: nil
        }
    }

    /// Keys whose long press means something else (the opposite view).
    public static func hasLongPress(_ key: EnterpriseKeyID) -> Bool { [.topBottom, .frontBack, .rightLeft].contains(key) }

    /// How long a press must be to count as long (3DxWare's devices: about half a second).
    public static let longPress: TimeInterval = 0.5

    public static func viewLine(_ name: String) -> String { #"{"t":"view","name":""# + name + #""}"# }
}

/// Where SolidCraft's module sends its lines: the bridge's server, or a fake in tests.
@MainActor
protocol NavBridgeLink: AnyObject {
    var hasClient: Bool { get }
    func send(_ lines: [String])
}

/// The limits of the bridge's listener (task A6). SolidCraft's traffic is far inside them: it connects, sends one hello
/// line of about 60 bytes at once, then only reads; it reads every line, about 6–12 kB a second while the cap moves.
public struct NavBridgeLimits: Sendable {
    /// Connections that passed the user check, waiting for their hello or connected. When full, a newly checked
    /// connection takes the place of the oldest one that has not said hello, or, if all have, of the oldest client
    /// (A6 review, B3), so open sockets can't keep SolidCraft out. Only a checked connection can push another out.
    public var maxConnections = 4
    /// Connections whose user is not known yet (its lookup runs off the main thread, `LoopbackPeer`). They are counted
    /// apart and never push a checked one out; a newcomer beyond this is closed (A6 review, B4; final check, 1).
    public var maxLookups = 2
    /// `onChange` at most this often (seconds); the last state is always delivered.
    public var changeInterval: TimeInterval = 0.25
    /// A connection that has not sent its hello line by then is closed (seconds).
    public var helloTimeout: TimeInterval = 5
    /// The longest line a client may send, in bytes (SolidCraft's own limit for the lines it reads).
    public var maxLine = 4096
    /// Bytes sent to a client and not yet taken by the network stack. Past this the client is too slow and is dropped.
    public var maxUnsent = 64 * 1024

    public init() {}
}

/// What a client sends, checked as it arrives (task A6). Pure. A bridge client's traffic is JSON objects, one per line;
/// its first line is its hello, `{"t":"hello",…}` (SolidCraft: `{"app":"solidcraft","t":"hello","version":"…"}`; the
/// robot-arm demo: `{"t":"hello","client":"Robot Arm demo"}`). Anything else (an HTTP request, a WebSocket handshake,
/// binary noise, a line longer than the limit) is refused, so the connection can be closed.
public struct BridgeClientReader: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Nothing decided yet (no complete line, or lines after the hello).
        case fine
        /// The first line was a hello: the connection is a client from now on.
        case hello
        /// Not a bridge client's traffic; the reason, for the log.
        case refuse(String)
    }

    public let maxLine: Int
    public private(set) var saidHello = false
    /// What the client calls itself in its hello (`app`, SolidCraft's field, or `client`, the demo's): at most 40
    /// characters, cleaned by the text rule. A claim, not a proof: any program of this user can send any name.
    public private(set) var claimedName: String?
    /// It calls itself SolidCraft: only then it is asked for its state, and its state lines are read.
    public var isSolidCraft: Bool { claimedName?.lowercased() == ModuleCatalog.solidCraftID }
    /// What SolidCraft said last and nobody took yet: the places the user is in, most specific first, and its commands that
    /// can't start now. The newest of each counts; a line that breaks the stream's rules is passed over.
    private var context: [String]?
    private var unavailable: [String]?
    private var line: [UInt8] = []

    public mutating func takeState() -> (context: [String]?, unavailable: [String]?) {
        defer { context = nil; unavailable = nil }
        return (context, unavailable)
    }

    private mutating func readState(_ text: Data) {
        switch try? StreamDecoder.read(text) {
        case .context(let ids): context = ids
        case .unavailable(let ids, _): unavailable = ids
        default: break
        }
    }

    public init(maxLine: Int = NavBridgeLimits().maxLine) { self.maxLine = maxLine }

    public mutating func feed(_ data: Data) -> Outcome {
        var outcome = Outcome.fine
        for byte in data {
            // The very first byte already tells an HTTP request or noise from a bridge client.
            if !saidHello, line.isEmpty, byte != UInt8(ascii: "{") { return .refuse("does not start with a JSON object") }
            if byte == UInt8(ascii: "\n") {
                let text = line.last == UInt8(ascii: "\r") ? Array(line.dropLast()) : line
                line.removeAll(keepingCapacity: true)
                if text.isEmpty { continue }
                guard let object = try? JSONSerialization.jsonObject(with: Data(text)) as? [String: Any] else {
                    return .refuse("a line that is not a JSON object")
                }
                if !saidHello {
                    guard object["t"] as? String == "hello" else { return .refuse("the first line is not a hello") }
                    saidHello = true
                    claimedName = ["app", "client"].lazy.compactMap { object[$0] as? String }
                        .first { !$0.allSatisfy(\.isWhitespace) }.map { RecipeText.excerpt($0) }
                    outcome = .hello
                } else if isSolidCraft {
                    readState(Data(text))
                }
                continue
            }
            line.append(byte)
            if line.count > maxLine { return .refuse("a line longer than \(maxLine) bytes") }
        }
        return outcome
    }
}

/// The bridge's server end: listens on the loopback interface only and sends each connected client the lines.
///
/// A client that calls itself SolidCraft is asked for its state (`"state":1` in our hello; versions that don't know it
/// ignore it, and every other client gets the hello as ever). It then says where the user is and which commands can't start
/// (docs/DESIGN-motion-stream.md, "Wire format of the state lines"). The name is only a claim, so this may do no more than
/// choose among the user's own screens and draw keys grey.
///
/// Hardened in task A6, without a change to the port or the messages we send (`docs/history/PLAN-open-platform.md`, "Bridge
/// listener: weaknesses found 2026-12-13"):
/// - a connection is accepted only from a process of the same user (`LoopbackPeer`);
/// - it becomes a client only once its first line is a hello (then it gets the server's hello); a connection that sends
///   something else, an over-long line, or nothing within `helloTimeout`, is closed;
/// - at most `maxLookups` connections waiting for the user check and `maxConnections` checked ones;
/// - each client has at most `maxUnsent` bytes in flight; a client that doesn't read is dropped.
/// Whether a client's lines move anything is decided by SolidCraft's module (only while SolidCraft has the cap).
@MainActor
public final class NavBridgeServer: NavBridgeLink {
    public static let defaultPort: UInt16 = 8765
    /// Sent after the client's hello. `device` is matched (ignoring case) against the USB manufacturer and product
    /// strings, so SolidCraft's own 3D mouse reader leaves those devices to us and the view doesn't move twice.
    /// With the SpaceMouse Wireless too, the name has to cover the Enterprise and the "3Dconnexion Universal Receiver":
    /// their common manufacturer, "3Dconnexion".
    nonisolated static func helloLine(device: String, state: Bool = false) -> String {
        #"{"t":"hello","server":"Open Orbital","device":""# + device + (state ? #"","state":1}"# : #""}"#)
    }
    /// SolidCraft's state, at most `stateInterval` apart, the last one always; empty when it went.
    public var onContext: (([String]) -> Void)?
    public var onUnavailable: (([String]) -> Void)?
    public static let stateInterval: TimeInterval = 0.2
    /// The client whose state is in use: the one that spoke last.
    private var stateClient: Int?
    private var waitingState: (context: [String]?, unavailable: [String]?) = (nil, nil)
    private var stateScheduled = false, lastState: TimeInterval?
    /// The `watch` line: SolidCraft's own ids for the commands the user can put on keys, so it says which of those can't
    /// start now (`unavailable`). Each id once, in order, and no more than fit a line under SolidCraft's 4,096 bytes;
    /// SolidCraft passes over the ones it can't answer in one line.
    nonisolated static func watchLine(_ commands: [String]) -> String {
        var ids: [String] = []
        for id in commands where !ids.contains(id) { ids.append(id) }
        func line(_ ids: [String]) -> String {
            let list = (try? JSONEncoder().encode(ids)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            return #"{"t":"watch","commands":"# + list + "}"
        }
        while !ids.isEmpty, line(ids).utf8.count >= 4_000 { ids.removeLast() }
        return line(ids)
    }
    /// The commands SolidCraft is asked about: read when a client that calls itself SolidCraft says hello, and again by
    /// `watchChanged()`.
    public var watchedCommands: () -> [String] = { [] }
    nonisolated static let hello = helloLine(device: "SpaceMouse Enterprise")
    /// The device name the hello claims (read when a client says hello).
    public var claimedDevice: () -> String = { "SpaceMouse Enterprise" }
    /// The user id of the peer's socket, from its port and ours (`LoopbackPeer`; tests pass a fake). Runs off the main
    /// thread: it copies the kernel's whole TCP table.
    public var peerUID: @Sendable (_ clientPort: UInt16, _ serverPort: UInt16) -> uid_t? = { LoopbackPeer.uid(clientPort: $0, serverPort: $1) }
    /// This process's user: only its processes may connect.
    public var ownUID: uid_t = getuid()

    public private(set) var isListening = false
    public var onChange: (() -> Void)?
    public var log: ((String) -> Void)?
    public let limits: NavBridgeLimits

    /// One accepted connection.
    @MainActor private final class Peer {
        let connection: NWConnection
        var reader: BridgeClientReader
        /// Passed the user check.
        var isChecked = false
        var isClient = false
        var unsent = 0
        var helloTimer: Timer?
        /// Order of arrival: the oldest goes first when the connections are full.
        let serial: Int
        init(_ connection: NWConnection, maxLine: Int, serial: Int) {
            self.connection = connection; reader = BridgeClientReader(maxLine: maxLine); self.serial = serial
        }
    }

    private let port: UInt16
    private var listener: NWListener?
    /// Keyed by the connection's serial, never reused: a late answer or completion can't reach a newer connection.
    private var peers: [Int: Peer] = [:]
    private var serials = 0
    /// User lookups running now (a closed connection's lookup runs to its end).
    public private(set) var lookups = 0
    /// Log lines are limited to one a second per kind (a flood must not flood the log), on a monotonic clock.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Runs a coalesced `onChange` later, on the main queue (tests run it by hand, with `now`, so no count depends on how
    /// busy the machine is).
    var later: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
    private var refusalLog = LogThrottle(), clientLog = LogThrottle()
    /// `onChange` coalesced: when it was last delivered, and whether one is scheduled.
    private var lastChange: TimeInterval?
    private var changeScheduled = false
    /// Bytes sent to the clients that the network stack has not said it took yet (tests).
    var unsentBytes: Int { peers.values.reduce(0) { $0 + $1.unsent } }
    /// How often `onChange` was delivered (tests).
    public private(set) var changesDelivered = 0

    /// One line a second; the next line says how many were left out.
    struct LogThrottle {
        var last: TimeInterval?
        var skipped = 0
        mutating func line(_ text: String, at now: TimeInterval) -> String? {
            if let last, now - last < 1 { skipped += 1; return nil }
            let more = skipped > 0 ? " (and \(skipped) more not logged)" : ""
            last = now; skipped = 0
            return text + more
        }
    }

    /// `port` 0 picks a free port (tests); `listeningPort` says which.
    public init(port: UInt16 = NavBridgeServer.defaultPort, limits: NavBridgeLimits = NavBridgeLimits()) {
        self.port = port; self.limits = limits
    }

    /// A client said hello and is connected.
    public var hasClient: Bool { peers.values.contains { $0.isClient } }
    /// Clients that said hello.
    public var clientCount: Int { peers.values.filter(\.isClient).count }
    /// What the connected clients call themselves, oldest first; nil for one that gives no name.
    public var clientNames: [String?] { peers.sorted { $0.key < $1.key }.filter(\.value.isClient).map(\.value.reader.claimedName) }
    /// What the Cap tab says besides "Connected": nil when every client calls itself SolidCraft ("solidcraft" in its
    /// hello), else the other names, or "" when a client gives no name and none gives another one.
    nonisolated static func claim(of names: [String?]) -> String? {
        let others = names.filter { $0?.lowercased() != ModuleCatalog.solidCraftID }
        return others.isEmpty ? nil : others.compactMap { $0 }.joined(separator: ", ")
    }
    /// Every open connection, also those still waiting for their user check or their hello.
    public var connectionCount: Int { peers.count }
    /// Connections that passed the user check.
    public var checkedCount: Int { peers.values.filter(\.isChecked).count }
    /// The port it listens on, once it does.
    public var listeningPort: UInt16? { listener?.port?.rawValue }

    public func start() {
        guard listener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        // No Nagle: every update is a small message, and TCP would otherwise hold it back to bundle it (tens of ms).
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else { log?("navigation bridge: cannot listen on \(port)"); return }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: self?.isListening = true; self?.retries = 0; self?.log?("navigation bridge: listening on 127.0.0.1:\(self?.listeningPort ?? 0)")
                case .failed(let error): self?.isListening = false; self?.log?("navigation bridge: \(error)"); self?.retry(listener)
                default: break
                }
                self?.onChange?()
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    /// Listening failed. A listener that was just stopped (the added devices' bridge, when own mode starts its own) holds
    /// the port until its cancel is done: tried again a few times, while nobody stopped this bridge.
    private func retry(_ failed: NWListener?) {
        guard let failed, failed === listener, retries < maxRetries else { return }
        retries += 1
        failed.cancel()
        retryTimer = Timer.scheduledTimer(withTimeInterval: Self.retryDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.listener === failed else { return }
                self.listener = nil
                self.start()
            }
        }
    }
    static let retryDelay: TimeInterval = 0.5
    /// Five seconds in all. (A test sets its own: on a busy machine it may let the port go later than that.)
    var maxRetries = 10
    private var retries = 0
    private var retryTimer: Timer?

    public func stop() {
        retryTimer?.invalidate(); retryTimer = nil; retries = 0
        listener?.cancel(); listener = nil
        let had = peers.values.map(\.connection)
        peers.values.forEach { $0.helloTimer?.invalidate() }
        peers = [:]
        had.forEach { $0.cancel() }
        isListening = false
        forgetState()
        changeScheduled = false
        deliverChange()
    }

    /// Sends `lines` to every client, each ended by a newline. A client with more than `maxUnsent` bytes in flight is
    /// dropped instead.
    public func send(_ lines: [String]) {
        guard !lines.isEmpty, hasClient else { return }
        let data = Data(lines.map { $0 + "\n" }.joined().utf8)
        for (id, peer) in peers where peer.isClient { write(data, to: peer, id: id) }
    }

    /// The commands on the keys changed (the recipes did): SolidCraft is told the new set, also an empty one, so its
    /// answer stays right.
    public func watchChanged() {
        let data = Data((Self.watchLine(watchedCommands()) + "\n").utf8)
        for (id, peer) in peers where peer.isClient && peer.reader.isSolidCraft { write(data, to: peer, id: id) }
    }

    private func write(_ data: Data, to peer: Peer, id: Int) {
        guard peer.unsent + data.count <= limits.maxUnsent else {
            drop(id, "too slow (\(peer.unsent) bytes not taken)")
            return
        }
        peer.unsent += data.count
        let count = data.count
        peer.connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated { self?.peers[id]?.unsent -= count }
        })
    }

    private func accept(_ connection: NWConnection) {
        // Not checked yet: it may not push anyone out. Past the small limit of unchecked ones it is closed at once.
        guard peers.values.filter({ !$0.isChecked }).count < limits.maxLookups else {
            logRefusal("refused a connection (too many waiting for the user check)")
            connection.cancel()
            return
        }
        serials += 1
        let id = serials
        peers[id] = Peer(connection, maxLine: limits.maxLine, serial: id)
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: self?.ready(id)
                case .failed, .cancelled: self?.gone(id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    /// The connection is up: look up its user off the main thread (nothing is read or sent meanwhile), then wait for its
    /// hello.
    private func ready(_ id: Int) {
        guard let peer = peers[id] else { return }
        guard case .hostPort(_, let remotePort) = peer.connection.endpoint, let serverPort = listeningPort else {
            drop(id, "refused a connection whose port is unknown")
            return
        }
        guard lookups < limits.maxLookups else { drop(id, "refused a connection (too many lookups running)"); return }
        lookups += 1
        let lookup = peerUID, clientPort = remotePort.rawValue
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let uid = lookup(clientPort, serverPort)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.lookups -= 1
                    self.checked(id, uid: uid)
                }
            }
        }
    }

    /// The answer for connection `id`: ignored when that connection is gone (its serial is never reused).
    private func checked(_ id: Int, uid: uid_t?) {
        guard let peer = peers[id], !peer.isChecked else { return }
        guard let uid, uid == ownUID else {
            drop(id, "refused a connection from another user (or one whose user is unknown)")
            return
        }
        // Checked: now it may take the place of the oldest checked connection without a hello, or else the oldest client.
        let others = peers.filter { $0.value.isChecked }
        if others.count >= limits.maxConnections {
            let waiting = others.filter { !$0.value.isClient }.min { $0.key < $1.key }
            if let oldest = waiting ?? others.min(by: { $0.key < $1.key }) { drop(oldest.key, "closed the oldest connection to make room") }
        }
        peer.isChecked = true
        peer.helloTimer = Timer.scheduledTimer(withTimeInterval: limits.helloTimeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let peer = self.peers[id], !peer.isClient else { return }
                self.drop(id, "no hello within \(self.limits.helloTimeout) s")
            }
        }
        receive(id)
    }

    /// Reads what the client sends and checks it; notices it closing.
    private func receive(_ id: Int) {
        guard let connection = peers[id]?.connection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, let peer = self.peers[id] else { return }
                if let data, !data.isEmpty {
                    switch peer.reader.feed(data) {
                    case .fine: break
                    case .hello: self.becameClient(id)
                    case .refuse(let reason): self.drop(id, "closed a connection: \(reason)"); return
                    }
                    self.heard(peer.reader.takeState(), from: id)
                }
                if complete || error != nil { connection.cancel(); return }
                self.receive(id)
            }
        }
    }

    private func becameClient(_ id: Int) {
        guard let peer = peers[id] else { return }
        peer.helloTimer?.invalidate(); peer.helloTimer = nil
        peer.isClient = true
        write(Data((Self.helloLine(device: claimedDevice(), state: peer.reader.isSolidCraft) + "\n").utf8), to: peer, id: id)
        // Nothing to ask about: no line, so SolidCraft says no more than where the user is.
        if peer.reader.isSolidCraft, case let watched = watchedCommands(), !watched.isEmpty {
            write(Data((Self.watchLine(watched) + "\n").utf8), to: peer, id: id)
        }
        logClient("client connected" + (peer.reader.claimedName.map { ", calls itself " + RecipeText.quote($0, limit: RecipeText.quoteLimit + 1) } ?? ", gives no name"))
        changed()
    }

    private func heard(_ state: (context: [String]?, unavailable: [String]?), from id: Int) {
        guard state.context != nil || state.unavailable != nil else { return }
        if stateClient != id { forgetState(); stateClient = id }
        waitingState.context = state.context ?? waitingState.context
        waitingState.unavailable = state.unavailable ?? waitingState.unavailable
        guard !stateScheduled else { return }
        let wait = lastState.map { Self.stateInterval - (now() - $0) } ?? 0
        guard wait > 0 else { deliverState(); return }
        stateScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated { self?.stateScheduled = false; self?.deliverState() }
        }
    }

    private func deliverState() {
        let state = waitingState
        waitingState = (nil, nil)
        guard stateClient != nil, state.context != nil || state.unavailable != nil else { return }
        lastState = now()
        if let ids = state.context { onContext?(ids) }
        if let ids = state.unavailable { onUnavailable?(ids) }
    }

    /// The client whose state is in use went: its place and its grey keys go with it.
    private func forgetState() {
        guard stateClient != nil else { return }
        stateClient = nil; waitingState = (nil, nil)
        onContext?([]); onUnavailable?([])
    }

    private func drop(_ id: Int, _ reason: String) {
        guard let peer = peers.removeValue(forKey: id) else { return }
        if stateClient == id { forgetState() }
        if peer.isClient { logClient(reason) } else { logRefusal(reason) }
        peer.helloTimer?.invalidate()
        peer.connection.cancel()
        if peer.isClient { changed() }
    }

    private func logRefusal(_ reason: String) {
        if let line = refusalLog.line("navigation bridge: " + reason, at: now()) { log?(line) }
    }

    private func logClient(_ text: String) {
        if let line = clientLog.line("navigation bridge: " + text, at: now()) { log?(line) }
    }

    /// `onChange`, at most once per `changeInterval`; a change inside the interval is delivered at its end.
    private func changed() {
        let time = now()
        if let last = lastChange, time - last < limits.changeInterval {
            guard !changeScheduled else { return }
            changeScheduled = true
            later(limits.changeInterval - (time - last)) { [weak self] in
                guard let self, self.changeScheduled else { return }
                self.changeScheduled = false
                self.deliverChange()
            }
            return
        }
        deliverChange()
    }

    private func deliverChange() {
        lastChange = now(); changesDelivered += 1
        onChange?()
    }

    private func gone(_ id: Int) {
        guard let peer = peers.removeValue(forKey: id) else { return }
        if stateClient == id { forgetState() }
        peer.helloTimer?.invalidate()
        if peer.isClient { logClient("client gone"); changed() }
    }
}

/// `OpenOrbital --bridge-sim [port] [step …]`: a simulated SpaceMouse for tuning the bridge. Serves the bridge, waits
/// for SolidCraft, then plays each step through the real `CapBridgeMapper` (with the saved axis settings), one report
/// every 16 ms as the device sends them. A step is `axis=value:seconds` (axis x y z pitch roll yaw, value −350…350),
/// `rest:seconds`, or `view=name`. Developer tool; touches no device.
@MainActor
public enum BridgeSimulatorCommand {
    public static func run(arguments: [String], settings: AppSettings) -> Never {
        var args = arguments
        let port = args.first.flatMap(UInt16.init).map { _ in UInt16(args.removeFirst())! } ?? NavBridgeServer.defaultPort
        let server = NavBridgeServer(port: port)
        server.log = { print($0); fflush(stdout) }
        server.start()
        var mapper = CapBridgeMapper()
        mapper.axes = settings.bridgeAxes
        var steps = args.isEmpty ? ["rest:0.5"] : args
        let started = ProcessInfo.processInfo.systemUptime
        var stepEnds: TimeInterval?
        var current: (report: [Int], view: String?)?
        let timer = Timer(timeInterval: 0.016, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = ProcessInfo.processInfo.systemUptime
                guard server.hasClient else {
                    if now - started > 20 { print("no client after 20 s"); exit(1) }
                    return
                }
                if stepEnds == nil || now >= stepEnds! {
                    if stepEnds != nil { _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: now); mapper.reset() }
                    guard !steps.isEmpty else {
                        print("done"); fflush(stdout)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
                        stepEnds = .infinity
                        return
                    }
                    let step = steps.removeFirst()
                    current = parse(step)
                    let seconds = Double(step.split(separator: ":").last ?? "0") ?? 0
                    stepEnds = now + (current?.view != nil ? 0.2 : seconds)
                    print("step \(step)"); fflush(stdout)
                    if let view = current?.view { server.send([CapBridgeMapper.viewLine(view)]) }
                }
                if let report = current?.report, current?.view == nil {
                    server.send(mapper.lines(x: report[0], y: report[1], z: report[2], pitch: report[3], roll: report[4], yaw: report[5], now: now))
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        withExtendedLifetime(timer) { RunLoop.main.run() }
        exit(0)
    }

    /// `yaw=350:1.0` → a report with yaw 350; `rest:1` → all zero; `view=iso` → a view.
    static func parse(_ step: String) -> (report: [Int], view: String?) {
        let head = String(step.split(separator: ":").first ?? "")
        let parts = head.split(separator: "=").map(String.init)
        if parts.first == "view", parts.count == 2 { return ([0, 0, 0, 0, 0, 0], parts[1]) }
        var report = [0, 0, 0, 0, 0, 0]
        if parts.count == 2, let axis = CapAxis(rawValue: parts[0]), let value = Int(parts[1]) {
            report[axis.index] = max(-350, min(350, value))
        }
        return (report, nil)
    }
}
