import Foundation

/// What a CadMouse button does. Stored as text: "default", "none", or a shortcut such as "cmd+[".
public enum ButtonAction: Equatable, Sendable, Hashable {
    /// Leave the click alone (the app or 3DxWare sees it as usual).
    case passThrough
    /// Swallow the click.
    case nothing
    case shortcut(KeyShortcut)

    public init(text: String) {
        switch text {
        case "", "default": self = .passThrough
        case "none": self = .nothing
        default: self = KeyShortcut(text).map(ButtonAction.shortcut) ?? .passThrough
        }
    }

    public var text: String {
        switch self {
        case .passThrough: "default"
        case .nothing: "none"
        case .shortcut(let shortcut): shortcut.description
        }
    }

    /// The label a stored action goes by in the settings ("cmd+z" shows as "Undo (⌘Z)"; anything else as typed).
    public static func label(forText text: String) -> String {
        presets.first { $0.text == text }?.label ?? text
    }

    /// Choices offered in the settings, with labels.
    public static var presets: [(label: String, text: String)] { [
        (tr("action.preset.default", "Default"), "default"),
        (tr("common.none", "None"), "none"),
        (tr("action.preset.back", "Back (⌘[)"), "cmd+["),
        (tr("action.preset.forward", "Forward (⌘])"), "cmd+]"),
        (tr("action.preset.missionControl", "Mission Control (⌃↑)"), "ctrl+up"),
        (tr("action.preset.appExpose", "App Exposé (⌃↓)"), "ctrl+down"),
        (tr("action.preset.previousSpace", "Previous Space (⌃←)"), "ctrl+left"),
        (tr("action.preset.nextSpace", "Next Space (⌃→)"), "ctrl+right"),
        (tr("action.preset.copy", "Copy (⌘C)"), "cmd+c"),
        (tr("action.preset.paste", "Paste (⌘V)"), "cmd+v"),
        (tr("action.preset.undo", "Undo (⌘Z)"), "cmd+z"),
        (tr("action.preset.escape", "Escape"), "escape"),
        (tr("action.preset.return", "Return"), "return"),
        (tr("action.preset.tab", "Tab"), "tab"),
        (tr("action.preset.delete", "Delete"), "delete"),
        (tr("action.preset.space", "Space"), "space"),
        (tr("action.preset.redo", "Redo (⇧⌘Z)"), "cmd+shift+z"),
        (tr("action.preset.cut", "Cut (⌘X)"), "cmd+x"),
        (tr("action.preset.save", "Save (⌘S)"), "cmd+s"),
        (tr("action.preset.selectAll", "Select All (⌘A)"), "cmd+a"),
        (tr("action.preset.find", "Find (⌘F)"), "cmd+f"),
        (tr("action.preset.closeWindow", "Close Window (⌘W)"), "cmd+w"),
        (tr("action.preset.newTab", "New Tab (⌘T)"), "cmd+t"),
        (tr("action.preset.screenshot", "Screenshot (⇧⌘4)"), "cmd+shift+4"),
    ] }
}

extension KeyShortcut: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(description) }
}

/// How the CadMouse's wheel scrolls.
public enum ScrollStyle: String, CaseIterable, Sendable {
    /// The wheel's own steps, made longer and accelerated; apps animate them as they do for a Logitech MX.
    case native
    /// Trackpad-style pixel events with phases, animated by Open Orbital.
    case smooth

    public var label: String { self == .native ? tr("settings.deviceOption.scroll.standard", "Standard") : tr("settings.deviceOption.scroll.smooth", "Smooth") }
}

/// The CadMouse's buttons that Open Orbital can reassign (left and right always stay clicks).
public enum CadMouseButton: String, CaseIterable, Sendable {
    case middle, thumbBack, thumbForward, radial

    /// Mouse button number in macOS events (measured 2026-11-28); the radial button is no mouse button.
    public var eventButton: Int? {
        switch self {
        case .middle: 2
        case .thumbBack: 3
        case .thumbForward: 4
        case .radial: nil
        }
    }

    public init?(eventButton: Int) {
        guard let match = Self.allCases.first(where: { $0.eventButton == eventButton }) else { return nil }
        self = match
    }

    public var defaultAction: ButtonAction {
        switch self {
        case .middle: .passThrough
        case .thumbBack: .shortcut(KeyShortcut("cmd+[")!)
        case .thumbForward: .shortcut(KeyShortcut("cmd+]")!)
        case .radial: .shortcut(KeyShortcut("ctrl+up")!)
        }
    }
}

/// The CadMouse Pro Wireless's settings, kept per device in UserDefaults under `device.cadMouseProWireless.*`.
/// Key names are stored in users' settings: never rename them.
public struct CadMouseSettings: Equatable, Sendable {
    public var smoothScrolling = true
    public var style = ScrollStyle.smooth
    /// 0 crisp … 1 soft.
    public var smoothness = 0.5
    /// 0.25 … 4.
    public var speed = 1.0
    /// Momentum: a fast stroke keeps coasting like a free-spinning wheel; a notch the other way stops it.
    public var glide = false
    /// 0 short … 1 long: how long a roll coasts.
    public var momentumLength = 0.5
    /// 0 none … 1 strong.
    public var acceleration = 0.7
    public var reverse = false
    /// Apps that keep the wheel's plain steps (CAD apps zoom with the wheel).
    public var excludedApps: [String] = CadMouseSettings.defaultExcludedApps
    public var buttons: [CadMouseButton: ButtonAction] = [:]

    public static let defaultExcludedApps = [
        "io.tangencylabs.solidcraft", "com.bambulab.bambu-studio", "org.blenderfoundation.blender",
        "org.freecad.FreeCAD", "com.electron.plasticity",
    ]

    public init() {}

    public func action(for button: CadMouseButton) -> ButtonAction { buttons[button] ?? button.defaultAction }

    static let prefix = "device.\(DeviceKind.cadMouseProWireless.settingsKey)."

    public static func load(from defaults: UserDefaults) -> CadMouseSettings {
        var settings = CadMouseSettings()
        func key(_ name: String) -> String { prefix + name }
        if let value = defaults.object(forKey: key("smoothScrolling")) as? Bool { settings.smoothScrolling = value }
        if let value = defaults.string(forKey: key("style")).flatMap(ScrollStyle.init(rawValue:)) { settings.style = value }
        if let value = defaults.object(forKey: key("smoothness")) as? Double { settings.smoothness = value }
        if let value = defaults.object(forKey: key("speed")) as? Double { settings.speed = value }
        if let value = defaults.object(forKey: key("glide")) as? Bool { settings.glide = value }
        if let value = defaults.object(forKey: key("momentumLength")) as? Double { settings.momentumLength = value }
        if let value = defaults.object(forKey: key("acceleration")) as? Double { settings.acceleration = value }
        if let value = defaults.object(forKey: key("reverse")) as? Bool { settings.reverse = value }
        if let value = defaults.stringArray(forKey: key("excludedApps")) {
            // Plasticity's real bundle id (an early build saved a wrong one).
            settings.excludedApps = value.map { $0 == "com.plasticity.desktop" ? "com.electron.plasticity" : $0 }
        }
        for button in CadMouseButton.allCases {
            if let text = defaults.string(forKey: key("button.\(button.rawValue)")) { settings.buttons[button] = ButtonAction(text: text) }
        }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        func key(_ name: String) -> String { Self.prefix + name }
        defaults.set(smoothScrolling, forKey: key("smoothScrolling"))
        defaults.set(style.rawValue, forKey: key("style"))
        defaults.set(smoothness, forKey: key("smoothness"))
        defaults.set(speed, forKey: key("speed"))
        defaults.set(glide, forKey: key("glide"))
        defaults.set(momentumLength, forKey: key("momentumLength"))
        defaults.set(acceleration, forKey: key("acceleration"))
        defaults.set(reverse, forKey: key("reverse"))
        defaults.set(excludedApps, forKey: key("excludedApps"))
        for button in CadMouseButton.allCases {
            if let action = buttons[button] { defaults.set(action.text, forKey: key("button.\(button.rawValue)")) }
        }
    }
}

public extension AppSettings {
    var cadMouse: CadMouseSettings {
        get { CadMouseSettings.load(from: defaults) }
        set { newValue.save(to: defaults) }
    }
}
