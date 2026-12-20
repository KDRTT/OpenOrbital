import Foundation

/// The two hands' input in one frame, and where each comes from.
public struct HandsInput: Equatable, Sendable {
    public var arm = ArmInput.zero
    public var drive = DriveInput.zero
    /// The device id of each hand, or nil when that hand is on the keyboard alone.
    public var armDevice: String?
    public var driveDevice: String?

    public init(arm: ArmInput = .zero, drive: DriveInput = .zero, armDevice: String? = nil, driveDevice: String? = nil) {
        self.arm = arm; self.drive = drive; self.armDevice = armDevice; self.driveDevice = driveDevice
    }
}

/// The one path from the devices' caps and the keyboard to the hands: the window and the playtest both use it, so a
/// scripted player meets what a person meets.
public enum Controls {
    /// Each device's cap goes through its hand's dead zones, curve and cross-talk rule; the keyboard (with its ramp) adds
    /// to both hands; the sum is clamped.
    public static func read(assigned: [Hand: String], speed: (String) -> StreamAxes, keyboard: KeyboardHands) -> HandsInput {
        let armCap = assigned[.arm].map { Response.arm(speed($0)) } ?? .zero
        let driveCap = assigned[.drive].map { Response.drive(speed($0)) } ?? .zero
        return HandsInput(arm: (armCap + keyboard.arm).clamped, drive: (driveCap + keyboard.drive).clamped,
                          armDevice: assigned[.arm], driveDevice: assigned[.drive])
    }
}
