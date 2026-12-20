import Foundation
import Network

// ─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
// The device input of the demo. THIS IS THE ONLY FILE THAT KNOWS OPEN ORBITAL'S PROTOCOL: the motion stream, version 2
// with version 1 as a fallback (docs/motion-stream.md). Open Orbital serves a Unix socket in the user's folder; this app
// connects, says hello with what it wants, waits for the answer, and then reads one JSON object per line. With version 2
// each motion message names its device, so two caps drive two hands. It sends back what its two live blocks show, which
// mode it is in (`context`) and which of its commands cannot run now (`unavailable`).
// Everything else in the app sees `StreamEvent`s, `DeviceSpeeds` and `ExcavatorCommand`s only.
// ─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────

/// The cap's six values as the stream sends them: x right, y away, z up; rx, ry, rz turns about them (right-hand rule).
/// Each is a deflection −1…1 times the user's speed for that axis, so a speed, not a step.
public struct StreamAxes: Equatable, Sendable {
    public var x = 0.0, y = 0.0, z = 0.0, rx = 0.0, ry = 0.0, rz = 0.0

    public init(x: Double = 0, y: Double = 0, z: Double = 0, rx: Double = 0, ry: Double = 0, rz: Double = 0) {
        self.x = x; self.y = y; self.z = z; self.rx = rx; self.ry = ry; self.rz = rz
    }

    public static let zero = StreamAxes()
    public var isZero: Bool { self == .zero }
}

/// A device whose cap the app receives. In version 1 (or without `devices`) there is one, with the id `StreamDevice.single`.
public struct StreamDevice: Equatable, Sendable {
    /// The id of the one device of a version-1 stream.
    public static let single = ""

    public var id: String
    public var name: String

    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// What the excavator can be told besides moving. The keys of the app recipe send these, under the module's name
/// (`excavator.grip`).
public enum ExcavatorCommand: String, CaseIterable, Sendable {
    case grip, release, view, home, stop
}

/// One message from Open Orbital, as the app needs it.
public enum StreamEvent: Equatable, Sendable {
    /// The answer to the hello; it comes again when a device comes or goes, or the recipe changed.
    case hello(version: Int, devices: [StreamDevice], perDevice: Bool)
    /// A device's cap: the speed it holds until the next message. `device` is `StreamDevice.single` in version 1.
    case motion(device: String, StreamAxes)
    case active(Bool)
    case key(ExcavatorCommand, down: Bool)
    /// Open Orbital closes the connection (`bye`), or refused the hello (`error`): the reason.
    case goodbye(String)
}

/// Turns the stream's lines into events. Pure: bytes in, events out.
public struct StreamParser: Sendable {
    /// A received line longer than this is not a message: it is dropped. Lines are at most 4,096 bytes, except the
    /// answer to the hello, which can be longer when it lists many devices: it is read whole.
    public static let maxLine = 65_536
    /// The longest line this app may send.
    public static let maxSentLine = 4096
    /// The largest value of an axis: a full deflection times the highest speed a user can choose.
    public static let maxValue = 4.0

    /// The granted axes, in the order of `v`, from the last answer. Nil until the answer came.
    public private(set) var axes: [String]?
    public private(set) var perDevice = false
    /// What the last answer granted besides movement (`keys`, `blocks`).
    public private(set) var grants = StreamGrants()
    /// The stream's version the last answer speaks (1 until an answer says more): a `show`'s `tone` and `icon` need 2.
    public private(set) var version = 1
    private var pending = Data()
    private var skipping = false

    public init() {}

    /// Feeds received bytes; returns the events of every complete line. Motion is a state: of the motion messages in one
    /// read only the newest of each device counts, so an app that was slow to read moves on from now.
    public mutating func feed(_ data: Data) -> [StreamEvent] {
        pending.append(data)
        var events: [StreamEvent] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<newline]
            pending = Data(pending[pending.index(after: newline)...])
            if skipping { skipping = false; continue }          // the tail of an over-long line
            if line.count <= Self.maxLine, let event = parse(line: Data(line)) { events.append(event) }
        }
        if pending.count > Self.maxLine { pending = Data(); skipping = true }
        var newest: [String: Int] = [:]
        for (index, event) in events.enumerated() { if case .motion(let device, _) = event { newest[device] = index } }
        return events.enumerated().filter { index, event in
            if case .motion(let device, _) = event { return newest[device] == index }
            return true
        }.map(\.element)
    }

    /// One line. Unknown or malformed messages give nil (a later version may add messages).
    public mutating func parse(line: Data) -> StreamEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = object["t"] as? String else { return nil }
        switch type {
        case "hello":
            let version = (object["stream"] as? NSNumber)?.intValue ?? 1
            self.version = version
            let granted = object["granted"] as? [String: Any] ?? [:]
            axes = granted["axes"] as? [String] ?? []
            perDevice = version >= 2 && granted["devices"] as? Bool == true
            grants = StreamGrants(keys: granted["keys"] as? Bool == true, blocks: granted["blocks"] as? Bool == true)
            var devices: [StreamDevice] = []
            if perDevice {
                for item in object["devices"] as? [Any] ?? [] {
                    guard let item = item as? [String: Any], let id = item["id"] as? String, !id.isEmpty,
                          !devices.contains(where: { $0.id == id }) else { continue }
                    devices.append(StreamDevice(id: id, name: String((item["name"] as? String ?? id).prefix(64))))
                }
            } else if !(axes ?? []).isEmpty {
                let name = (object["device"] as? [String: Any])?["name"] as? String ?? ""
                devices = [StreamDevice(id: StreamDevice.single, name: String(name.prefix(64)))]
            }
            return .hello(version: version, devices: devices, perDevice: perDevice)
        case "motion":
            guard let axes, object["dt"].flatMap(number) != nil, let v = object["v"] as? [Any], v.count == axes.count else { return nil }
            var values = StreamAxes()
            for (axis, raw) in zip(axes, v) {
                guard let value = number(raw) else { return nil }
                let clamped = min(max(value, -Self.maxValue), Self.maxValue)
                switch axis {
                case "x": values.x = clamped
                case "y": values.y = clamped
                case "z": values.z = clamped
                case "rx": values.rx = clamped
                case "ry": values.ry = clamped
                case "rz": values.rz = clamped
                default: break
                }
            }
            let device = perDevice ? (object["d"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? StreamDevice.single : StreamDevice.single
            return .motion(device: device, values)
        case "active":
            guard let on = object["on"] as? Bool else { return nil }
            return .active(on)
        case "key":
            guard let down = object["down"] as? Bool, let id = object["id"] as? String, id.hasPrefix("excavator.") else { return nil }
            return ExcavatorCommand(rawValue: String(id.dropFirst("excavator.".count))).map { .key($0, down: down) }
        case "bye": return .goodbye(object["why"] as? String ?? "bye")
        case "error": return .goodbye(object["code"] as? String ?? "error")
        default: return nil                                     // `filter` and later messages: not needed
        }
    }

    private func number(_ value: Any?) -> Double? {
        // A JSON true/false also reads as an NSNumber: only real numbers count.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }
}

/// The speed each device's cap holds. Pure: events and the time in, speeds out.
///
/// A value is held until the next message, and becomes zero when a rest message comes, when the device leaves the list,
/// when `active` goes off, on disconnect, and when no message came for that device for `timeout` after one that was not
/// zero (the stream's rule for machines).
public struct DeviceSpeeds: Sendable {
    public static let timeout = 0.25

    /// The devices of the last answer, in its order; a device that sends without being listed is added at the end.
    public private(set) var devices: [StreamDevice] = []
    private var values: [String: StreamAxes] = [:]
    private var lastMessage: [String: TimeInterval] = [:]

    public init() {}

    public mutating func apply(_ event: StreamEvent, now: TimeInterval) {
        switch event {
        case .hello(_, let list, _):
            devices = list
            for id in values.keys where !list.contains(where: { $0.id == id }) { values[id] = nil; lastMessage[id] = nil }
        case .motion(let id, let axes):
            if !devices.contains(where: { $0.id == id }) { devices.append(StreamDevice(id: id, name: id)) }
            values[id] = axes.isZero ? nil : axes
            lastMessage[id] = now
        case .active(let on):
            if !on { values = [:] }
        case .goodbye: disconnected()
        case .key: break
        }
    }

    /// The connection closed: nothing is held, and no device is known.
    public mutating func disconnected() {
        devices = []; values = [:]; lastMessage = [:]
    }

    /// A device's speed now: zero once its messages stopped for `timeout`.
    public mutating func speed(of id: String, now: TimeInterval) -> StreamAxes {
        guard let value = values[id] else { return .zero }
        if now - (lastMessage[id] ?? -.infinity) > Self.timeout { values[id] = nil; return .zero }
        return value
    }
}

/// What an answer granted besides movement. Open Orbital refuses a line the app was not granted, and closes the
/// connection after 20 refusals in 10 seconds (`bye` with `limit`), so the app sends only what it was granted.
///
/// `blocks` allows `show` (the live blocks). `keys` is granted when the app's recipe has commands sent over the stream:
/// it is the sign that the demo's recipe is in use, and only then does the server know the modes (`context`) and the
/// commands (`unavailable`). An app approved for movement alone (no recipe added) gets neither.
public struct StreamGrants: Equatable, Sendable {
    public var keys = false, blocks = false
    public init(keys: Bool = false, blocks: Bool = false) { self.keys = keys; self.blocks = blocks }
    public static let all = StreamGrants(keys: true, blocks: true)

    /// Whether a line may be sent: `show` needs `blocks`, every other line the app sends (`context`, `unavailable`)
    /// needs `keys`.
    public func allows(_ line: String) -> Bool { line.contains(#""t":"show""#) ? blocks : keys }
}

/// What the app sends back, one line per key (a block, the mode, the grey commands). Only changes are sent, and each key
/// at most every `interval` seconds (or its own, longer one): the newest waits. A line that is not granted waits too, and
/// goes out (the newest) once an answer grants it. Pure.
///
/// **The warm-up.** Open Orbital accepts only what the demo's recipe, as the user has it installed, declares. A `show` for
/// a block the installed recipe lacks, or a `context` with modes it does not know, is refused, and the server says
/// nothing back for a refused line; so an answer's grants (`blocks`, `keys`) cannot tell an older recipe from the
/// current one, and nothing in the stream can tell the demo that its lines are being refused. The server counts the
/// refusals and closes the connection after 20 in 10 seconds (`bye` with `limit`; `StreamLimits.maxRefusals`,
/// `refusalWindow`). So for the first `warmUp` seconds after every answer the demo sends at most one line a second in
/// total. That is safe by arithmetic, not by hope, even if EVERY line were refused: at most 12 lines in 12 seconds
/// (at 0, 1, … 11 s), at most 10 of them in any 10 s window, both under 20. A warm-up alone cannot detect a refusal, it
/// only makes one harmless; once the normal rates start, an outdated recipe is caught by the safety net, the movement-only
/// mode after `bye` `limit` (`StreamInput`).
public struct Outbox: Sendable {
    public static let interval = 0.2
    /// How long after an answer the lines are spaced out, and the least gap between two lines in that time.
    public static let warmUp: TimeInterval = 12
    public static let warmGap: TimeInterval = 1
    /// The server's limit this warm-up stays under: refused lines in a window (`StreamLimits` in Open Orbital).
    public static let serverRefusalLimit = 20
    public static let serverRefusalWindow: TimeInterval = 10
    /// The first lines of the warm-up: the cargo block, then the mode. The rest follow in turn.
    private static let warmFirst = ["excavator.cargo", "context"]

    private var wanted: [String: String] = [:]
    private var every: [String: TimeInterval] = [:]
    private var order: [String] = []
    private var sent: [String: String] = [:]
    private var sentAt: [String: TimeInterval] = [:]
    private var warmFrom: TimeInterval?
    private var warmLast: TimeInterval?

    public init() {}

    /// The line for a key; `every` makes that key wait longer between lines than `interval`.
    public mutating func set(_ key: String, _ line: String, every seconds: TimeInterval = Outbox.interval) {
        if wanted[key] == nil { order.append(key) }
        wanted[key] = line
        every[key] = max(seconds, Self.interval)
    }

    /// After an answer: everything is sent again (the server forgets blocks and modes when a connection closes). Given
    /// the time, the warm-up starts (see the type); without it the lines go at their normal rates.
    public mutating func resendAll(now: TimeInterval? = nil) {
        sent = [:]; sentAt = [:]
        warmFrom = now; warmLast = nil
    }

    /// The lines to send now, of those `grants` allows.
    public mutating func due(now: TimeInterval, grants: StreamGrants = .all) -> [String] {
        var ready: [String] = []
        for key in order {
            guard let line = wanted[key], line != sent[key] else { continue }
            guard grants.allows(line) else { sent[key] = nil; continue }           // not now: sent once it is granted
            guard now - (sentAt[key] ?? -.infinity) >= (every[key] ?? Self.interval) - 1e-9 else { continue }
            ready.append(key)
        }
        if let from = warmFrom, now - from < Self.warmUp {
            // At most one line a second in total: of the keys not sent yet the cargo block first, then the mode, then the
            // others; once all went out, in turn (the one that has waited longest, so a busy key cannot starve the rest).
            guard now - (warmLast ?? -.infinity) >= Self.warmGap - 1e-9 else { return [] }
            let sentAt = self.sentAt
            let rank: (String) -> Int = { key in
                sentAt[key] != nil ? Self.warmFirst.count + 1 : Self.warmFirst.firstIndex(of: key) ?? Self.warmFirst.count
            }
            guard let key = ready.min(by: { a, b in
                (rank(a), sentAt[a] ?? -.infinity) < (rank(b), sentAt[b] ?? -.infinity)
            }) else { return [] }
            ready = [key]
            warmLast = now
        }
        return ready.compactMap { key in
            guard let line = wanted[key] else { return nil }
            sent[key] = line; sentAt[key] = now
            return line
        }
    }
}

/// The lines the app sends. Each is valid JSON within the stream's limits.
public enum StreamLines {
    public static let hello = #"{"t":"hello","stream":2,"name":"Moon Excavator","profile":"axes","#
        + #""want":{"axes":["x","y","z","rx","ry","rz"],"keys":true,"rate":60,"blocks":true,"devices":true}}"#

    /// The cargo block: "Cargo 1 / 3" and a bar.
    public static func cargo(loaded: Int, of total: Int) -> String {
        let n = min(max(loaded, 0), total)
        return json(["t": "show", "kind": "excavator.cargo", "title": "Cargo \(n) / \(total)", "level": total > 0 ? Double(n) / Double(total) : 0])
    }

    /// The machine block: "Out 4.1 m · up 0.7 m" or "Driving · 0.8 m/s", and "Stopped" on its line when stopped.
    public static func machine(title: String, stopped: Bool) -> String {
        var object: [String: Any] = ["t": "show", "kind": "excavator.machine", "title": String(title.prefix(24))]
        if stopped { object["line"] = "Stopped — press Home" }
        return json(object)
    }

    /// A live block (SCREEN.md): `title`, `value` with `unit`, `line`, `level`; from version 2 of the stream on also `tone`
    /// (left out when neutral, the server's default) and `icon`. To a version-1 server the line goes without them.
    public static func show(_ kind: String, _ show: BlockShow, version: Int) -> String {
        var object: [String: Any] = ["t": "show", "kind": kind, "title": String(show.title.prefix(24))]
        if let value = show.value, value.isFinite { object["value"] = value }
        if let unit = show.unit, !unit.isEmpty { object["unit"] = String(unit.prefix(6)) }
        if let line = show.line, !line.isEmpty { object["line"] = String(line.prefix(40)) }
        if let level = show.level, level.isFinite { object["level"] = min(max(level, 0), 1) }
        if version >= 2 {
            if show.tone != .neutral { object["tone"] = show.tone.rawValue }
            if let icon = show.icon { object["icon"] = icon }
        }
        return json(object)
    }

    public static func context(_ ids: [String]) -> String { json(["t": "context", "ids": Array(ids.prefix(8))]) }

    public static func unavailable(_ commands: [String]) -> String { json(["t": "unavailable", "commands": commands]) }

    /// One JSON object, keys sorted. Numbers are written in their shortest exact form (`3.4`, not `3.3999999999999999`), so
    /// a line stays short and only changes when what it shows does.
    static func json(_ object: [String: Any]) -> String {
        func string(_ text: String) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)
            return String(decoding: data, as: UTF8.self)
        }
        func value(_ v: Any) -> String {
            switch v {
            case let b as Bool: return b ? "true" : "false"
            case let i as Int: return String(i)
            case let d as Double:
                guard d.isFinite else { return "0" }
                if d == d.rounded(), abs(d) < 1e15 { return String(Int(d)) }
                return "\(d)"
            case let s as String: return string(s)
            case let list as [Any]: return "[" + list.map(value).joined(separator: ",") + "]"
            case let dict as [String: Any]: return json(dict)
            default: return "null"
            }
        }
        return "{" + object.keys.sorted().map { string($0) + ":" + value(object[$0]!) }.joined(separator: ",") + "}"
    }
}

/// The connection to Open Orbital: connects, says hello, reads, and tries again every two seconds when it drops.
///
/// **Movement-only mode.** When Open Orbital closes the connection with `bye` `limit` (it refused too many lines: the
/// demo's recipe in Open Orbital is older than the demo), the demo reconnects, after the 10 s wait, and sends the hello and
/// then no `show`, `context` or `unavailable` at all, so nothing can be refused again and the connection stays up:
/// driving the machine is what matters. It leaves that mode when a later answer arrives on the same connection (Open
/// Orbital sends one when the app's recipe changes: the user added the new recipe), on `disconnect()` (Disconnect and
/// Connect), and on a new start of the app. A `limit` after leaving it puts the demo back.
@MainActor
public final class StreamInput {
    public enum State: Equatable, Sendable { case off, connecting, connected, waiting(String) }

    /// Where Open Orbital's socket is.
    public static var defaultPath: String { NSHomeDirectory() + "/Library/Application Support/OpenOrbital/motion.sock" }

    public private(set) var state: State = .off { didSet { if state != oldValue { onState?(state) } } }
    /// Every event, after the speeds took it.
    public var onEvent: ((StreamEvent) -> Void)?
    public var onState: ((State) -> Void)?
    /// The speed of each device's cap.
    public private(set) var speeds = DeviceSpeeds()
    /// The clock (seconds); tests give their own.
    public var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private var connection: NWConnection?
    private var parser = StreamParser()
    private var outbox = Outbox()
    private var retry: Timer?
    private var path: String?
    private var answers = 0

    /// Set by `bye` `limit`, until a later answer, `disconnect()` or a new start: nothing is sent but the hello.
    public private(set) var movementOnly = false
    /// How long to wait before reconnecting after `bye` `limit` (10 s; tests shorten it).
    public var limitDelay: TimeInterval = StreamInput.retry(after: "limit").delay

    public init() {}

    public var devices: [StreamDevice] { speeds.devices }

    public func speed(of id: String) -> StreamAxes { speeds.speed(of: id, now: clock()) }

    public func connect(path: String = StreamInput.defaultPath) {
        disconnect()
        self.path = path
        open()
    }

    public func disconnect() {
        path = nil
        retry?.invalidate(); retry = nil
        connection?.cancel(); connection = nil
        speeds.disconnected()
        movementOnly = false
        state = .off
    }

    /// What the device should show and know; sent when it changed and was granted, within the limits. Call it every
    /// frame. `every` keeps a busy key (the machine block) to fewer lines.
    public func send(_ key: String, _ line: String, every: TimeInterval = Outbox.interval) { outbox.set(key, line, every: every) }

    /// What the last answer granted: without the demo's recipe in Open Orbital, movement only; in movement-only mode
    /// after `bye` `limit`, nothing beyond movement whatever the answer says (it says yes to an outdated recipe too).
    public var grants: StreamGrants { movementOnly ? StreamGrants() : parser.grants }

    /// The stream's version of the last answer (1 before any): `StreamLines.show` sends `tone` and `icon` only to 2.
    public var version: Int { parser.version }

    /// After Open Orbital closed the connection: how long to wait before trying again, and what the window says.
    public static func retry(after goodbye: String?) -> (delay: TimeInterval, reason: String) {
        switch goodbye {
        case "limit"?: return (10, "Open Orbital closed the connection (too many messages)")
        case let why?: return (2, "Open Orbital closed the connection: \(why)")
        case nil: return (2, "Open Orbital closed the connection")
        }
    }

    /// Sends what is due and granted. Call it every frame.
    public func flush() {
        guard state == .connected, let connection else { return }
        for line in outbox.due(now: clock(), grants: grants) {
            connection.send(content: Data((line + "\n").utf8), completion: .contentProcessed { _ in })
        }
    }

    private func open() {
        guard let path else { return }
        let connection = NWConnection(to: .unix(path: path), using: .tcp)
        self.connection = connection
        parser = StreamParser()
        answers = 0
        state = .connecting
        connection.stateUpdateHandler = { [weak self] newState in
            MainActor.assumeIsolated {
                guard let self, self.connection === connection else { return }
                switch newState {
                case .ready:
                    connection.send(content: Data((StreamLines.hello + "\n").utf8), completion: .contentProcessed { _ in })
                    self.receive(on: connection)
                case .waiting, .failed: self.dropped(connection, reason: "own screen mode is not running")
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, self.connection === connection else { return }
                var goodbye: String?
                if let data, !data.isEmpty {
                    for event in self.parser.feed(data) {
                        self.speeds.apply(event, now: self.clock())
                        switch event {
                        case .hello:
                            // Connected from the answer on: until then the user may still have to allow this app. Every
                            // answer may grant more (the recipe was added) or less: the current state goes out again,
                            // as far as it is granted now.
                            // A second answer on one connection means the app's recipe changed: leave movement-only mode.
                            self.answers += 1
                            if self.answers > 1 { self.movementOnly = false }
                            self.outbox.resendAll(now: self.clock())
                            self.state = .connected
                        case .goodbye(let why):
                            goodbye = why
                            if why == "limit" { self.movementOnly = true }
                        default: break
                        }
                        self.onEvent?(event)
                    }
                }
                if complete || error != nil || goodbye != nil {
                    let retry = Self.retry(after: goodbye)
                    self.dropped(connection, reason: retry.reason, after: goodbye == "limit" ? self.limitDelay : retry.delay)
                    return
                }
                self.receive(on: connection)
            }
        }
    }

    private func dropped(_ connection: NWConnection, reason: String, after delay: TimeInterval = 2) {
        connection.cancel()
        self.connection = nil
        speeds.disconnected()
        guard path != nil else { return }
        state = .waiting(reason)
        retry?.invalidate()
        retry = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.open() }
        }
    }
}
