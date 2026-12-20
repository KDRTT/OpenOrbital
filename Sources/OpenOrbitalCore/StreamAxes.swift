import Foundation

// The motion stream's axes (docs/DESIGN-motion-stream.md, section 2, "Coordinate frame and units"): the cap's raw report
// turned into the user's frame, then into deflections by the app's own axis table. Pure: no device, no clock, no socket.

/// One of the stream's six axes, in the user's frame: x right, y away from the user, z up; `rx`, `ry`, `rz` are turns
/// about those axes by the right-hand rule. The names are on the wire, in recipes and in stored settings: never change one.
public enum StreamAxis: String, CaseIterable, Codable, Sendable {
    case x, y, z, rx, ry, rz

    /// Index in a list of all six (`allCases` order).
    public var index: Int {
        switch self {
        case .x: 0
        case .y: 1
        case .z: 2
        case .rx: 3
        case .ry: 4
        case .rz: 5
        }
    }

    public var isTurn: Bool { index >= 3 }

    /// The name in the settings: the same words SolidCraft's cap settings use for the cap's six movements.
    public var label: String {
        switch self {
        case .x: tr("action.axis.translationX", "Translation X")
        case .y: tr("action.axis.translationY", "Translation Y")
        case .z: tr("action.axis.translationZ", "Translation Z")
        case .rx: tr("action.axis.rotationX", "Rotation X")
        case .ry: tr("action.axis.rotationY", "Rotation Y")
        case .rz: tr("action.axis.rotationZ", "Rotation Z")
        }
    }
}

public enum StreamFrame {
    /// A raw motion report (x, y, z, pitch, roll, yaw in the device's frame: x right, y towards the user, z down, turns
    /// about those axes by the right-hand rule) in the user's frame, in the same raw units, in `StreamAxis` order.
    /// Both frames are right-handed and share x, so y, z and the turns about them change sign. A short report has zeros.
    public static func user(_ report: [Int]) -> [Double] {
        zip([1.0, -1, -1, 1, -1, -1], 0..<6).map { sign, index in
            let raw = report.indices.contains(index) ? report[index] : 0
            return raw == 0 ? 0 : sign * Double(raw)
        }
    }
}

/// How far the cap is pushed, as a share of full deflection.
public enum CapDeflection {
    /// Raw units the cap rests within, and those of full deflection: the same numbers as SolidCraft's bridge uses
    /// (`CapBridgeMapper`; a test keeps them equal).
    public static let deadZone = 20.0
    public static let full = 350.0

    /// −1…1: 0 inside the dead zone, then linear to full deflection.
    public static func value(_ raw: Double) -> Double {
        guard raw.isFinite, abs(raw) > deadZone else { return 0 }
        let share = min((abs(raw) - deadZone) / (full - deadZone), 1)
        return raw < 0 ? -share : share
    }
}

/// Which of the cap's movements drives a stream axis, which way, and how fast.
public struct StreamAxisSetting: Codable, Equatable, Sendable {
    public static let speeds: ClosedRange<Double> = 0.25...4

    /// The cap's movement, in the user's frame.
    public var source: StreamAxis
    public var invert: Bool
    /// 0.25 … 4.
    public var speed: Double

    public init(source: StreamAxis, invert: Bool = false, speed: Double = 1) {
        self.source = source; self.invert = invert; self.speed = speed
    }
}

/// The user's axis table for one app on one device: `BridgeAxes` for an app that speaks the stream. Stored as JSON under
/// `device.<kind>.app.<bundle id>.streamAxes`. Without one every axis drives itself at speed 1.
public struct StreamAxes: Codable, Equatable, Sendable {
    public var settings: [StreamAxis: StreamAxisSetting]

    public static let defaults = StreamAxes(settings: Dictionary(uniqueKeysWithValues: StreamAxis.allCases.map { ($0, StreamAxisSetting(source: $0)) }))

    public init(settings: [StreamAxis: StreamAxisSetting]) { self.settings = settings }

    public func setting(for axis: StreamAxis) -> StreamAxisSetting { settings[axis] ?? StreamAxisSetting(source: axis) }

    /// The six deflections for one raw report, in `StreamAxis` order: −1…1 times the axis's speed and the overall speed
    /// (the app's, else the device's: `AppSettings.capSpeed`), never beyond −4…4. With the rotation lock on, `rx`, `ry` and
    /// `rz` are 0, whatever drives them. At an overall speed of 1 this is the table alone, as before the overall speed.
    public func deflections(report: [Int], rotationLocked: Bool = false, overall: Double = 1) -> [Double] {
        let overall = overall.isFinite ? min(max(overall, 0.25), 4) : 1
        let limit = StreamAxisSetting.speeds.upperBound
        return tableDeflections(report: report, rotationLocked: rotationLocked).map { overall == 1 ? $0 : min(max($0 * overall, -limit), limit) }
    }

    private func tableDeflections(report: [Int], rotationLocked: Bool) -> [Double] {
        let cap = StreamFrame.user(report).map(CapDeflection.value)
        return StreamAxis.allCases.map { axis in
            if rotationLocked && axis.isTurn { return 0 }
            let setting = setting(for: axis)
            let speed = setting.speed.isFinite ? min(max(setting.speed, StreamAxisSetting.speeds.lowerBound), StreamAxisSetting.speeds.upperBound) : 1
            let value = cap[setting.source.index] * speed
            return setting.invert && value != 0 ? -value : value
        }
    }

    /// Stored in users' settings: never change it.
    static func key(_ kind: DeviceKind, app: String) -> String { "device.\(kind.settingsKey).app.\(app).streamAxes" }

    /// The app's own table, else the defaults. `bridgeAxes` is never read here: its movements are SolidCraft's.
    public static func load(from defaults: UserDefaults, kind: DeviceKind, app: String) -> StreamAxes {
        guard let data = defaults.data(forKey: key(kind, app: app)), let value = try? JSONDecoder().decode(StreamAxes.self, from: data) else { return .defaults }
        return value
    }

    /// Back to the defaults: the stored table goes, so the key is not there at all.
    public static func reset(in defaults: UserDefaults, kind: DeviceKind, app: String) { defaults.removeObject(forKey: key(kind, app: app)) }

    public func save(to defaults: UserDefaults, kind: DeviceKind, app: String) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(kind, app: app)) }
    }
}
