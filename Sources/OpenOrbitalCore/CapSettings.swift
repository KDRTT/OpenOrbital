import Foundation

/// What the settings' Cap page holds for one device. The stored names of the Enterprise and the SpaceMouse Wireless are
/// older than this type and stay; an added device has its own under `device.<settingsKey>.…`.
public struct CapSettings: Equatable, Sendable {
    /// SolidCraft's overall speed while neither SolidCraft nor the device has one stored: 1.5×. At 1× (SolidCraft's own
    /// reading of the cap) the view felt sluggish on the SpaceMouse Wireless; the maintainer had tuned the Enterprise to
    /// about 1.5× (2026-12-20). Only SolidCraft's view: the device's own default stays 1×, so stream apps get 1× too.
    public static let solidCraftDefaultSpeed = 1.5

    /// Which axis drives which movement of SolidCraft's view.
    public var axes: BridgeAxes
    /// Overall speed in SolidCraft, 0.25 to 4.
    public var speed: Double
    /// Tilting forward scrolls up instead of down. An added device follows the app's setting until it has its own.
    public var reverseScroll: Bool

    public init(axes: BridgeAxes = .defaults, speed: Double = 1, reverseScroll: Bool = false) {
        self.axes = axes; self.speed = speed; self.reverseScroll = reverseScroll
    }

    static func speedKey(_ device: DeviceKind) -> String { "device.\(device.settingsKey).bridgeSpeed" }
    /// Where a device's own overall speed (Any Application's) is stored; the two built-in devices keep their older names.
    static func storedSpeedKey(_ device: DeviceKind) -> String {
        switch device {
        case .spaceMouseEnterprise: "bridgeSpeed"
        case .spaceMouseWireless: "device.spaceMouseWireless.bridgeSpeed"
        default: speedKey(device)
        }
    }
    static func reverseKey(_ device: DeviceKind) -> String { "device.\(device.settingsKey).scrollInverted" }
    static func clamped(_ speed: Double) -> Double { min(max(speed, 0.25), 4) }
}

public extension AppSettings {
    /// True when the device's overall speed (Any Application's) was stored, so it is the user's and not the default.
    func hasOwnCapSpeed(of device: DeviceKind) -> Bool { defaults.object(forKey: CapSettings.storedSpeedKey(device)) is Double }

    func cap(of device: DeviceKind) -> CapSettings {
        switch device {
        case .spaceMouseEnterprise: return CapSettings(axes: bridgeAxes, speed: bridgeSpeed, reverseScroll: scrollInverted)
        case .spaceMouseWireless: return CapSettings(axes: wirelessBridgeAxes, speed: wirelessBridgeSpeed, reverseScroll: scrollInverted)
        default:
            return CapSettings(axes: BridgeAxes.load(from: defaults, kind: device),
                               speed: CapSettings.clamped(defaults.object(forKey: CapSettings.speedKey(device)) as? Double ?? 1),
                               reverseScroll: defaults.object(forKey: CapSettings.reverseKey(device)) as? Bool ?? scrollInverted)
        }
    }

    /// Stores what changed only, so an added device keeps following what it has no own setting for.
    func setCap(_ value: CapSettings, of device: DeviceKind) {
        let old = cap(of: device)
        switch device {
        case .spaceMouseEnterprise:
            if value.axes != old.axes { bridgeAxes = value.axes }
            if value.speed != old.speed { bridgeSpeed = value.speed }
            if value.reverseScroll != old.reverseScroll { scrollInverted = value.reverseScroll }
        case .spaceMouseWireless:
            if value.axes != old.axes { wirelessBridgeAxes = value.axes }
            if value.speed != old.speed { wirelessBridgeSpeed = value.speed }
        default:
            if value.axes != old.axes { value.axes.save(to: defaults, kind: device) }
            if value.speed != old.speed { defaults.set(CapSettings.clamped(value.speed), forKey: CapSettings.speedKey(device)) }
            if value.reverseScroll != old.reverseScroll { defaults.set(value.reverseScroll, forKey: CapSettings.reverseKey(device)) }
        }
    }
}
