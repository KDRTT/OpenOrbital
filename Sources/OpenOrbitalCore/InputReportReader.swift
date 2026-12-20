import Foundation

// Stage D's generic report reader (docs/history/DESIGN-device-recipe.md, the `input` rows of the "Kind `device`" table and the row
// "Reader rules (fixed in v1)"). Pure: it never opens a device. A driver feeds it one raw input report at a time and acts
// on the events it returns. Whatever a device sends (any content, any length) it cannot crash, and it never allocates in
// proportion to a report: its tables and its event lists are sized by the recipe, which the validator bounds.

/// Turns a validated device recipe's `input` into key and cap events.
public struct InputReportReader: Sendable {
    /// One thing a report said.
    public enum Event: Hashable, Sendable {
        /// A key went down (by the recipe's key id).
        case keyDown(String)
        /// A key went up.
        case keyUp(String)
        /// The cap's axes one report carries, in the recipe's order for that report, scaled so a full push is ±350 and
        /// clamped to `axisRange`.
        case axes([AxisValue])
        /// The battery level in percent.
        case battery(Int)
    }

    public struct AxisValue: Hashable, Sendable {
        public var axis: CapAxis
        public var value: Int
        public init(_ axis: CapAxis, _ value: Int) { self.axis = axis; self.value = value }
    }

    public enum Problem: Error, Equatable {
        /// The recipe has no `input`.
        case noInput
        /// One report has id 0 (the device sends no report id) and another has an id: a device does one or the other.
        case mixedReportIDs
    }

    /// The value at full push after scaling.
    public static let fullPush = 350
    /// Every scaled axis is clamped to this range: a 16-bit integer's, so a later conversion to 16 or 32 bits can't trap,
    /// and the SpaceMouse's int16 values pass unchanged (its `full` is 350, so raw and scaled values are the same).
    public static let axisRange = Int(Int16.min)...Int(Int16.max)

    // The recipe, compiled into tables indexed by number (no dictionary lookups per report).
    private struct Bit: Sendable { var key: Int; var byte: Int; var mask: UInt8 }
    private struct Axis: Sendable { var axis: CapAxis; var byte: Int; var size: Int; var signed: Bool; var little: Bool; var full: Int; var invert: Bool }
    private struct Code: Sendable { var byte: Int; var release: Int; var keys: [Int?] /* 256 entries: code → key */ }
    private struct Report: Sendable {
        var minLength: Int
        var axes: [Axis]
        var bits: [Bit]
        var code: Code?
        var battery: DeviceRecipe.Input.Battery?
        /// The shortest report that holds all its axes (a shorter one is ignored).
        var axesLength: Int
    }

    private let keyIDs: [String]
    private let reports: [Report]
    /// Report id → index into `reports` (256 entries).
    private let reportIndex: [Int?]
    /// The device sends no report id: byte 0 of every report the reader gets is a 0 the driver puts in front.
    public let noReportIDs: Bool

    // State, sized by the recipe.
    private var held: [Bool]
    /// The key is read from its bit: a bits report that carries it has arrived.
    private var fromBit: [Bool]
    /// Per report: the key its code part holds now (nil: none, or a code the recipe does not know).
    private var codeHolds: [Int?]

    public init(_ recipe: DeviceRecipe) throws {
        guard let input = recipe.input else { throw Problem.noInput }
        let ids = input.reports.map(\.id)
        if ids.contains(0) && ids.count > 1 { throw Problem.mixedReportIDs }
        // Every key a report names: the recipe's keys (the validator checked the names).
        var keyIDs = recipe.keys.map(\.id)
        var keyIndex: [String: Int] = [:]
        for (n, id) in keyIDs.enumerated() where keyIndex[id] == nil { keyIndex[id] = n }
        func index(_ key: String) -> Int {
            if let n = keyIndex[key] { return n }
            keyIDs.append(key); keyIndex[key] = keyIDs.count - 1
            return keyIDs.count - 1
        }
        var index256 = [Int?](repeating: nil, count: 256)
        var compiled: [Report] = []
        for report in input.reports where (0...255).contains(report.id) && index256[report.id] == nil {
            // The validator bounds every number; a recipe built in code is held to the same bounds here, so no byte can be
            // negative and no shift can overflow.
            let axes = report.axes.filter { [1, 2, 4].contains($0.size) && (0...63).contains($0.byte) }.map {
                Axis(axis: $0.axis, byte: $0.byte, size: $0.size, signed: $0.signed, little: $0.order == .little, full: max(1, $0.full),
                     invert: $0.invert)
            }
            let bits = report.bits.filter { (0...7).contains($0.bit) && (0...63).contains($0.byte) }
                .map { Bit(key: index($0.key), byte: $0.byte, mask: UInt8(1) << UInt8($0.bit)) }
            var code: Code?
            if let part = report.code, (0...63).contains(part.byte) {
                var table = [Int?](repeating: nil, count: 256)
                for entry in part.codes where (0...255).contains(entry.code) && entry.code != part.release { table[entry.code] = index(entry.key) }
                code = Code(byte: part.byte, release: part.release, keys: table)
            }
            index256[report.id] = compiled.count
            let battery = report.battery.flatMap { (0...63).contains($0.byte) && $0.max > 0 ? $0 : nil }
            compiled.append(Report(minLength: report.minLength ?? 1, axes: axes, bits: bits, code: code, battery: battery,
                                   axesLength: axes.map { $0.byte + $0.size }.max() ?? 0))
        }
        self.keyIDs = keyIDs
        reports = compiled
        reportIndex = index256
        noReportIDs = ids == [0]
        held = Array(repeating: false, count: keyIDs.count)
        fromBit = Array(repeating: false, count: keyIDs.count)
        codeHolds = Array(repeating: nil, count: compiled.count)
    }

    /// The keys held now, by id.
    public var heldKeys: Set<String> { Set(held.indices.filter { held[$0] }.map { keyIDs[$0] }) }

    /// Forgets every held key and that a bits report has arrived (the device went away, the Mac locked, the route
    /// stopped). Sends no releases: the caller drops its own state too.
    public mutating func reset() {
        for n in held.indices { held[n] = false; fromBit[n] = false }
        for n in codeHolds.indices { codeHolds[n] = nil }
    }

    /// Reads one input report: `bytes` with the report id as byte 0, as the recipe counts bytes. For a device that
    /// sends no report id (the recipe's only report has id 0) the driver puts a 0 in front of the report.
    ///
    /// Order of the events of one report: the bits part's releases, then its presses (each in the recipe's `bits` order);
    /// then the code part's release and press; then the axes; then the battery.
    public mutating func read(_ bytes: [UInt8]) -> [Event] {
        guard let first = bytes.first, let slot = reportIndex[Int(first)] else { return [] }
        let report = reports[slot]
        // Shorter than its minLength, or too short for one of its axes: ignored as a whole.
        guard bytes.count >= report.minLength, bytes.count >= report.axesLength else { return [] }
        func byte(_ n: Int) -> UInt8 { n < bytes.count ? bytes[n] : 0 }   // past the end of a bits report: 0
        var events: [Event] = []

        if !report.bits.isEmpty {
            var downs: [Event] = []
            for bit in report.bits {
                fromBit[bit.key] = true
                let set = byte(bit.byte) & bit.mask != 0
                if set, !held[bit.key] { held[bit.key] = true; downs.append(.keyDown(keyIDs[bit.key])) }
                if !set, held[bit.key] { held[bit.key] = false; events.append(.keyUp(keyIDs[bit.key])) }
            }
            events += downs
        }

        // One key at a time: a new value replaces the key held before (a release value or an unknown code holds none). The
        // same code again counts as a new press. A key that is read from its bit ignores its code.
        if let code = report.code, code.byte < bytes.count {
            let value = Int(bytes[code.byte])
            let new = value == code.release ? nil : code.keys[value]
            if let previous = codeHolds[slot], !fromBit[previous], held[previous] {
                held[previous] = false; events.append(.keyUp(keyIDs[previous]))
            }
            codeHolds[slot] = new
            if let new, !fromBit[new], !held[new] { held[new] = true; events.append(.keyDown(keyIDs[new])) }
        }

        if !report.axes.isEmpty {
            events.append(.axes(report.axes.map { AxisValue($0.axis, Self.value(of: $0, in: bytes)) }))
        }

        // Percent = value × 100 / max; a larger value, or a report too short to hold it, says nothing.
        if let battery = report.battery, battery.byte < bytes.count, Int(bytes[battery.byte]) <= battery.max {
            events.append(.battery(Int(bytes[battery.byte]) * 100 / battery.max))
        }
        return events
    }

    /// The axis's raw value (1, 2 or 4 bytes, signed or not, either order) scaled so `full` is 350. The caller checked
    /// that the report holds it.
    private static func value(of axis: Axis, in bytes: [UInt8]) -> Int {
        var raw = 0
        for i in 0..<axis.size {
            let b = Int(bytes[axis.byte + (axis.little ? i : axis.size - 1 - i)])
            raw |= b << (8 * i)
        }
        if axis.signed, raw >= 1 << (8 * axis.size - 1) { raw -= 1 << (8 * axis.size) }
        if axis.invert { raw = -raw }
        let scaled = raw * fullPush / axis.full   // |raw| < 2^32, so no overflow; rounds toward zero
        return min(max(scaled, axisRange.lowerBound), axisRange.upperBound)
    }
}
