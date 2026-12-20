import Foundation

// The motion stream, versions 1 and 2: the limits, what Open Orbital sends, and the one encoder (docs/DESIGN-motion-stream.md,
// section 2). One JSON object per line. `Tests/Fixtures/stream/1/` and `…/2/` hold every message; a released message never
// changes its meaning. Pure: the server (step F3) owns the socket and the clock.

/// The stream's numbers.
public enum StreamLimits {
    /// The highest stream version this app speaks. Both sides use the lower of theirs (`negotiated`).
    public static let version = 2

    /// The version a client that says `stream` gets: the lower of the two.
    public static func negotiated(_ client: Int) -> Int { min(max(client, 1), version) }
    /// The longest line, in bytes, without its newline.
    public static let maxLine = 4096
    /// The deepest nesting of a line.
    public static let maxDepth = 4
    /// A client that has not said hello by then is closed (seconds).
    public static let helloTimeout: TimeInterval = 2
    /// Motion messages a second a client may ask for.
    public static let rates = 10...120
    public static let defaultRate = 60
    /// `dt` is at most this (seconds).
    public static let maxStep: TimeInterval = 0.05
    /// While the cap is off rest a motion message comes at least this often (seconds).
    public static let keepAlive: TimeInterval = 0.05
    /// Events (key, active, filter, bye) waiting for one client.
    public static let maxWaitingEvents = 32
    /// Bytes sent to a client and not yet taken. Past this: `bye` with `slow`.
    public static let maxUnsent = 64 * 1024
    /// The kernel's send buffer of a client's socket, in bytes: about 16 motion messages, a quarter of a second at 60 a
    /// second. macOS's own 8 kB would keep a second or two of old motion for a client that stopped reading.
    public static let sendBuffer = 1024
    /// `show` messages a second from one app; more are held back (`StreamSession.due`).
    public static let showsPerSecond = 10
    /// Mode changes a second from one app; more are held back too.
    public static let contextsPerSecond = 5
    /// More lines than this from one client in any `lineWindow` seconds (50 a second): `bye` with `limit`.
    public static let maxLines = 100
    public static let lineWindow: TimeInterval = 2
    /// Refused messages within `refusalWindow` seconds: `bye` with `limit`.
    public static let maxRefusals = 20
    public static let refusalWindow: TimeInterval = 10
    /// Version 2: `refused` notices to one connection in all; after them, silence (the refusals still count).
    public static let maxNotices = 16
}

/// Version 2's notice of a refused line (docs/motion-stream.md, "When something does not arrive"): the refused message's
/// type, the stable refusal code and field, and at most one identifier from the client's own line, only after it passed
/// that identifier's own pattern. Never free text, never anything but the client's own line.
public struct StreamNotice: Hashable, Sendable {
    /// The refused message's type (`show`, `context`, `unavailable`, `hello`, or a newer type's name that passes
    /// `[a-z][a-z0-9-]{0,23}`); nil when the line was no message at all.
    public var of: String?
    public var code: String
    /// One of the protocol's own field names.
    public var field: String?
    /// For `show`: its `kind`, when it is a kind by the recipes' pattern (`[A-Za-z0-9.]{1,64}`).
    public var kind: String?
    /// For `context`: one id the recipe does not list (`LayoutContext.isValid`).
    public var id: String?

    public init(of: String?, code: String, field: String? = nil, kind: String? = nil, id: String? = nil) {
        self.of = of; self.code = code; self.field = field; self.kind = kind; self.id = id
    }
}

/// A message from Open Orbital to a client.
public enum StreamServerMessage: Equatable, Sendable {
    /// What the client gets of what it asked for.
    public struct Grant: Equatable, Sendable {
        /// In the order of the client's `want.axes`.
        public var axes: [StreamAxis]
        public var keys: Bool
        public var rate: Int
        public var blocks: Bool
        /// Version 2: each device's cap is a stream of its own (`d` in each motion message). Only with axes granted.
        public var devices: Bool
        public init(axes: [StreamAxis], keys: Bool, rate: Int, blocks: Bool, devices: Bool = false) {
            self.axes = axes; self.keys = keys; self.rate = rate; self.blocks = blocks; self.devices = devices
        }
    }
    /// One device in a version 2 hello: its settings key, which never changes, and its name as shown.
    public struct Device: Equatable, Sendable {
        public var id: String
        public var name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }
    /// Why a client stopped being the receiver.
    public enum Inactive: String, CaseIterable, Sendable {
        /// Another app came to the front.
        case app
        /// The device is locked into another app.
        case lock
        /// The Mac locked.
        case mac
        /// Own screen mode stopped.
        case mode
    }
    /// Why Open Orbital closes a connection.
    public enum Bye: String, CaseIterable, Sendable {
        case slow, limit, quit, removed
    }

    /// The answer to a hello of version 1. `app`: the bundle id read from the client's code signature, never from its hello.
    case hello(app: String, device: String, granted: Grant)
    /// The answer to a hello of version 2. `devices`: the devices whose cap the client can receive, when `granted.devices`;
    /// nil: the client did not ask for them, and the line has neither.
    case hello2(app: String, device: String, granted: Grant, devices: [Device]?)
    /// The deflections of the granted axes, in the order of the grant.
    case motion(seq: Int, dt: TimeInterval, v: [Double])
    /// Version 2 with `devices`: the same for one device, named by its id. `seq` and `dt` count for that device alone.
    case deviceMotion(device: String, seq: Int, dt: TimeInterval, v: [Double])
    case key(id: String, down: Bool)
    /// `why` goes with `on: false` only.
    case active(on: Bool, why: Inactive?)
    /// The rotation lock: `rotation: false` when turns are sent as 0.
    case filter(rotation: Bool)
    case bye(Bye)
    /// Version 2: `bye` `limit` after too many refused lines, with the last one's code.
    case byeRefused(code: String)
    /// Version 2: a line was refused (`StreamNotice`). An event; nothing else changes.
    case refused(StreamNotice)
    /// The client's version is not spoken here; the connection closes.
    case versionError
    /// The hello was refused; the field it is about (one of the hello's own field names). The connection closes.
    case helloError(field: String?)

    /// The message as one line of JSON, without its newline. Fields in a fixed order; numbers with at most 4 decimals.
    public var line: String {
        let text = Self.text
        switch self {
        case .hello(let app, let device, let granted):
            // Version 1's line, as released: `stream` is 1 whatever this app speaks.
            return Self.helloLine(stream: 1, app: app, device: device, granted: granted, devices: nil) + "}"
        case .hello2(let app, let device, let granted, let devices):
            let list = devices.map { #","devices":["# + $0.map { #"{"id":\#(text($0.id)),"name":\#(text($0.name))}"# }.joined(separator: ",") + "]" } ?? ""
            return Self.helloLine(stream: 2, app: app, device: device, granted: granted, devices: devices) + list + "}"
        case .motion(let seq, let dt, let v):
            return #"{"t":"motion","seq":\#(seq),"dt":\#(Self.number(dt)),"v":[\#(v.map(Self.number).joined(separator: ","))]}"#
        case .deviceMotion(let device, let seq, let dt, let v):
            return #"{"t":"motion","d":\#(text(device)),"seq":\#(seq),"dt":\#(Self.number(dt)),"v":[\#(v.map(Self.number).joined(separator: ","))]}"#
        case .key(let id, let down): return #"{"t":"key","id":\#(text(id)),"down":\#(down)}"#
        case .active(let on, let why):
            return #"{"t":"active","on":\#(on)"# + (on ? "" : why.map { #","why":"\#($0.rawValue)""# } ?? "") + "}"
        case .filter(let rotation): return #"{"t":"filter","rotation":\#(rotation)}"#
        case .bye(let why): return #"{"t":"bye","why":"\#(why.rawValue)"}"#
        case .byeRefused(let code): return #"{"t":"bye","why":"limit","refused":\#(text(code))}"#
        case .refused(let notice):
            return #"{"t":"refused""# + (notice.of.map { #","of":\#(text($0))"# } ?? "") + #","code":\#(text(notice.code))"#
                + (notice.field.map { #","field":\#(text($0))"# } ?? "") + (notice.kind.map { #","kind":\#(text($0))"# } ?? "")
                + (notice.id.map { #","id":\#(text($0))"# } ?? "") + "}"
        case .versionError: return #"{"t":"error","code":"version","max":\#(StreamLimits.version)}"#
        case .helloError(let field): return #"{"t":"error","code":"hello""# + (field.map { #","field":\#(text($0))"# } ?? "") + "}"
        }
    }

    /// A hello up to the end of `granted`, without the closing brace. `devices` non-nil: `granted` says `"devices":true`.
    private static func helloLine(stream: Int, app: String, device: String, granted: Grant, devices: [Device]?) -> String {
        let axes = granted.axes.map { text($0.rawValue) }.joined(separator: ",")
        return #"{"t":"hello","stream":\#(stream),"server":"Open Orbital","app":\#(text(app)),"#
            + #""device":{"name":\#(text(device))},"granted":{"axes":[\#(axes)],"keys":\#(granted.keys),"rate":\#(granted.rate),"blocks":\#(granted.blocks)"#
            + (devices == nil ? "" : #","devices":true"#) + "}"
    }

    /// At most 4 decimals, no trailing zeros, never "-0", an exponent or a comma; 0 for what is not a number.
    static func number(_ value: Double) -> String {
        guard value.isFinite, abs(value) < 1e9 else { return "0" }
        var out = String(format: "%.4f", value)
        while out.hasSuffix("0") { out.removeLast() }
        if out.hasSuffix(".") { out.removeLast() }
        return out == "-0" ? "0" : out
    }

    /// Text as a JSON string, for the one line the navigation profile has of its own (its hello).
    public static func quoted(_ value: String) -> String { text(value) }

    /// A JSON string: quotes, backslashes and control characters escaped, so a line stays one line.
    static func text(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F || scalar.value == 0x2028 || scalar.value == 0x2029:
                out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

/// Makes one client's motion messages: the count, the time since its previous one, and the axes it was granted. The
/// server decides when to send (its rate, the 50 ms keep-alive, the one message at rest); this decides what.
public struct StreamMotionWriter: Equatable, Sendable {
    public private(set) var axes: [StreamAxis]
    /// Version 2 with `devices`: the device whose stream this is (`d`); nil: version 1's single stream.
    public let device: String?
    private var seq = 0
    private var last: TimeInterval?

    public init(axes: [StreamAxis], device: String? = nil) { self.axes = axes; self.device = device }

    /// The client's grant changed: other axes from the next message on; the count and the clock go on.
    public mutating func use(axes: [StreamAxis]) { self.axes = axes }

    /// True when every granted axis is 0: the server then sends one such message and stops.
    public func isRest(_ deflections: [Double]) -> Bool { values(deflections).allSatisfy { $0 == 0 } }

    /// The message for six deflections (`StreamAxes.deflections`) sent at `now` (monotonic). `dt` is 0 in the first one.
    public mutating func message(_ deflections: [Double], now: TimeInterval) -> StreamServerMessage {
        let dt = last.map { min(max(now - $0, 0), StreamLimits.maxStep) } ?? 0
        last = now
        seq += 1
        if let device { return .deviceMotion(device: device, seq: seq, dt: dt, v: values(deflections)) }
        return .motion(seq: seq, dt: dt, v: values(deflections))
    }

    /// The message for a cap at rest, or a client that stops being the receiver.
    public mutating func rest(now: TimeInterval) -> StreamServerMessage { message([], now: now) }

    private func values(_ deflections: [Double]) -> [Double] {
        axes.map { deflections.indices.contains($0.index) ? deflections[$0.index] : 0 }
    }
}
