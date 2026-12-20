import Foundation
import OpenOrbitalBridge

// `watch_device` and `stop_watching` (docs/history/DESIGN-mcp.md 3.10, 3.11; stage E6). The assistant only asks: a request waits
// here and as a line in the app's menu, and the user starts the session in the app's window, on the same `LearningSession`
// "Add a Device…" uses (never a second listener). This desk holds the request, the session's reports as the assistant
// receives them, and the end. It opens nothing and knows no device: the app feeds it the reports of the one device the
// user picked, and ends it.

/// What an assistant asked; shown quoted in the menu line and the window, never as the app's words.
public struct WatchRequest: Sendable, Equatable, Identifiable {
    /// `w-` and 64 random bits in hex.
    public let id: String
    /// The name the assistant gives itself, cleaned and cut.
    public let client: String
    /// Why it asks, in its own words, cleaned and cut.
    public let reason: String
    /// The vendor and product id of the device it hoped for (its `deviceRef`), when the app knew it: the window picks it first.
    public let hint: DeviceIDs?
    let hintRef: String?
    let made: TimeInterval
}

/// The device being watched, as the assistant sees it.
public struct WatchedDevice: Sendable, Equatable {
    public var vendorID: Int, productID: Int, usagePage: Int, usage: Int
    /// As the device gives it: untrusted.
    public var name: String
    public init(vendorID: Int, productID: Int, usagePage: Int, usage: Int, name: String) {
        self.vendorID = vendorID; self.productID = productID; self.usagePage = usagePage; self.usage = usage; self.name = name
    }
}

public final class WatchDesk: @unchecked Sendable {
    /// Why a session or request ended (`endedBecause`). Stable: assistants read them.
    public enum EndReason: String, Sendable {
        case stopped, timeUp, unplugged, assistantsOff, appQuit, declined, sleep, macLocked, refused, assistantGone, expired
    }

    /// The numbers of design 3.10.
    public static let reasonLimit = 200
    static let clientLimit = 60
    /// An unanswered request goes after this long; a decline keeps new requests away for as long.
    public static let requestLifetime: TimeInterval = 600
    public static let declineQuiet: TimeInterval = DeclineMemory.duration
    static let perAnswer = 200
    static let kept = 2000
    static let minPollGap: TimeInterval = 0.25
    /// A report id that changes more often than this in one second is motion (a cap, a wheel).
    static let motionPerSecond = 20
    /// Raw reports kept per report id for `decode`, and report ids followed at all.
    static let keptRaw = 2000
    static let maxReportIDs = 16
    /// No poll for this long while watching: the assistant is gone and the session ends.
    public static let idleEnd: TimeInterval = 60
    /// Ended sessions remembered, so a late poll hears why.
    static let rememberedEnds = 8

    private struct Change { var byte: Int; var from: UInt8; var to: UInt8 }
    private struct Event { var seq: Int; var ms: Int; var reportID: Int; var changes: [Change] }

    private struct Session {
        var request: WatchRequest
        var watching = false
        var device: WatchedDevice?
        var secondsLeft = 0
        var seq = 0
        var events: [Event] = []
        var dropped = 0
        var last: [Int: [UInt8]] = [:]
        var baselines: [Int: [UInt8]] = [:]
        var baselineSent: Set<Int> = []
        var recent: [Int: [(ms: Int, bytes: Set<Int>)]] = [:]
        var motion: [Int: (samples: Int, bytes: Set<Int>)] = [:]
        var raw: [Int: [[UInt8]]] = [:]
        var lastPoll: TimeInterval = -.infinity
        var lastSeen: TimeInterval = 0
    }

    private let clock: @Sendable () -> TimeInterval
    private let random: @Sendable () -> UInt64
    private let lock = NSLock()
    private var current: Session?
    private var ends: [(id: String, reason: EndReason)] = []
    private var quietUntil: TimeInterval = -.infinity
    private var isOpen = false
    private var lesson = false
    private let waiters = ChangeWaiters()
    private var listener: (@Sendable () -> Void)?
    private var stopper: (@Sendable (EndReason) -> Void)?

    public convenience init() {
        self.init(clock: { ProcessInfo.processInfo.systemUptime }, random: { .random(in: .min ... .max) })
    }

    init(clock: @escaping @Sendable () -> TimeInterval, random: @escaping @Sendable () -> UInt64 = { .random(in: .min ... .max) }) {
        self.clock = clock; self.random = random
    }

    // MARK: The app's side

    /// Called (on any thread) after the request or the session changed: the app redraws its menu and window.
    public func onChange(_ body: @escaping @Sendable () -> Void) { lock.withLock { listener = body } }
    /// Called (on any thread) when the session must end from this side (the assistant stopped it, or went away): the app
    /// stops its `LearningSession`.
    public func onStop(_ body: @escaping @Sendable (EndReason) -> Void) { lock.withLock { stopper = body } }

    /// The switch went on.
    public func open() { lock.withLock { isOpen = true } }

    /// The switch went off: a request goes, and a session ends.
    public func close() {
        let stop = lock.withLock { () -> Bool in
            isOpen = false
            guard current != nil else { return false }
            let watching = current?.watching == true
            finish(.assistantsOff)
            return watching
        }
        if stop { callStop(.assistantsOff) }
        told()
    }

    /// An "Add a Device…" lesson runs (true) or not: no request is taken meanwhile.
    public func lessonRuns(_ running: Bool) { lock.withLock { lesson = running } }

    /// The request that waits for the user; nil when none does (or a session runs).
    public var waiting: WatchRequest? {
        lock.withLock { expire(clock()); return current.flatMap { $0.watching ? nil : $0.request } }
    }

    /// The session that runs now.
    public var watching: (request: WatchRequest, device: WatchedDevice)? {
        lock.withLock { current.flatMap { session in session.watching ? session.device.map { (session.request, $0) } : nil } }
    }

    /// The user clicked Allow and the session listens: from now on reports count. False when the request is gone.
    @discardableResult
    public func began(_ id: String, device: WatchedDevice, secondsLeft: Int) -> Bool {
        let ok = lock.withLock { () -> Bool in
            expire(clock())
            guard current?.request.id == id, current?.watching == false else { return false }
            current?.watching = true
            current?.device = device
            current?.secondsLeft = secondsLeft
            current?.lastSeen = clock()
            return true
        }
        if ok { waiters.wakeAll(); told() }
        return ok
    }

    /// The user clicked Don't Allow: no new request is taken for ten minutes.
    public func declined(_ id: String) {
        lock.withLock {
            guard current?.request.id == id, current?.watching == false else { return }
            quietUntil = clock() + Self.declineQuiet
            finish(.declined)
        }
        told()
    }

    /// The time left, as the window shows it.
    public func update(secondsLeft: Int) { lock.withLock { if current?.watching == true { current?.secondsLeft = secondsLeft } } }

    /// The session ended in the app (Stop, time up, unplugged, sleep…). The first reason given counts.
    public func ended(_ reason: EndReason) {
        lock.withLock { if current?.watching == true { finish(reason) } }
        told()
    }

    /// True once nothing polled for `idleEnd` seconds while watching; the session is then ended as `assistantGone`.
    public func endIfAssistantGone() -> Bool {
        let gone = lock.withLock { () -> Bool in
            guard let session = current, session.watching, clock() - max(session.lastPoll, session.lastSeen) >= Self.idleEnd else { return false }
            finish(.assistantGone)
            return true
        }
        if gone { told() }
        return gone
    }

    /// One report of the watched device, byte 0 its id (or 0), and the milliseconds since the session started.
    public func report(_ bytes: [UInt8], ms: Int) {
        let changed = lock.withLock { () -> Bool in
            guard current?.watching == true, let first = bytes.first else { return false }
            return take(bytes, id: Int(first), ms: ms)
        }
        if changed { waiters.wakeAll() }
    }

    /// The last changes as the assistant receives them, newest last (the window shows them).
    public func lastChanges(_ count: Int = 20) -> [String] {
        lock.withLock {
            (current?.events.suffix(count) ?? []).map { event in
                "#\(event.seq) report \(event.reportID): " + event.changes.map { String(format: "byte %d 0x%02X→0x%02X", $0.byte, $0.from, $0.to) }.joined(separator: ", ")
            }
        }
    }

    // MARK: The assistant's side

    /// `watch_device`: a new request without `watchId`, else the state of that one.
    func poll(_ args: JSONObject, client: String, hint: (ref: String, ids: DeviceIDs)?, waitMs: Int) async -> Result<JSONValue, BridgeError> {
        let id: String
        if let given = args["watchId"]?.stringValue {
            id = given
            let checked: BridgeError? = lock.withLock {
                let now = clock()
                expire(now)
                guard current?.request.id == id else { return ends.contains { $0.id == id } ? nil : BridgeError("unknownWatch") }
                if let last = current?.lastPoll, now - last < Self.minPollGap { return BridgeError("rateLimited", ["seconds": 1]) }
                current?.lastPoll = now
                return nil
            }
            if let checked { return .failure(checked) }
        } else {
            let reason = args["reason"]?.stringValue.map { UntrustedText.clean($0, limit: Self.reasonLimit).text.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            guard !reason.isEmpty, (args["reason"]?.stringValue?.unicodeScalars.count ?? 0) <= Self.reasonLimit else {
                return .failure(BridgeError("badArguments", ["argument": "reason"]))
            }
            let made: Result<String, BridgeError> = lock.withLock {
                let now = clock()
                expire(now)
                guard isOpen else { return .failure(BridgeError("assistantsOff")) }
                if current != nil { return .failure(BridgeError("sessionBusy")) }
                if lesson { return .failure(BridgeError("addingDevice")) }
                if now < quietUntil { return .failure(BridgeError("notAskedAgain", ["seconds": .int(Int((quietUntil - now).rounded(.up)))])) }
                let made = String(format: "w-%016llx", random())
                let name = UntrustedText.clean(client, limit: Self.clientLimit).text
                current = Session(request: WatchRequest(id: made, client: name, reason: reason, hint: hint?.ids, hintRef: hint?.ref, made: now))
                current?.lastPoll = now
                return .success(made)
            }
            switch made {
            case .failure(let error): return .failure(error)
            case .success(let made): id = made
            }
            told()
        }
        let after = args["after"]?.intValue ?? 0
        if waitMs > 0, lock.withLock({ shouldWait(id, after: after) }) {
            await waiters.wait(ms: waitMs) { [weak self] in self?.lock.withLock { self?.shouldWait(id, after: after) } ?? false }
        }
        return lock.withLock { answer(id, after: after, decode: args["decode"]?.arrayValue ?? []) }
    }

    /// `stop_watching`.
    func stop(_ id: String) -> Result<JSONValue, BridgeError> {
        let (result, stop): (Result<JSONValue, BridgeError>, Bool) = lock.withLock {
            if current?.request.id == id {
                let watching = current?.watching == true
                finish(.stopped)
                return (.success(["state": "ended", "endedBecause": "stopped"]), watching)
            }
            if let end = ends.first(where: { $0.id == id }) { return (.success(["state": "ended", "endedBecause": .string(end.reason.rawValue)]), false) }
            return (.failure(BridgeError("unknownWatch")), false)
        }
        if stop { callStop(.stopped) }
        if case .success = result { told() }
        return result
    }

    /// What a poll would answer now, without waiting or counting as a poll (tests, and the window's own view).
    func peek(_ id: String, after: Int = 0) -> Result<JSONValue, BridgeError> { lock.withLock { answer(id, after: after, decode: [], counts: false) } }
    /// Assistants waiting for an answer now (tests).
    var waiterCount: Int { waiters.count }

    /// The state for `get_status`: none, requested or watching.
    var state: String { lock.withLock { current.map { $0.watching ? "watching" : "requested" } ?? "none" } }

    // MARK: With the lock held

    private func shouldWait(_ id: String, after: Int) -> Bool {
        guard let session = current, session.request.id == id else { return false }
        return !session.watching || session.events.last.map { $0.seq <= after } ?? true
    }

    /// `counts`: a real poll, after which the baselines sent and the motion summed up are not sent again.
    private func answer(_ id: String, after: Int, decode: [JSONValue], counts: Bool = true) -> Result<JSONValue, BridgeError> {
        guard current?.request.id == id, var session = current else {
            guard let end = ends.first(where: { $0.id == id }) else { return .failure(BridgeError("unknownWatch")) }
            return .success(["state": "ended", "watchId": .string(id), "endedBecause": .string(end.reason.rawValue)])
        }
        guard session.watching, let device = session.device else { return .success(["state": "waitingForUser", "watchId": .string(id)]) }
        let shown = Array(session.events.lazy.filter { $0.seq > after }.prefix(Self.perAnswer))
        var deviceObject: JSONObject = ["vendorId": HostServices.hex4(device.vendorID), "productId": HostServices.hex4(device.productID),
                                        "usagePage": HostServices.hex4(device.usagePage), "usage": HostServices.hex4(device.usage),
                                        "name": UntrustedText.wrap(device.name, limit: UntrustedText.deviceNameLimit)]
        if let ref = session.request.hintRef, session.request.hint == DeviceIDs(vendorID: device.vendorID, productID: device.productID) {
            deviceObject["deviceRef"] = .string(ref)
        }
        let newBaselines = session.baselines.keys.sorted().filter { !session.baselineSent.contains($0) }
        session.baselineSent.formUnion(newBaselines)
        let motion = session.motion.keys.sorted().map { id -> JSONValue in
            let item = session.motion[id]!
            return ["reportId": .int(id), "samples": .int(item.samples), "changingBytes": .array(item.bytes.sorted().map { .int($0) })]
        }
        session.motion = [:]
        if counts { current = session }
        return .success([
            "state": "watching", "watchId": .string(id), "endsInSeconds": .int(session.secondsLeft),
            "cursor": .int(shown.last?.seq ?? max(after, session.seq)), "device": .object(deviceObject),
            "baseline": .array(newBaselines.map { id in
                let bytes = session.baselines[id]!
                return ["reportId": .int(id), "length": .int(bytes.count), "bytes": .string(bytes.map { String(format: "%02X", $0) }.joined(separator: " "))]
            }),
            "events": .array(shown.map { event in
                ["seq": .int(event.seq), "ms": .int(event.ms), "reportId": .int(event.reportID), "changes": .array(event.changes.map { change in
                    let bits = (0..<8).filter { (change.from ^ change.to) >> $0 & 1 == 1 }
                    return ["byte": .int(change.byte), "from": .string(String(format: "0x%02X", change.from)), "to": .string(String(format: "0x%02X", change.to)),
                            "bits": .array(bits.map { ["bit": .int($0), "value": .int(Int(change.to >> $0 & 1))] })]
                })]
            }),
            "motion": .array(motion),
            "decoded": .array(decode.compactMap { decoded($0, session) }),
            "dropped": .int(session.dropped),
        ])
    }

    /// One `decode` guess over the kept reports of its id: min, max and last; nil when it does not fit.
    private func decoded(_ spec: JSONValue, _ session: Session) -> JSONValue? {
        guard let reportID = spec["reportId"]?.intValue, let byte = spec["byte"]?.intValue, let size = spec["size"]?.intValue,
              [1, 2, 4].contains(size), let signed = spec["signed"]?.boolValue, byte >= 1 else { return nil }
        let big = spec["order"]?.stringValue == "big"
        let values = (session.raw[reportID] ?? []).compactMap { bytes -> Int? in
            guard byte + size <= bytes.count else { return nil }
            var value = 0
            for index in 0..<size { value |= Int(bytes[byte + (big ? size - 1 - index : index)]) << (8 * index) }
            if signed, value >> (8 * size - 1) & 1 == 1 { value -= 1 << (8 * size) }
            return value
        }
        var object: JSONObject = ["reportId": .int(reportID), "byte": .int(byte), "size": .int(size), "signed": .bool(signed),
                                  "order": .string(big ? "big" : "little"), "samples": .int(values.count)]
        if let low = values.min(), let high = values.max(), let last = values.last { object["min"] = .int(low); object["max"] = .int(high); object["last"] = .int(last) }
        return .object(object)
    }

    /// A report: the first of its id is the baseline; later ones are compared byte by byte. True when something changed.
    private func take(_ bytes: [UInt8], id: Int, ms: Int) -> Bool {
        guard var session = current else { return false }
        defer { current = session }
        guard let previous = session.last[id] else {
            guard session.last.count < Self.maxReportIDs else { return false }
            session.last[id] = bytes; session.baselines[id] = bytes; session.raw[id] = [bytes]
            return true
        }
        session.last[id] = bytes
        var raw = session.raw[id] ?? []
        raw.append(bytes)
        if raw.count > Self.keptRaw { raw.removeFirst(raw.count - Self.keptRaw) }
        session.raw[id] = raw
        var changes: [Change] = []
        for index in 1..<max(previous.count, bytes.count, 1) {
            let from = index < previous.count ? previous[index] : 0, to = index < bytes.count ? bytes[index] : 0
            if from != to { changes.append(Change(byte: index, from: from, to: to)) }
        }
        guard !changes.isEmpty else { return false }
        var recent = (session.recent[id] ?? []).filter { ms - $0.ms < 1000 }
        let earlier = recent.reduce(into: Set<Int>()) { $0.formUnion($1.bytes) }
        recent.append((ms, Set(changes.map(\.byte))))
        session.recent[id] = recent
        if recent.count > Self.motionPerSecond {
            // Motion: summed up. A byte that did not change in the last second still looks like a key, and is listed.
            var item = session.motion[id] ?? (0, [])
            item.samples += 1
            item.bytes.formUnion(changes.map(\.byte).filter(earlier.contains))
            session.motion[id] = item
            changes.removeAll { earlier.contains($0.byte) }
            guard !changes.isEmpty else { return true }
        }
        session.seq += 1
        session.events.append(Event(seq: session.seq, ms: ms, reportID: id, changes: changes))
        if session.events.count > Self.kept { session.dropped += session.events.count - Self.kept; session.events.removeFirst(session.events.count - Self.kept) }
        return true
    }

    private func expire(_ now: TimeInterval) {
        if let session = current, !session.watching, now - session.request.made >= Self.requestLifetime { finish(.expired) }
    }

    private func finish(_ reason: EndReason) {
        guard let session = current else { return }
        ends.insert((session.request.id, reason), at: 0)
        ends = Array(ends.prefix(Self.rememberedEnds))
        current = nil
        waiters.wakeAll()
    }

    private func told() { lock.withLock { listener }?() }
    private func callStop(_ reason: EndReason) { lock.withLock { stopper }?(reason) }
}

/// Assistants waiting for a change, each until it comes, its time is up or its request is cancelled.
final class ChangeWaiters: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [UInt64: CheckedContinuation<Void, Never>] = [:]
    private var last: UInt64 = 0

    /// Returns after a change (`wakeAll`), after `ms`, or at once when `stillWaits` is false when it would start.
    func wait(ms: Int, stillWaits: @escaping @Sendable () -> Bool) async {
        let number = lock.withLock { () -> UInt64 in last += 1; return last }
        await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                let now = lock.withLock { () -> Bool in
                    guard !Task.isCancelled else { return true }
                    waiting[number] = done
                    return false
                }
                if now { done.resume(); return }
                // Asked again once registered: a change between the first check and now must not be missed.
                if !stillWaits() { wake(number); return }
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                    self?.wake(number)
                }
            }
        } onCancel: { wake(number) }
    }

    func wakeAll() {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { waiting = [:] }
            return Array(waiting.values)
        }
        for item in all { item.resume() }
    }

    private func wake(_ number: UInt64) { lock.withLock { waiting.removeValue(forKey: number) }?.resume() }

    /// Assistants waiting now (tests).
    var count: Int { lock.withLock { waiting.count } }
}
