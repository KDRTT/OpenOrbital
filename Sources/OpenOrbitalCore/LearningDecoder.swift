import Foundation

// "Add a Device…": finds out which bit or code of a device's reports is which key (docs/history/DESIGN-device-recipe.md, "Stage D,
// part 2"). Pure: raw reports and a clock in, keys going down and up out. Bytes are counted as a recipe counts them, the
// report id (or a 0) as byte 0.
//
// The device's own descriptor says most of it: a one-bit field is a key's bit, an array field holds key codes, padding is
// nothing, a wider field is an axis. A vendor's own fields say nothing ("a byte"); there a key is a byte that changes and
// then stays, and a byte that keeps changing is a cap.

/// Where one key is in the device's reports.
public enum KeySource: Hashable, Sendable {
    case bit(report: Int, byte: Int, bit: Int)
    /// A byte that holds the code of the key that is down.
    case code(report: Int, byte: Int, value: Int)

    public var report: Int { switch self { case .bit(let report, _, _), .code(let report, _, _): report } }
}

public struct LearningDecoder: Sendable {
    public enum Event: Hashable, Sendable {
        case down(KeySource)
        case up(KeySource)
        /// What was taken for a key's bit is a code after all (a third key showed it): the same key under its new name.
        case renamed(KeySource, to: KeySource)
    }

    /// What a byte of a report is.
    enum Role: Hashable, Sendable {
        /// Part of an axis or of padding: no key is in it.
        case nothing
        /// Bits of keys, as the descriptor says; the mask holds the bits that are keys.
        case bits(mask: UInt8)
        case code
        /// The descriptor doesn't say: found out from what it does.
        case unknown(Guess)
    }
    enum Guess: Hashable, Sendable {
        case none
        /// Bits so far; `sure` once two were down together.
        case bits(sure: Bool)
        case code
        case motion
    }

    /// How long a byte the descriptor says nothing about must stay the same to be a key (a cap keeps changing).
    public static let settle: TimeInterval = 0.06
    /// Unknown bytes changing in one report from which they are a movement, not keys.
    static let motionBytes = 3

    private var roles: [Int: [Int: Role]] = [:]
    private var known: Set<Int> = []
    /// The last value of each byte that was taken in, per report.
    private var taken: [Int: [Int: UInt8]] = [:]
    private struct Change: Sendable { var value: UInt8; var since: TimeInterval; var tapped = false }
    /// Unknown bytes that changed and have not stayed the same for long enough.
    private var waiting: [Int: [Int: Change]] = [:]
    /// The keys down now, in the order they went down.
    public private(set) var held: [KeySource] = []

    /// The most places of fields looked at in all: a hostile descriptor must not hold the main thread at Start.
    static let maxPlaces = 4_096
    /// How many places of fields `init` looked at (tests: the work is bounded).
    private(set) var setupSteps = 0

    public init(_ descriptor: HIDDescriptor?) {
        guard let descriptor else { return }
        var places = 0
        fields: for field in descriptor.fields {
            known.insert(field.reportID)
            guard field.size > 0, field.firstBit < 63 * 8 else { continue }             // a recipe reads bytes 1 to 63
            for index in 0..<field.count {
                let bit = field.firstBit + index * field.size, byte = 1 + bit / 8
                guard byte < 64 else { break }
                places += 1; setupSteps = places
                guard places <= Self.maxPlaces else { break fields }
                let role: Role
                if field.isConstant { role = .nothing }
                else if field.size == 1 { role = .bits(mask: 1 << UInt8(bit % 8)) }
                else if field.size == 8, bit % 8 == 0, field.page >= 0xFF00 { role = .unknown(.none) }
                // The first place of an array holds a single key; the rest are for more keys at once.
                else if !field.isVariable, index == 0, bit % 8 == 0, field.size == 8 || field.size == 16 { role = .code }
                else { role = .nothing }
                for n in 0..<min(max(1, (field.size + 7) / 8), 64 - byte) { merge(n == 0 ? role : .nothing, field.reportID, byte + n) }
            }
        }
    }

    private mutating func merge(_ role: Role, _ report: Int, _ byte: Int) {
        if case .bits(let mask) = role, case .bits(let before)? = roles[report]?[byte] { roles[report]![byte] = .bits(mask: mask | before); return }
        // Padding bits beside keys' bits in one byte change nothing.
        if role == .nothing, roles[report]?[byte] != nil { return }
        if case .bits = role, roles[report]?[byte] == .nothing { roles[report]![byte] = role; return }
        roles[report, default: [:]][byte] = role
    }

    private func role(_ report: Int, _ byte: Int) -> Role { roles[report]?[byte] ?? (known.contains(report) ? .nothing : .unknown(.none)) }

    /// One report with its id (or a 0) as byte 0.
    public mutating func read(_ bytes: [UInt8], at time: TimeInterval) -> [Event] {
        guard let id = bytes.first.map(Int.init), bytes.count > 1 else { return [] }
        var events = confirm(at: time)
        var changed: [Int] = []
        for byte in 1..<min(bytes.count, 64) {
            let value = bytes[byte]
            switch role(id, byte) {
            case .nothing, .unknown(.motion): continue
            case .bits(let mask): events += take(value & mask, id, byte)
            case .code: events += take(value, id, byte)
            case .unknown:
                let last = waiting[id]?[byte]?.value ?? taken[id]?[byte] ?? 0
                if value != last { changed.append(byte) }
            }
        }
        if changed.count >= Self.motionBytes {
            for byte in changed { setMotion(id, byte, &events) }
            return events
        }
        for byte in changed {
            let value = bytes[byte], before = taken[id]?[byte] ?? 0
            if let change = waiting[id]?[byte] {
                // Changed again before it settled: back to what it was is a quick tap, anything else a movement.
                if value == before { events += take(change.value, id, byte); events += take(value, id, byte); waiting[id]![byte] = nil }
                else { setMotion(id, byte, &events) }
            } else if value == 0 || value & before == value {
                events += take(value, id, byte)                                          // only releases: nothing to wait for
            } else {
                waiting[id, default: [:]][byte] = Change(value: value, since: time)
            }
        }
        return events
    }

    /// Time passed: a byte that stayed as it is becomes a key.
    public mutating func tick(at time: TimeInterval) -> [Event] { confirm(at: time) }

    /// Listening stopped: nothing is down any more.
    public mutating func release() { held = []; taken = [:]; waiting = [:] }

    private mutating func confirm(at time: TimeInterval) -> [Event] {
        var events: [Event] = []
        for (id, changes) in waiting.sorted(by: { $0.key < $1.key }) {
            for (byte, change) in changes.sorted(by: { $0.key < $1.key }) where time - change.since >= Self.settle {
                waiting[id]![byte] = nil
                events += take(change.value, id, byte)
            }
        }
        return events
    }

    private mutating func setMotion(_ id: Int, _ byte: Int, _ events: inout [Event]) {
        waiting[id]?[byte] = nil
        taken[id]?[byte] = nil
        roles[id, default: [:]][byte] = .unknown(.motion)
        for source in held where Self.place(source) == (id, byte) { events.append(.up(source)) }
        held.removeAll { Self.place($0) == (id, byte) }
    }

    private static func place(_ source: KeySource) -> (Int, Int) {
        switch source { case .bit(let report, let byte, _), .code(let report, let byte, _): (report, byte) }
    }

    /// The byte has this value now: which keys went up and down.
    private mutating func take(_ value: UInt8, _ id: Int, _ byte: Int) -> [Event] {
        let before = taken[id]?[byte] ?? 0
        guard value != before else { return [] }
        taken[id, default: [:]][byte] = value
        var events: [Event] = []
        var isCode = role(id, byte) == .code || role(id, byte) == .unknown(.code)
        if case .unknown(let guess) = role(id, byte) {
            let added = value & ~before
            if guess != .code, guess != .bits(sure: true), before == 0, added.nonzeroBitCount > 1 {
                // Several bits at once from nothing is one code, unless bits were seen together before. The keys found in
                // this byte so far were codes with one bit.
                isCode = true
                roles[id, default: [:]][byte] = .unknown(.code)
                events += (0..<8).map { .renamed(.bit(report: id, byte: byte, bit: $0), to: .code(report: id, byte: byte, value: 1 << $0)) }
            } else if guess == .none || guess == .bits(sure: false) {
                roles[id, default: [:]][byte] = .unknown(.bits(sure: before != 0 && added != 0 && value & before == before))
            }
        }
        func sources(_ value: UInt8) -> [KeySource] {
            if isCode { return value == 0 ? [] : [.code(report: id, byte: byte, value: Int(value))] }
            return (0..<8).filter { value & (1 << UInt8($0)) != 0 }.map { .bit(report: id, byte: byte, bit: $0) }
        }
        let now = sources(value)
        for source in sources(before) where !now.contains(source) { events.append(.up(source)); held.removeAll { $0 == source } }
        for source in now where !held.contains(source) { events.append(.down(source)); held.append(source) }
        return events
    }
}
