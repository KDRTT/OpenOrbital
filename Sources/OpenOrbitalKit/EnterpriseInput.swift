import Foundation
import OpenOrbitalCore

// What a device's keys and cap say, whatever the device: `InputReportReader` reads the reports as the device's recipe
// describes them (docs/history/DESIGN-device-recipe.md, "Stage D, part 1"), and these carry its events through own mode.

/// One key went down or up, by the recipe's key id (for the Enterprise an `EnterpriseKeyID` raw value).
public struct KeyChange: Equatable, Sendable {
    public var key: String
    public var down: Bool
    public init(key: String, down: Bool) { self.key = key; self.down = down }
}

/// Where the cap is pushed: ±350 at full push. Kept between reports, because a device may send its axes in more than one.
public struct CapMotion: Equatable, Sendable {
    public var x = 0, y = 0, z = 0, pitch = 0, roll = 0, yaw = 0
    public init() {}

    /// The six axes in the order of a motion report.
    public var report: [Int] { [x, y, z, pitch, roll, yaw] }

    public mutating func apply(_ values: [InputReportReader.AxisValue]) {
        for value in values {
            switch value.axis {
            case .x: x = value.value
            case .y: y = value.value
            case .z: z = value.value
            case .pitch: pitch = value.value
            case .roll: roll = value.value
            case .yaw: yaw = value.value
            }
        }
    }
}

/// Turns the tilt of the cap into scroll distance: a dead zone, then speed grows with the tilt.
/// Tilt forward (negative pitch) scrolls down, tilt back scrolls up.
public struct ScrollMapper: Sendable {
    public var deadZone = 70
    /// Pixels per second at full tilt (350).
    public var maxSpeed = 1600.0
    private var lastTime: TimeInterval?
    private var carry = 0.0

    public init() {}

    /// Returns whole pixels to scroll now (positive = content moves down, i.e. scroll up), or nil.
    public mutating func update(pitch: Int, now: TimeInterval) -> Int? {
        defer { lastTime = now }
        let magnitude = abs(pitch)
        guard magnitude > deadZone else { carry = 0; return nil }
        guard let last = lastTime, now > last else { return nil }
        let dt = min(now - last, 0.1)
        let strength = Double(min(magnitude, 350) - deadZone) / Double(350 - deadZone)
        carry += (pitch < 0 ? -1.0 : 1.0) * strength * maxSpeed * dt
        let whole = Int(carry)
        guard whole != 0 else { return nil }
        carry -= Double(whole)
        return whole
    }

    public mutating func reset() { lastTime = nil; carry = 0 }
}
