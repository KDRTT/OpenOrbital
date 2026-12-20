import Foundation

/// One of the SpaceMouse cap's six raw axes (the device's frame: x right, y towards the user, z down;
/// pitch tilts forward and back, roll tilts left and right, yaw twists).
public enum CapAxis: String, CaseIterable, Codable, Sendable {
    case x, y, z, pitch, roll, yaw

    public var label: String {
        switch self {
        case .x: tr("action.axis.translationX", "Translation X")
        case .y: tr("action.axis.translationY", "Translation Y")
        case .z: tr("action.axis.translationZ", "Translation Z")
        case .pitch: tr("action.axis.rotationX", "Rotation X")
        case .roll: tr("action.axis.rotationY", "Rotation Y")
        case .yaw: tr("action.axis.rotationZ", "Rotation Z")
        }
    }

    /// Index in a motion report (x, y, z, pitch, roll, yaw).
    public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// A movement SolidCraft's navigation bridge understands.
public enum BridgeMovement: String, CaseIterable, Codable, Sendable {
    case panX, panY, zoom, orbitX, orbitY, roll

    public var label: String {
        switch self {
        case .panX: tr("action.movement.panX", "Pan X")
        case .panY: tr("action.movement.panY", "Pan Y")
        case .zoom: tr("action.movement.zoom", "Zoom")
        case .orbitX: tr("action.movement.orbitX", "Orbit X")
        case .orbitY: tr("action.movement.orbitY", "Orbit Y")
        case .roll: tr("action.movement.roll", "Roll")
        }
    }
}

/// Which cap axis drives a movement, which way, and how fast.
public struct BridgeAxisSetting: Codable, Equatable, Sendable {
    public var source: CapAxis
    public var invert: Bool
    /// 0.25 … 4.
    public var speed: Double

    public init(source: CapAxis, invert: Bool = false, speed: Double = 1) {
        self.source = source; self.invert = invert; self.speed = speed
    }
}

/// The axis assignment for the bridge, per movement. Stored as JSON under `device.spaceMouseEnterprise.bridgeAxes`.
public struct BridgeAxes: Codable, Equatable, Sendable {
    public var settings: [BridgeMovement: BridgeAxisSetting]

    /// SolidCraft's object model, "the model goes the way the cap goes" (checked 2026-11-29 with a simulated cap and
    /// screenshots of an orientation model): twisting clockwise turns the model clockwise (yaw inverted), tilting
    /// towards you tips its top towards you, sliding right moves it right, lifting moves it up, pushing away makes it
    /// smaller (zoom out).
    public static let defaults = BridgeAxes(settings: [
        .panX: BridgeAxisSetting(source: .x),
        .panY: BridgeAxisSetting(source: .z),
        .zoom: BridgeAxisSetting(source: .y),
        .orbitX: BridgeAxisSetting(source: .yaw, invert: true),
        .orbitY: BridgeAxisSetting(source: .pitch),
        .roll: BridgeAxisSetting(source: .roll, invert: true),   // tilting the cap right turns the model clockwise (checked on the device 2026-12-02)
    ])

    public init(settings: [BridgeMovement: BridgeAxisSetting]) { self.settings = settings }

    public func setting(for movement: BridgeMovement) -> BridgeAxisSetting {
        settings[movement] ?? Self.defaults.settings[movement] ?? BridgeAxisSetting(source: .x)
    }

    /// SolidCraft's bundle id: the app at the other end of the navigation bridge today.
    public static let solidCraft = "io.tangencylabs.solidcraft"

    /// `device.<kind>.bridgeAxes` for the device, `device.<kind>.app.<bundle id>.bridgeAxes` for one app on it.
    /// Stored in users' settings: never change one.
    static func key(_ kind: DeviceKind, app: String? = nil) -> String {
        app.map { "device.\(kind.settingsKey).app.\($0).bridgeAxes" } ?? "device.\(kind.settingsKey).bridgeAxes"
    }

    /// The app's own table; without one the device's (stored before tables were per app), then the defaults.
    public static func load(from defaults: UserDefaults, kind: DeviceKind = .spaceMouseEnterprise, app: String? = nil) -> BridgeAxes {
        for key in [app.map { key(kind, app: $0) }, key(kind)].compactMap({ $0 }) {
            if let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(BridgeAxes.self, from: data) { return value }
        }
        return .defaults
    }

    public func save(to defaults: UserDefaults, kind: DeviceKind = .spaceMouseEnterprise, app: String? = nil) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(kind, app: app)) }
    }
}

public extension AppSettings {
    /// The Enterprise's cap in SolidCraft (the app the bridge drives), saved for SolidCraft alone.
    var bridgeAxes: BridgeAxes {
        get { BridgeAxes.load(from: defaults, app: BridgeAxes.solidCraft) }
        set { newValue.save(to: defaults, app: BridgeAxes.solidCraft) }
    }
}
