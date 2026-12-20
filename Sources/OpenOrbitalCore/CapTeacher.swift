import Foundation

// "Add a Device…": finds out which bytes of a device's reports are which movement of its cap
// (docs/history/DESIGN-device-recipe.md, "Stage D, part 2"). Pure: raw reports in, one answer per movement out.
//
// The user makes one movement and lets go. Every possible number in the reports is followed; the one that moved most
// is the axis. The descriptor names the numbers when it can (size, sign, range, and often the axis itself); in a vendor's
// own bytes the numbers are found by how smoothly they run.

/// The six movements, in the order they are asked. Each is the positive or the negative end of one axis in the device
/// frame (`CapAxis`: x right, y towards the user, z down; pitch, roll and yaw as the Enterprise was measured,
/// `docs/enterprise-motion.json`).
public enum CapMovement: String, CaseIterable, Hashable, Sendable {
    case right, away, up, tiltAway, tiltRight, turn

    public var axis: CapAxis {
        switch self { case .right: .x; case .away: .y; case .up: .z; case .tiltAway: .pitch; case .tiltRight: .roll; case .turn: .yaw }
    }
    /// The sign of the axis when this movement is made.
    var sign: Int { self == .right || self == .turn ? 1 : -1 }
    /// The axis's usage on the Generic Desktop page (X, Y, Z, Rx, Ry, Rz).
    var usage: Int { 0x30 + axis.index }
}

/// Where a number is in the device's reports.
public struct AxisSource: Hashable, Sendable {
    public var report: Int
    public var byte: Int
    public var size: Int
    public var signed: Bool
    public var big: Bool

    func value(_ bytes: [UInt8]) -> Int? {
        guard byte + size <= bytes.count else { return nil }
        var value = 0
        for n in 0..<size { value = value << 8 | Int(bytes[big ? byte + n : byte + size - 1 - n]) }
        return signed && value >> (8 * size - 1) & 1 == 1 ? value - 1 << (8 * size) : value
    }
    func overlaps(_ other: AxisSource) -> Bool { report == other.report && byte < other.byte + other.size && other.byte < byte + size }
}

/// One movement of the cap, learned.
public struct TaughtAxis: Hashable, Sendable {
    public var source: AxisSource
    /// The raw value at full push.
    public var full: Int
    /// The raw value runs the other way than the device frame.
    public var invert: Bool

    /// How far the movement it was learned for is made now, −1…1.
    public func push(_ movement: CapMovement, _ bytes: [UInt8]) -> Double? {
        source.value(bytes).map { max(-1, min(1, Double($0 * (invert ? -1 : 1) * movement.sign) / Double(max(full, 1)))) }
    }
}

public struct CapTeacher: Sendable {
    public enum Outcome: Hashable, Sendable {
        case learned(TaughtAxis)
        /// Two numbers moved about as much.
        case unclear
        /// The number that moved is another movement's already.
        case same(CapMovement)
    }

    /// The second number may move this share of the strongest before the movement is unclear.
    static let clear = 0.6
    /// A number counts as moved from this share of its declared range, or this raw value when none is declared.
    static let leastShare = 0.3, leastRaw = 16
    /// At rest: within this share of the peak.
    static let rest = 0.1

    private struct Candidate { var source: AxisSource; var declared: Int?; var usage: HIDDescriptor.Usage? }
    /// What one possible number did since the movement was asked. Kept per report as it comes, so a report costs the same
    /// however long the movement takes.
    private struct Track { var peak = 0, now = 0, largestStep = 0
        mutating func add(_ value: Int) {
            largestStep = max(largestStep, abs(value - now))
            now = value
            if abs(value) > abs(peak) { peak = value }
        }
    }
    private var fields: [Candidate] = []
    private var known: Set<Int> = []
    /// Bytes of keys: never part of an axis.
    public var keyBytes: Set<Int> = []
    /// A byte of a report as one number, for the sets here.
    public static func place(_ report: Int, _ byte: Int) -> Int { report << 8 | byte }
    /// Of the declared numbers, in the order of `fields`.
    private var tracks: [Track] = []
    /// Of the possible numbers in vendor bytes: three for each byte of a report (`guesses`).
    private var guessTracks: [Int: [Track]] = [:]
    /// Bytes that held more than a sign (0 or 0xFF) in this movement, and the shortest report of each kind.
    private var alive: Set<Int> = [], lengths: [Int: Int] = [:]
    private var opaque: Set<Int> = []

    /// The most numbers the descriptor may name for the cap, and the most places of fields looked at in all: a hostile
    /// descriptor (thousands of fields of thousands of values) must not hold the main thread at Start.
    static let maxCandidates = 64, maxPlaces = 4_096
    /// How many places of fields `init` looked at (tests: the work is bounded).
    private(set) var setupSteps = 0

    public init(_ descriptor: HIDDescriptor?) {
        var places = 0
        fields: for field in descriptor?.fields ?? [] {
            known.insert(field.reportID)
            // A recipe reads bytes 1 to 63: only the values that start there are looked at.
            guard field.size > 0, field.firstBit < 63 * 8 else { continue }
            let reachable = min(field.count, (63 * 8 - field.firstBit + field.size - 1) / field.size)
            for index in 0..<reachable {
                places += 1; setupSteps = places
                guard places <= Self.maxPlaces, fields.count < Self.maxCandidates else { break fields }
                let bit = field.firstBit + index * field.size
                guard bit % 8 == 0, 1 + bit / 8 + field.size / 8 <= 64 else { continue }
                let byte = 1 + bit / 8
                if field.page >= 0xFF00, field.size == 8, !field.isConstant { opaque.insert(Self.place(field.reportID, byte)); continue }
                guard !field.isConstant, field.isVariable, [8, 16, 32].contains(field.size), field.logicalMaximum > 1 else { continue }
                fields.append(Candidate(source: AxisSource(report: field.reportID, byte: byte, size: field.size / 8, signed: field.logicalMinimum < 0, big: false),
                                        declared: max(field.logicalMaximum, -field.logicalMinimum), usage: field.usage(at: index)))
            }
        }
    }

    /// Forgets the movement being made (another one is asked).
    public mutating func reset() { tracks = Array(repeating: Track(), count: fields.count); guessTracks = [:]; alive = []; lengths = [:] }

    /// One report while `movement` is asked. An answer once the cap is back at rest, and nil until then.
    public mutating func read(_ bytes: [UInt8], for movement: CapMovement, taught: [CapMovement: TaughtAxis]) -> Outcome? {
        guard let id = bytes.first.map(Int.init), bytes.count > 1 else { return nil }
        follow(bytes, id)
        let moved = moves()
        guard let strongest = moved.max(by: { $0.share < $1.share }) else { return nil }
        // At rest: every number that moved is back near nothing, in the last report of its kind.
        for move in moved { guard abs(move.now) <= max(1, Int(Double(abs(move.peak)) * Self.rest)) else { return nil } }
        reset()
        var winner = strongest
        if let named = moved.first(where: { $0.usage == .init(page: 1, id: movement.usage) }), named.share >= Self.clear * strongest.share {
            winner = named                                          // the device itself calls this number the asked axis
        } else if moved.contains(where: { $0.source != strongest.source && $0.share >= Self.clear * strongest.share }) {
            return .unclear
        }
        if let other = taught.first(where: { $0.key != movement && $0.value.source.overlaps(winner.source) }) { return .same(other.key) }
        // A push of half the declared range is a full push of a cap that goes no further.
        let full = winner.declared.map { abs(winner.peak) * 2 >= $0 ? $0 : abs(winner.peak) } ?? abs(winner.peak)
        return .learned(TaughtAxis(source: winner.source, full: max(full, 1), invert: winner.peak.signum() != movement.sign))
    }

    /// How far the cap is pushed now for a movement not learned yet, 0…1 (the live bar).
    public func live() -> Double {
        moves().map { move in min(1, Double(abs(move.now)) / Double(move.declared ?? max(abs(move.peak), 100))) }.max() ?? 0
    }

    private struct Move { var source: AxisSource; var declared: Int?; var usage: HIDDescriptor.Usage?; var peak: Int; var now: Int; var share: Double }

    private mutating func follow(_ bytes: [UInt8], _ id: Int) {
        if tracks.count != fields.count { tracks = Array(repeating: Track(), count: fields.count) }
        for (index, candidate) in fields.enumerated() where candidate.source.report == id {
            if let value = candidate.source.value(bytes) { tracks[index].add(value) }
        }
        let length = min(bytes.count, 64)
        lengths[id] = min(lengths[id] ?? length, length)
        let opaque = (1..<length).filter { isOpaque(id, $0) }
        guard !opaque.isEmpty else { return }
        var guesses = guessTracks.removeValue(forKey: id) ?? Array(repeating: Track(), count: 3 * 64)
        for (index, byte) in opaque.enumerated() {
            let low = Int(bytes[byte])
            if low != 0, low != 0xFF { alive.insert(Self.place(id, byte)) }
            guesses[3 * byte].add(low >= 0x80 ? low - 0x100 : low)
            guard index + 1 < opaque.count, opaque[index + 1] == byte + 1 else { continue }
            let next = Int(bytes[byte + 1])
            func signed(_ value: Int) -> Int { value >= 0x8000 ? value - 0x10000 : value }
            guesses[3 * byte + 1].add(signed(next << 8 | low)); guesses[3 * byte + 2].add(signed(low << 8 | next))
        }
        guessTracks[id] = guesses
    }

    private func isOpaque(_ id: Int, _ byte: Int) -> Bool { (opaque.contains(Self.place(id, byte)) || !known.contains(id)) && !keyBytes.contains(Self.place(id, byte)) }

    /// What a number that starts at a byte can be: one byte, or two in either order.
    private static func guesses(_ id: Int, _ byte: Int) -> [AxisSource] {
        [AxisSource(report: id, byte: byte, size: 1, signed: true, big: false), AxisSource(report: id, byte: byte, size: 2, signed: true, big: false),
         AxisSource(report: id, byte: byte, size: 2, signed: true, big: true)]
    }

    /// The numbers that moved.
    private func moves() -> [Move] {
        var out: [Move] = []
        for (candidate, track) in zip(fields, tracks) {
            guard let declared = candidate.declared, Double(abs(track.peak)) >= Double(declared) * Self.leastShare else { continue }
            out.append(Move(source: candidate.source, declared: declared, usage: candidate.usage, peak: track.peak, now: track.now,
                            share: Double(abs(track.peak)) / Double(declared)))
        }
        for id in lengths.keys.sorted() { out += guessed(id) }
        // Numbers without a declared range are compared with each other by their raw size.
        if let largest = out.filter({ $0.declared == nil }).map({ abs($0.peak) }).max() {
            out = out.map { var move = $0; if move.declared == nil { move.share = Double(abs(move.peak)) / Double(largest) }; return move }
        }
        return out
    }

    /// The numbers in bytes the descriptor says nothing about: of one or two bytes, whichever runs smoothest.
    private func guessed(_ id: Int) -> [Move] {
        guard let tracks = guessTracks[id] else { return [] }
        var found: [(move: Move, score: Double)] = []
        for byte in 1..<max(lengths[id] ?? 1, 1) where alive.contains(Self.place(id, byte)) || alive.contains(Self.place(id, byte + 1)) {
            for (kind, source) in Self.guesses(id, byte).enumerated() {
                let track = tracks[3 * byte + kind]
                guard abs(track.peak) >= (source.size == 1 ? Self.leastRaw : 128) else { continue }
                // Two bytes are one number only when the lower one moves too (else it is the upper byte of something else).
                guard alive.contains(Self.place(id, source.big ? byte + 1 : byte)) else { continue }
                let score = Double(track.largestStep) / Double(abs(track.peak))
                guard score < 1.05 else { continue }                    // it jumps: not a number, or one read wrongly
                found.append((Move(source: source, peak: track.peak, now: track.now, share: 0), score))
            }
        }
        // The smoothest first; of two about as smooth, the longer number (its upper byte alone runs as smoothly).
        found.sort { a, b in
            let x = a.move.source, y = b.move.source
            let smooth = (Int(a.score * 5), Int(b.score * 5))
            if smooth.0 != smooth.1 { return smooth.0 < smooth.1 }
            if x.size != y.size { return x.size > y.size }
            return a.score != b.score ? a.score < b.score : (x.byte, x.big ? 1 : 0) < (y.byte, y.big ? 1 : 0)
        }
        var out: [Move] = []
        for item in found where !out.contains(where: { $0.source.overlaps(item.move.source) }) { out.append(item.move) }
        return out
    }

    /// The taught movements as a recipe should say them. A number that stayed small looks like one byte; when the byte beside
    /// it only ever held its sign, the number is two bytes long, and a harder push still fits. `seen`: the reports of the
    /// whole lesson.
    public static func settled(_ taught: [CapMovement: TaughtAxis], seen: [[UInt8]], keyBytes: Set<Int> = []) -> [CapMovement: TaughtAxis] {
        var out = taught
        func short(_ big: Bool, needsNegative: Bool) {
            for (movement, axis) in taught where axis.source.size == 1 && axis.source.signed && out[movement]!.source.size == 1 {
                let byte = axis.source.byte, report = axis.source.report, other = big ? byte - 1 : byte + 1
                guard (1..<64).contains(other), !keyBytes.contains(place(report, other)),
                      !out.values.contains(where: { $0.source.report == report && $0.source.byte <= other && other < $0.source.byte + $0.source.size }) else { continue }
                let pairs = seen.filter { $0.first.map(Int.init) == report && $0.count > max(byte, other) }.map { ($0[byte], $0[other]) }
                guard !pairs.isEmpty, !needsNegative || pairs.contains(where: { $0.0 >= 0x80 }),
                      pairs.allSatisfy({ $0.1 == ($0.0 >= 0x80 ? 0xFF : 0) }) else { continue }
                out[movement]!.source = AxisSource(report: report, byte: min(byte, other), size: 2, signed: true, big: big)
            }
        }
        for big in [false, true] { short(big, needsNegative: true) }
        // One number of two bytes: the others of the device are built the same way, also when none of them went negative.
        if let long = out.values.first(where: { $0.source.size == 2 }) { short(long.source.big, needsNegative: false) }
        return out
    }
}
