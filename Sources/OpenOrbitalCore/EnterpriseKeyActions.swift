import Foundation

/// The SpaceMouse Enterprise's keys by the name printed on them. The names are stored in users' settings
/// (`device.spaceMouseEnterprise.key.<name>`): never rename one.
public enum EnterpriseKeyID: String, CaseIterable, Sendable, Hashable {
    case display1, display2, display3, display4, display5, display6
    case display7, display8, display9, display10, display11, display12
    case esc, enter, tab, shift, ctrl, alt, space, menu, delete
    case v1, v2, v3, roll, topBottom, frontBack, rightLeft, lock, iso, fit

    /// The 12 keys under the screen (their command is what the screen shows above them).
    public var isDisplayKey: Bool { rawValue.hasPrefix("display") }

    /// The number of a key under the screen (1…12); nil for the others.
    public var displayNumber: Int? { isDisplayKey ? Int(rawValue.dropFirst("display".count)) : nil }

    /// Keys whose job is part of Open Orbital's screens and lock: the screen commands, the three screen switches and Lock.
    public var isAssignable: Bool { !(isDisplayKey || self == .v1 || self == .v2 || self == .v3 || self == .lock) }

    /// What the key does when nothing is assigned, in one sentence.
    public var builtIn: String {
        switch self {
        case .esc, .enter, .tab, .delete, .space: tr("action.keyDoes.sendsKey", "Sends the key to the app in front.")
        case .shift, .ctrl, .alt, .menu, .roll: tr("action.keyDoes.nothingYet", "Does nothing yet.")
        case .topBottom, .frontBack, .rightLeft: tr("action.keyDoes.standardView", "Standard view in SolidCraft. Hold for the opposite view.")
        case .iso: tr("action.keyDoes.isometric", "Isometric view in SolidCraft.")
        case .fit: tr("action.keyDoes.fitAll", "Fit all in SolidCraft.")
        case .v1, .v2, .v3: tr("action.keyDoes.showsScreen", "Shows the screen chosen for it under Apps › Layers over all apps.")
        case .lock: tr("action.keyDoes.lock", "Locks the cap to the app in front. In SolidCraft it locks rotation.")
        default: tr("action.keyDoes.runsCommand", "Runs the command shown on the screen above it.")
        }
    }

    /// The keystroke a keyboard key sends when nothing is assigned.
    public var defaultShortcut: KeyShortcut? {
        switch self {
        case .esc: KeyShortcut("escape")
        case .enter: KeyShortcut("return")
        case .tab: KeyShortcut("tab")
        case .delete: KeyShortcut("delete")
        case .space: KeyShortcut("space")
        default: nil
        }
    }
}

/// Which command each reassignable SpaceMouse key runs (own screen mode). A key without an entry does its built-in job.
public struct EnterpriseKeyActions: Equatable, Sendable {
    public var actions: [EnterpriseKeyID: ButtonAction] = [:]

    public init() {}

    public func action(for key: EnterpriseKeyID) -> ButtonAction { actions[key] ?? .passThrough }

    /// True when the key was given something other than its built-in job.
    public func isAssigned(_ key: EnterpriseKeyID) -> Bool { action(for: key) != .passThrough }

    static let prefix = "device.\(DeviceKind.spaceMouseEnterprise.settingsKey).key."

    public static func load(from defaults: UserDefaults) -> EnterpriseKeyActions {
        var value = EnterpriseKeyActions()
        for key in EnterpriseKeyID.allCases where key.isAssignable {
            if let text = defaults.string(forKey: prefix + key.rawValue) {
                let action = ButtonAction(text: text)
                if action != .passThrough { value.actions[key] = action }
            }
        }
        return value
    }

    public func save(to defaults: UserDefaults) {
        for key in EnterpriseKeyID.allCases where key.isAssignable {
            if let action = actions[key], action != .passThrough { defaults.set(action.text, forKey: Self.prefix + key.rawValue) }
            else { defaults.removeObject(forKey: Self.prefix + key.rawValue) }
        }
    }
}

public extension AppSettings {
    /// Also kept in the Any Application layout, which own mode runs the side keys from.
    var enterpriseKeys: EnterpriseKeyActions {
        get { EnterpriseKeyActions.load(from: defaults) }
        set { newValue.save(to: defaults); LayoutStore.setEnterpriseKeys(newValue, in: defaults) }
    }
}
