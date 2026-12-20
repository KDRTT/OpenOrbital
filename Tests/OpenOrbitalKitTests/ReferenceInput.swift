import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

// How the app read the two SpaceMouse devices before their recipes did (until 2026-12-16), kept word for word as the
// reference the agreement tests compare `InputReportReader` with. Nothing in the app uses it. `CodeChange` was `KeyChange`.

/// What the SpaceMouse Enterprise reports over raw HID (measured 2026-10-16, see docs/enterprise-keymap.json).
public enum EnterpriseKey: Equatable, Sendable, Hashable {
    case display(Int)   // the 12 keys under the screen, 1...12
    case esc, alt, shift, ctrl, lock, enter, delete, tab, space
    case v1, v2, v3, roll, topBottom, rightLeft, frontBack, iso, menu, fit

    /// HID report 28, byte 1 on key down.
    public init?(code: Int) {
        switch code {
        case 13...22: self = .display(code - 12)       // keys 1...10
        case 77: self = .display(11)
        case 78: self = .display(12)
        case 23: self = .esc
        case 24: self = .alt
        case 25: self = .shift
        case 26: self = .ctrl
        case 27: self = .lock
        case 36: self = .enter
        case 37: self = .delete
        case 175: self = .tab
        case 176: self = .space
        case 103: self = .v1
        case 104: self = .v2
        case 105: self = .v3
        case 9: self = .roll
        case 3: self = .topBottom
        case 5: self = .rightLeft
        case 6: self = .frontBack
        case 11: self = .iso
        case 1: self = .menu
        case 2: self = .fit
        default: return nil
        }
    }
}

public extension EnterpriseKey {
    /// The key's settings name.
    var id: EnterpriseKeyID {
        switch self {
        case .display(let n): EnterpriseKeyID(rawValue: "display\(n)") ?? .display1
        case .esc: .esc
        case .alt: .alt
        case .shift: .shift
        case .ctrl: .ctrl
        case .lock: .lock
        case .enter: .enter
        case .delete: .delete
        case .tab: .tab
        case .space: .space
        case .v1: .v1
        case .v2: .v2
        case .v3: .v3
        case .roll: .roll
        case .topBottom: .topBottom
        case .rightLeft: .rightLeft
        case .frontBack: .frontBack
        case .iso: .iso
        case .menu: .menu
        case .fit: .fit
        }
    }
}

public extension EnterpriseKey {
    /// The key's bit in HID report 3 (byte with the report id counted as byte 0, bit 0...7), measured 2026-10-16
    /// (docs/enterprise-keymap.json). Nil for the keys report 3 does not carry: they come from report 28 only.
    var report3Bit: (byte: Int, bit: Int)? {
        switch self {
        case .menu: (1, 0)
        case .fit: (1, 1)
        case .topBottom: (1, 2)
        case .rightLeft: (1, 4)
        case .frontBack: (1, 5)
        case .roll: (2, 0)
        case .iso: (2, 2)
        case .display(let n) where (1...4).contains(n): (2, n + 3)
        case .display(let n) where (5...10).contains(n): (3, n - 5)
        case .esc: (3, 6)
        case .alt: (3, 7)
        case .shift: (4, 0)
        case .ctrl: (4, 1)
        case .lock: (4, 2)
        default: nil
        }
    }

    /// The report-28 code of every key (the codes `init(code:)` knows).
    static let allCodes: [Int] = [1, 2, 3, 5, 6, 9, 11] + Array(13...27) + [36, 37, 77, 78, 103, 104, 105, 175, 176]
}

/// One key went down or up (`code` is the key's report-28 code, also for a release).
public struct CodeChange: Equatable, Sendable {
    public var code: Int
    public var down: Bool
    public init(code: Int, down: Bool) { self.code = code; self.down = down }
    public var key: EnterpriseKey? { EnterpriseKey(code: code) }
}

/// Turns the Enterprise's two key reports into one down and one up per key.
///
/// Report 28 carries one key at a time (a new code replaces the one held; code 0 means "released", without saying
/// which). Report 3 carries one bit per key for most keys, so it knows several keys held together. A key with a
/// report-3 bit is read from report 3 once one has arrived (before that, from report 28); the others always come
/// from report 28. Whatever order the two reports of one press come in, each key gives one down and one up.
public struct EnterpriseKeyTracker: Sendable {
    /// The keys held now, by code.
    public private(set) var held: Set<Int> = []
    /// The code report 28 holds now.
    private var report28Code: Int?
    /// A report 3 has arrived: the keys it carries are read from it from now on.
    public private(set) var readsReport3 = false

    /// Keys report 3 carries, in a fixed order, with their bits.
    private static let report3Keys: [(code: Int, byte: Int, bit: Int)] = EnterpriseKey.allCodes.compactMap { code in
        EnterpriseKey(code: code)?.report3Bit.map { (code, $0.byte, $0.bit) }
    }

    public init() {}

    /// True when report 28 is the source of this key's state.
    private func fromReport28(_ code: Int) -> Bool { !readsReport3 || EnterpriseKey(code: code)?.report3Bit == nil }

    /// Report 28: byte 1 (`code`, 0 on release).
    public mutating func report28(code: Int) -> [CodeChange] {
        var changes: [CodeChange] = []
        let previous = report28Code
        report28Code = code == 0 ? nil : code
        // The key report 28 held before is released (code 0) or rolled over to another key. The same code again counts
        // as a new press, as report 28 always did here.
        if let previous, fromReport28(previous), held.contains(previous) {
            held.remove(previous); changes.append(CodeChange(code: previous, down: false))
        }
        if code != 0, fromReport28(code), !held.contains(code) {
            held.insert(code); changes.append(CodeChange(code: code, down: true))
        }
        return changes
    }

    /// Report 3, the whole report with the report id as byte 0. Releases come before presses.
    public mutating func report3(_ bytes: [UInt8]) -> [CodeChange] {
        readsReport3 = true
        var ups: [CodeChange] = [], downs: [CodeChange] = []
        for key in Self.report3Keys {
            let set = key.byte < bytes.count && bytes[key.byte] & (1 << key.bit) != 0
            if set, !held.contains(key.code) { held.insert(key.code); downs.append(CodeChange(code: key.code, down: true)) }
            if !set, held.contains(key.code) { held.remove(key.code); ups.append(CodeChange(code: key.code, down: false)) }
        }
        return ups + downs
    }
}

/// One report from the SpaceMouse Wireless through its Universal Receiver (vendor 0x256F, product 0xC652, the
/// receiver's interface on vendor page 0xFF00; measured 2026-12-03). The report id is the first byte.
/// - 1: six signed 16-bit little-endian axes, x y z then rx ry rz (−350…350), as the Enterprise's two reports together.
/// - 3: the buttons, byte 1 (bit 0 left, bit 1 right).
/// - 23: battery level in percent, byte 1.
public enum WirelessReport: Equatable, Sendable {
    case motion(x: Int, y: Int, z: Int, pitch: Int, roll: Int, yaw: Int)
    case buttons(UInt8)
    case battery(Int)

    public init?(_ bytes: [UInt8]) {
        guard let id = bytes.first else { return nil }
        switch id {
        case 1 where bytes.count >= 13:
            func axis(_ i: Int) -> Int { Int(Int16(bitPattern: UInt16(bytes[1 + 2 * i]) | UInt16(bytes[2 + 2 * i]) << 8)) }
            self = .motion(x: axis(0), y: axis(1), z: axis(2), pitch: axis(3), roll: axis(4), yaw: axis(5))
        case 3 where bytes.count >= 2:
            self = .buttons(bytes[1])
        case 23 where bytes.count >= 2 && bytes[1] <= 100:
            self = .battery(Int(bytes[1]))
        default:
            return nil
        }
    }
}

// MARK: The old events as the reports they came from, so the older tests drive the app through the recipe.

/// One thing the device told us.
public enum DeviceEvent: Equatable, Sendable {
    /// Report 28: one key at a time; code 0 (down false) on release.
    case key(code: Int, down: Bool)
    /// Report 3: one bit per key, the whole report with the report id as byte 0.
    case buttons([UInt8])
    /// x, y, z, pitch, roll, yaw (about ±350 at full push).
    case motion(x: Int, y: Int, z: Int, pitch: Int, roll: Int, yaw: Int)
}

extension DeviceEvent {
    /// The report the device sends for this event.
    var report: [UInt8] {
        switch self {
        case .key(let code, let down): [28, down ? UInt8(code) : 0]
        case .buttons(let bytes): bytes
        case .motion(let x, let y, let z, let pitch, let roll, let yaw): capReport([x, y, z, pitch, roll, yaw])
        }
    }
}

extension WirelessReport {
    var bytes: [UInt8] {
        switch self {
        case .motion(let x, let y, let z, let pitch, let roll, let yaw): capReport([x, y, z, pitch, roll, yaw])
        case .buttons(let mask): [3, mask, 0]
        case .battery(let percent): [23, UInt8(percent), 0]
        }
    }
}

/// Report 1: six signed 16-bit little-endian axes.
func capReport(_ axes: [Int]) -> [UInt8] {
    [1] + axes.flatMap { value -> [UInt8] in let raw = UInt16(bitPattern: Int16(value)); return [UInt8(raw & 0xFF), UInt8(raw >> 8)] }
}

extension StandaloneController {
    func handle(_ event: DeviceEvent) { handle(report: event.report) }
}

extension KeyChange {
    /// A change by the key's report-28 code; a code the key map doesn't know gets a name no key has.
    init(code: Int, down: Bool) { self.init(key: EnterpriseKey(code: code)?.id.rawValue ?? "unknown\(code)", down: down) }
}

extension PairDetector.Decision {
    static func fire(_ pair: SpecialPair, _ action: Action) -> Self { .fire(KeyPair(pair), action) }
}

/// The SpaceMouse Wireless's driver fed through its recipe's reader.
struct WirelessThroughRecipe {
    var reader = try! InputReportReader(BuiltInDevices.wireless)
    var driver = WirelessCapDriver()
    mutating func handle(_ report: WirelessReport, bridgeActive: Bool, now: TimeInterval) -> WirelessCapDriver.Output? {
        driver.handle(reader.read(report.bytes), bridgeActive: bridgeActive, now: now)
    }
}
