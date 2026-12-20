import Foundation

// The cap's speed and direction for one app on one device (docs/history/PLAN-app-layouts.md, "An app's own bar"). The device's own
// values (`bridgeSpeed`, `scrollInverted`, … in `CapSettings`) are the Any Application level; an app's values are additions
// under `device.<device>.app.<bundle>.capSpeed` and `.scrollInverted`, absent = follow the device. Pure data and the stored
// settings: nothing here reads a device.

/// What one app sets of the cap for itself. A nil field follows the device (Any Application).
public struct AppCap: Equatable, Sendable {
    /// Overall speed, 0.25 to 4: SolidCraft's view, and every axis an app receives over the motion stream.
    public var speed: Double?
    /// Tilting forward scrolls up instead of down, in an app where tilting scrolls.
    public var reverseScroll: Bool?

    public init(speed: Double? = nil, reverseScroll: Bool? = nil) { self.speed = speed; self.reverseScroll = reverseScroll }

    /// True when the app has anything of its own.
    public var isOwn: Bool { speed != nil || reverseScroll != nil }

    /// Stored in users' settings: never change them.
    static func speedKey(_ device: DeviceKind, app: String) -> String { "device.\(device.settingsKey).app.\(app).capSpeed" }
    static func reverseKey(_ device: DeviceKind, app: String) -> String { "device.\(device.settingsKey).app.\(app).scrollInverted" }
}

public extension CapSettings {
    /// The device's values with an app's own on top: what the cap does in that app.
    func applying(_ app: AppCap) -> CapSettings {
        var value = self
        if let speed = app.speed { value.speed = CapSettings.clamped(speed) }
        if let reverse = app.reverseScroll { value.reverseScroll = reverse }
        return value
    }
}

public extension AppSettings {
    /// What an app sets of the cap on a device itself (nothing for an app that follows the device).
    func appCap(of device: DeviceKind, app: String) -> AppCap {
        AppCap(speed: (defaults.object(forKey: AppCap.speedKey(device, app: app)) as? Double).map(CapSettings.clamped),
               reverseScroll: defaults.object(forKey: AppCap.reverseKey(device, app: app)) as? Bool)
    }

    /// Stores an app's own values; a nil field removes its key, so the app follows the device again.
    func setAppCap(_ value: AppCap, of device: DeviceKind, app: String) {
        if let speed = value.speed { defaults.set(CapSettings.clamped(speed), forKey: AppCap.speedKey(device, app: app)) }
        else { defaults.removeObject(forKey: AppCap.speedKey(device, app: app)) }
        if let reverse = value.reverseScroll { defaults.set(reverse, forKey: AppCap.reverseKey(device, app: app)) }
        else { defaults.removeObject(forKey: AppCap.reverseKey(device, app: app)) }
    }

    /// Every app that sets something of the cap on a device itself, by bundle id.
    func appCaps(of device: DeviceKind) -> [String: AppCap] {
        let prefix = "device.\(device.settingsKey).app."
        var apps: [String: AppCap] = [:]
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            let rest = key.dropFirst(prefix.count)
            for suffix in [".capSpeed", ".scrollInverted"] where rest.hasSuffix(suffix) {
                let app = String(rest.dropLast(suffix.count))
                guard StoredKeys.isDotted(Substring(app), maxLength: 155) else { continue }
                apps[app] = appCap(of: device, app: app)
            }
        }
        return apps.filter(\.value.isOwn)
    }

    /// The cap in one app: the app's value, else the device's (Any Application), else the built-in default. `app` nil: the device's.
    /// The built-in default is 1× for every app but SolidCraft, whose speed is SolidCraft's own value, else the device's when
    /// one is stored, else `CapSettings.solidCraftDefaultSpeed` (see `appCapInEffect(of:app:)`).
    func cap(of device: DeviceKind, app: String?) -> CapSettings {
        let base = cap(of: device)
        guard let app else { return base }
        return base.applying(appCapInEffect(of: device, app: app))
    }

    /// What an app sets of the cap, with SolidCraft's built-in speed filled in when neither SolidCraft nor the device has a
    /// speed stored. Stored values always win; this only changes what an untouched setting means.
    func appCapInEffect(of device: DeviceKind, app: String) -> AppCap {
        var value = appCap(of: device, app: app)
        if value.speed == nil, app == ModuleCatalog.solidCraftApp, !hasOwnCapSpeed(of: device) { value.speed = CapSettings.solidCraftDefaultSpeed }
        return value
    }

    /// `appCaps(of:)` with SolidCraft's built-in speed filled in as in `appCapInEffect(of:app:)`: what the cap does per app.
    func appCapsInEffect(of device: DeviceKind) -> [String: AppCap] {
        var apps = appCaps(of: device)
        let solidCraft = appCapInEffect(of: device, app: ModuleCatalog.solidCraftApp)
        if solidCraft.isOwn { apps[ModuleCatalog.solidCraftApp] = solidCraft }
        return apps
    }

    /// The overall speed in one app (see `cap(of:app:)`).
    func capSpeed(of device: DeviceKind, app: String?) -> Double { cap(of: device, app: app).speed }
}
