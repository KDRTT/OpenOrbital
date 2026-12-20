import Foundation

/// Which job a device (or the keyboard) does: the arm hand moves the grapple, the drive hand drives and turns the cab
/// (CONTROLS.md).
public enum Hand: String, CaseIterable, Sendable {
    case arm, drive

    /// A stored value, also from the first version ("right" was the arm's side, "left" the other).
    public init?(stored value: String) {
        switch value {
        case "arm", "right": self = .arm
        case "drive", "left": self = .drive
        default: return nil
        }
    }

    public var other: Hand { self == .arm ? .drive : .arm }
}

/// The arm hand, each −1…1: grapple out (+) / in, up (+) / down, tilt in = curl (+) / out = dump, rotate clockwise (+),
/// side tilt to the right (+) / left.
public struct ArmInput: Equatable, Sendable {
    public var out = 0.0, up = 0.0, tilt = 0.0, rotate = 0.0, side = 0.0

    public init(out: Double = 0, up: Double = 0, tilt: Double = 0, rotate: Double = 0, side: Double = 0) {
        self.out = out; self.up = up; self.tilt = tilt; self.rotate = rotate; self.side = side
    }

    public static let zero = ArmInput()
    public var isZero: Bool { self == .zero }

    /// The cap's raw values (the stream's frame): out = y, up = z, tilt = −rx (tilted forward curls), rotate = −rz
    /// (clockwise positive), side = ry (the cap tilted right swings the jaws to the cab's right, seen from the cab). The
    /// slide x is not used. Not shaped.
    public init(cap: StreamAxes) { self.init(out: cap.y, up: cap.z, tilt: -cap.rx, rotate: -cap.rz, side: cap.ry) }

    public static func + (a: ArmInput, b: ArmInput) -> ArmInput {
        ArmInput(out: a.out + b.out, up: a.up + b.up, tilt: a.tilt + b.tilt, rotate: a.rotate + b.rotate, side: a.side + b.side)
    }

    /// Each value within −1…1; a value that is not a finite number becomes 0.
    public var clamped: ArmInput {
        ArmInput(out: Response.clamp(out), up: Response.clamp(up), tilt: Response.clamp(tilt), rotate: Response.clamp(rotate), side: Response.clamp(side))
    }
}

/// The drive hand, each −1…1: drive forward (+) / back, steer right (+) / left, turn the cab left = anticlockwise (+) / right.
public struct DriveInput: Equatable, Sendable {
    public var drive = 0.0, steer = 0.0, turnCab = 0.0

    public init(drive: Double = 0, steer: Double = 0, turnCab: Double = 0) {
        self.drive = drive; self.steer = steer; self.turnCab = turnCab
    }

    public static let zero = DriveInput()
    public var isZero: Bool { self == .zero }

    public static func + (a: DriveInput, b: DriveInput) -> DriveInput {
        DriveInput(drive: a.drive + b.drive, steer: a.steer + b.steer, turnCab: a.turnCab + b.turnCab)
    }

    public var clamped: DriveInput { DriveInput(drive: Response.clamp(drive), steer: Response.clamp(steer), turnCab: Response.clamp(turnCab)) }
}

/// From the cap's raw values to a hand's input: a dead zone per axis, a slow start (a square), the user's speed, and the
/// cross-talk rules (CONTROLS.md, "Cross-talk").
public enum Response {
    /// Dead zones: a slide (x, y, z), a tilt (rx, ry), the twist (rz).
    public static let slideDeadZone = 0.10, tiltDeadZone = 0.12, twistDeadZone = 0.15

    static func clamp(_ v: Double) -> Double { v.isFinite ? min(max(v, -1), 1) : 0 }

    /// One raw value (a deflection times the user's speed, so it may pass 1) to −1…1: nothing inside the dead zone, then
    /// a square, clamped last.
    public static func shape(_ value: Double, deadZone: Double) -> Double {
        guard value.isFinite else { return 0 }
        let size = abs(value)
        guard size > deadZone else { return 0 }
        let t = (size - deadZone) / (1 - deadZone)
        return (value < 0 ? -1 : 1) * min(t * t, 1)
    }

    /// The one of two values that is larger by size, with its sign.
    static func larger(_ a: Double, _ b: Double) -> Double { abs(a) >= abs(b) ? a : b }

    /// On the arm hand a tilt counts only when it is clearly larger than the push (this many times).
    public static let tiltOverPush = 1.5
    /// The side tilt's own dead zone, and how much larger it must be than the curl and the twist to count (and they, to
    /// count beside it, than it).
    public static let sideDeadZone = 0.15, sideOverOthers = 1.5

    /// The cap as the arm hand. Push/pull and tilt forward/back are a pair: a hand that pushes tilts the cap a little
    /// too, so the tilt counts only when it is clearly larger than the push (`tiltOverPush`); otherwise the push wins.
    public static func arm(_ cap: StreamAxes) -> ArmInput {
        var input = ArmInput(out: shape(cap.y, deadZone: slideDeadZone), up: shape(cap.z, deadZone: slideDeadZone),
                             tilt: shape(-cap.rx, deadZone: tiltDeadZone), rotate: shape(-cap.rz, deadZone: twistDeadZone),
                             side: shape(cap.ry, deadZone: sideDeadZone))
        if abs(input.tilt) > tiltOverPush * abs(input.out) { input.out = 0 } else { input.tilt = 0 }
        // The wrist's three turns are a group: a hand that twists or curls also tips the cap sideways a little, and one
        // that tips it sideways also twists a little. The side tilt counts only when it is clearly the largest of the
        // three; then the others count only when they are not small beside it.
        let others = max(abs(input.tilt), abs(input.rotate))
        if abs(input.side) > sideOverOthers * others {
            if abs(input.tilt) * sideOverOthers < abs(input.side) { input.tilt = 0 }
            if abs(input.rotate) * sideOverOthers < abs(input.side) { input.rotate = 0 }
        } else {
            input.side = 0
        }
        return input
    }

    /// The cap as the drive hand. A slide and the tilt the same way mean the same: the larger counts (not the sum).
    /// Lift/press is not used.
    public static func drive(_ cap: StreamAxes) -> DriveInput {
        DriveInput(drive: larger(shape(cap.y, deadZone: slideDeadZone), shape(-cap.rx, deadZone: tiltDeadZone)),
                   steer: larger(shape(cap.x, deadZone: slideDeadZone), shape(cap.ry, deadZone: tiltDeadZone)),
                   turnCab: shape(cap.rz, deadZone: twistDeadZone))
    }
}

/// One direction a key drives.
public enum HandAxis: String, CaseIterable, Sendable {
    case out, up, tilt, rotate, side  // the arm
    case drive, steer, turnCab        // the drive
}

/// The keyboard as the two hands, bound by key code (the key's place on an ANSI keyboard, not its letter). A held key
/// grows to full deflection in `rampTime`; a released key lets go at once. Pure: key codes and time in, inputs out.
public struct KeyboardHands: Sendable {
    public static let rampTime = 0.3

    /// One key: its hand, the value it changes, the sign, and its name in a playtest script (`arm.out`).
    public struct Binding: Equatable, Sendable {
        public let code: UInt16
        public let hand: Hand
        public let axis: HandAxis
        public let sign: Double
        public let role: String
    }

    // ANSI key codes (Carbon's kVK_ANSI_…).
    public static let bindings: [Binding] = [
        Binding(code: 13, hand: .drive, axis: .drive, sign: 1, role: "drive.forward"),      // W
        Binding(code: 1, hand: .drive, axis: .drive, sign: -1, role: "drive.back"),         // S
        Binding(code: 0, hand: .drive, axis: .steer, sign: -1, role: "drive.left"),         // A
        Binding(code: 2, hand: .drive, axis: .steer, sign: 1, role: "drive.right"),         // D
        Binding(code: 12, hand: .drive, axis: .turnCab, sign: 1, role: "drive.cabLeft"),    // Q: the cab turns left
        Binding(code: 14, hand: .drive, axis: .turnCab, sign: -1, role: "drive.cabRight"),  // E
        Binding(code: 34, hand: .arm, axis: .out, sign: 1, role: "arm.out"),                // I
        Binding(code: 40, hand: .arm, axis: .out, sign: -1, role: "arm.in"),                // K
        Binding(code: 38, hand: .arm, axis: .tilt, sign: 1, role: "arm.tiltIn"),            // J: curl
        Binding(code: 37, hand: .arm, axis: .tilt, sign: -1, role: "arm.tiltOut"),          // L: dump
        Binding(code: 32, hand: .arm, axis: .rotate, sign: -1, role: "arm.rotateLeft"),     // U
        Binding(code: 31, hand: .arm, axis: .rotate, sign: 1, role: "arm.rotateRight"),     // O
        Binding(code: 35, hand: .arm, axis: .up, sign: 1, role: "arm.up"),                  // P
        Binding(code: 41, hand: .arm, axis: .up, sign: -1, role: "arm.down"),               // ; (M on a Belgian keyboard)
        Binding(code: 43, hand: .arm, axis: .side, sign: -1, role: "arm.sideLeft"),         // , (under K)
        Binding(code: 47, hand: .arm, axis: .side, sign: 1, role: "arm.sideRight"),         // . (under L)
    ]

    /// The key code of a hand's direction (for the HUD's key caps).
    public static func code(_ axis: HandAxis, sign: Double) -> UInt16? {
        bindings.first { $0.axis == axis && $0.sign == sign }?.code
    }

    /// The key code of a playtest role (`arm.out`).
    public static func code(role: String) -> UInt16? { bindings.first { $0.role == role }?.code }

    private var held: Set<UInt16> = []
    /// How long each held key has been down, up to `rampTime`.
    private var heldFor: [UInt16: Double] = [:]

    public init() {}

    public static func isHandKey(_ code: UInt16) -> Bool { bindings.contains { $0.code == code } }

    public mutating func key(_ code: UInt16, down: Bool) {
        guard Self.isHandKey(code) else { return }
        if down { if held.insert(code).inserted { heldFor[code] = 0 } } else { held.remove(code); heldFor[code] = nil }
    }

    public mutating func releaseAll() { held = []; heldFor = [:] }

    /// Time passes.
    public mutating func tick(seconds: Double) {
        for code in held { heldFor[code] = min((heldFor[code] ?? 0) + max(seconds, 0), Self.rampTime) }
    }

    private func value(_ axis: HandAxis) -> Double {
        var v = 0.0
        for binding in Self.bindings where binding.axis == axis && held.contains(binding.code) {
            v += binding.sign * (heldFor[binding.code] ?? 0) / Self.rampTime
        }
        return v
    }

    public var arm: ArmInput { ArmInput(out: value(.out), up: value(.up), tilt: value(.tilt), rotate: value(.rotate), side: value(.side)).clamped }
    public var drive: DriveInput { DriveInput(drive: value(.drive), steer: value(.steer), turnCab: value(.turnCab)).clamped }
}

/// Which device is which hand. With two devices the first in the server's list is the arm and the second the drive; with
/// one device it is the arm (the keyboard drives). "Swap devices" changes it, and the choice is kept by the device's id
/// (`stored`, which the app keeps in its user defaults). More than two devices: the first two count.
public struct HandAssignment: Equatable, Sendable {
    /// The hand the user chose for a device, by its id.
    public var stored: [String: Hand]

    public init(stored: [String: Hand] = [:]) { self.stored = stored }

    /// Reads stored values, also those of the first version (`right`/`left`); unknown values are ignored.
    public init(storedValues: [String: String]) { self.init(stored: storedValues.compactMapValues(Hand.init(stored:))) }

    public var storedValues: [String: String] { stored.mapValues(\.rawValue) }

    /// The device id of each hand; a hand without one is on the keyboard alone.
    public func assign(_ devices: [String]) -> [Hand: String] {
        let present = Array(devices.prefix(2))
        var result: [Hand: String] = [:]
        // First the devices the user placed, in the list's order; a second claim on a hand gets the other hand.
        for id in present {
            guard let hand = stored[id] else { continue }
            if result[hand] == nil { result[hand] = id } else if result[hand.other] == nil { result[hand.other] = id }
        }
        // Then the others: the arm first.
        for id in present where !result.values.contains(id) {
            if result[.arm] == nil { result[.arm] = id } else if result[.drive] == nil { result[.drive] = id }
        }
        return result
    }

    /// Swap devices: the devices that are present change hands, and that is stored.
    public mutating func swap(_ devices: [String]) {
        let now = assign(devices)
        for (hand, id) in now { stored[id] = hand.other }
    }
}
