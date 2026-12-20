import Foundation

// Focus: which layout each part of a device uses (docs/history/PLAN-app-layouts.md, stage 3). Pure data, the stored settings
// and one pure resolver: no device, no AppKit. The stored names never change (`storedSettingsKeysNeverChange`).

/// A part of a device that can follow an app by itself.
public enum FocusPart: String, CaseIterable, Sendable {
    /// The display keys and the screen above them.
    case display
    /// The side keys (Esc, Fit, the view keys, …).
    case keys
    case cap
    /// A mouse's buttons (CadMouse).
    case buttons
    case wheel
}

/// What an app with a layout does when it comes to the front.
public enum FocusBehaviour: String, CaseIterable, Sendable {
    /// The device switches to the app's layout.
    case magnetic
    /// The device does not switch by itself; the app's layout is used when the user chooses it (the Lock, or picking it).
    case onRequest = "request"
}

/// An app's focus settings on one device.
public struct AppFocus: Equatable, Sendable {
    public var behaviour: FocusBehaviour
    /// When the app's module calls for the user (a Claude chat waits), the device jumps to its layout until the user acted.
    public var attentionSnap: Bool

    public init(behaviour: FocusBehaviour = .magnetic, attentionSnap: Bool = false) {
        self.behaviour = behaviour; self.attentionSnap = attentionSnap
    }
}

/// Where a part of a device takes its layout from.
public enum PartFocus: Hashable, Sendable {
    /// The focus rules: magnetic apps, the Lock, attention, layers.
    case follow
    /// Always this app's layout (bundle id), whatever is in front or locked: the cap stays on SolidCraft.
    case app(String)

    /// "follow", or the app's bundle id.
    public var text: String {
        switch self {
        case .follow: "follow"
        case .app(let bundleID): bundleID
        }
    }

    public init(text: String) { self = text == "follow" || text.isEmpty ? .follow : .app(text) }
}

/// A device's focus settings. Missing values are the defaults: every app magnetic, no attention snap, every part follows,
/// the Lock pins every part.
public struct FocusSettings: Equatable, Sendable {
    /// Per app (bundle id); an app that isn't listed has `AppFocus()`.
    public var apps: [String: AppFocus]
    /// Per part; a part that isn't listed follows.
    public var parts: [FocusPart: PartFocus]
    /// The parts the Lock key pins to the locked app.
    public var lockParts: Set<FocusPart>

    public init(apps: [String: AppFocus] = [:], parts: [FocusPart: PartFocus] = [:], lockParts: Set<FocusPart> = Set(FocusPart.allCases)) {
        self.apps = apps; self.parts = parts.filter { $0.value != .follow }; self.lockParts = lockParts
    }

    public func app(_ bundleID: String) -> AppFocus { apps[bundleID] ?? AppFocus() }
    public func part(_ part: FocusPart) -> PartFocus { parts[part] ?? .follow }

    // MARK: Stored settings

    public static let prefix = "focus."

    /// `focus.<device>.app.<bundle id>.behaviour`: "magnetic" or "request".
    public static func behaviourKey(device: String, app: String) -> String { prefix + device + ".app." + app + ".behaviour" }
    /// `focus.<device>.app.<bundle id>.snap`: true for attention snap.
    public static func snapKey(device: String, app: String) -> String { prefix + device + ".app." + app + ".snap" }
    /// `focus.<device>.part.<part>`: the bundle id the part stays on (absent: it follows).
    public static func partKey(device: String, part: FocusPart) -> String { prefix + device + ".part." + part.rawValue }
    /// `focus.<device>.lock`: the parts the Lock key pins, as a list of part names (absent: every part).
    public static func lockKey(device: String) -> String { prefix + device + ".lock" }

    /// A device's focus settings (unknown values are skipped, so a newer version's text costs only itself).
    public static func load(from defaults: UserDefaults, device: String) -> FocusSettings {
        let appPrefix = prefix + device + ".app."
        var apps: [String: AppFocus] = [:]
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(appPrefix) {
            let rest = String(key.dropFirst(appPrefix.count))
            if rest.hasSuffix(".behaviour"), let text = value as? String, let behaviour = FocusBehaviour(rawValue: text) {
                apps[String(rest.dropLast(".behaviour".count)), default: AppFocus()].behaviour = behaviour
            } else if rest.hasSuffix(".snap"), let snap = value as? Bool {
                apps[String(rest.dropLast(".snap".count)), default: AppFocus()].attentionSnap = snap
            }
        }
        var parts: [FocusPart: PartFocus] = [:]
        for part in FocusPart.allCases {
            if let text = defaults.string(forKey: partKey(device: device, part: part)) { parts[part] = PartFocus(text: text) }
        }
        let lockParts = (defaults.stringArray(forKey: lockKey(device: device))).map { Set($0.compactMap(FocusPart.init(rawValue:))) }
        return FocusSettings(apps: apps.filter { !$0.key.isEmpty }, parts: parts, lockParts: lockParts ?? Set(FocusPart.allCases))
    }

    /// Writes the settings; a default value removes its key, so only what differs from the defaults is stored.
    public func save(to defaults: UserDefaults, device: String) {
        let old = Self.load(from: defaults, device: device)
        for app in Set(old.apps.keys).union(apps.keys) {
            let focus = self.app(app)
            let behaviourKey = Self.behaviourKey(device: device, app: app), snapKey = Self.snapKey(device: device, app: app)
            if focus.behaviour == .magnetic { defaults.removeObject(forKey: behaviourKey) } else { defaults.set(focus.behaviour.rawValue, forKey: behaviourKey) }
            if focus.attentionSnap { defaults.set(true, forKey: snapKey) } else { defaults.removeObject(forKey: snapKey) }
        }
        for part in FocusPart.allCases {
            let key = Self.partKey(device: device, part: part)
            if case .app(let bundleID) = self.part(part) { defaults.set(bundleID, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        if lockParts == Set(FocusPart.allCases) { defaults.removeObject(forKey: Self.lockKey(device: device)) }
        else { defaults.set(FocusPart.allCases.filter(lockParts.contains).map(\.rawValue), forKey: Self.lockKey(device: device)) }
    }
}

// MARK: The focus resolver

/// Where a part of a device takes its layout from right now.
public enum FocusSource: Hashable, Sendable {
    /// A layer (a layout's id), shown over every app.
    case layer(String)
    /// This app's layout (bundle id).
    case app(String)
    /// The device's Any Application layout.
    case anyApp
}

/// Everything the focus of one device depends on, at one moment.
public struct FocusInput: Sendable {
    /// The app in front (bundle id), nil when unknown.
    public var frontApp: String?
    /// The app the device is locked onto (the Lock key), nil when not locked.
    public var lock: String?
    /// The app whose module calls for the user (a Claude chat waits), nil when none does (or the user dismissed it).
    public var attention: String?
    /// The layer shown, nil when none is.
    public var layer: String?
    public var settings: FocusSettings
    /// Per part, the apps that have a layout for it. A part that isn't listed has one for every app (the cap: every app
    /// gets the device's cap behaviour, its module's when it has one).
    public var layouts: [FocusPart: Set<String>]

    public init(frontApp: String? = nil, lock: String? = nil, attention: String? = nil, layer: String? = nil,
                settings: FocusSettings = FocusSettings(), layouts: [FocusPart: Set<String>] = [:]) {
        self.frontApp = frontApp; self.lock = lock; self.attention = attention; self.layer = layer
        self.settings = settings; self.layouts = layouts
    }

    public func hasLayout(_ part: FocusPart, _ app: String) -> Bool { layouts[part].map { $0.contains(app) } ?? true }
}

/// What each part of a device had: the app it followed last. An app that has no layout for a part (ignored) or is on
/// request leaves the part as it was, so switching to Finder does not blank the screen.
public struct FocusState: Equatable, Sendable {
    public var followed: [FocusPart: String]

    public init(followed: [FocusPart: String] = [:]) { self.followed = followed }

    /// The user chose an app's layout (picked it on the device or in the menu): the parts follow it until a magnetic app
    /// comes to the front. Only the parts for which the app has a layout.
    public mutating func pick(_ app: String, parts: [FocusPart] = FocusPart.allCases, layouts: [FocusPart: Set<String>] = [:]) {
        for part in parts where layouts[part].map({ $0.contains(app) }) ?? true { followed[part] = app }
    }
}

/// Which layout each part of a device uses. Pure: the same input and state give the same answer.
///
/// For each part, the first rule that applies wins:
/// 1. The part is pinned to an app in the settings (`PartFocus.app`): that app's layout, always.
/// 2. Attention snap: an app calls for the user, its snap setting is on and it has a layout for the part.
/// 3. A layer is shown and the part is one layers cover (`layerParts`): the layer, until the user leaves it.
/// 4. The device is locked onto an app and the Lock pins this part: that app's layout (when it has none, the part
///    keeps what it had); the app in front changes nothing.
/// 5. The app in front has a layout for the part and is magnetic: its layout.
/// 6. Otherwise (on request, or no layout: ignored) the part keeps what it had; Any Application when it never had one.
///
/// The state remembers what each part had. Attention and layers do not change it, so the part comes back where it was
/// once the user acted or left the layer. The lock does: after unlocking, the part keeps the locked app's layout until
/// a magnetic app comes to the front.
public enum FocusResolver {
    /// The parts a layer covers: the display keys (stage 2: the side keys follow the apps while a layer is shown).
    public static let layerParts: Set<FocusPart> = [.display]

    public static func resolve(_ input: FocusInput, state: inout FocusState,
                               parts: [FocusPart] = FocusPart.allCases) -> [FocusPart: FocusSource] {
        var out: [FocusPart: FocusSource] = [:]
        for part in parts { out[part] = source(part, input, &state) }
        return out
    }

    static func source(_ part: FocusPart, _ input: FocusInput, _ state: inout FocusState) -> FocusSource {
        let settings = input.settings
        if case .app(let app) = settings.part(part) { return .app(app) }
        // What the part follows when nothing is on top of it.
        let lockApplies = input.lock != nil && settings.lockParts.contains(part)
        if lockApplies, let lock = input.lock {
            if input.hasLayout(part, lock) { state.followed[part] = lock }
        } else if let front = input.frontApp, input.hasLayout(part, front), settings.app(front).behaviour == .magnetic {
            state.followed[part] = front
        }
        if let app = input.attention, settings.app(app).attentionSnap, input.hasLayout(part, app) { return .app(app) }
        if let layer = input.layer, layerParts.contains(part) { return .layer(layer) }
        return state.followed[part].map(FocusSource.app) ?? .anyApp
    }
}
