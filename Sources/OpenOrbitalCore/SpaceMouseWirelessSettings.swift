import Foundation

/// The SpaceMouse Wireless's two buttons. The names are stored in users' settings
/// (`device.spaceMouseWireless.button.<name>`): never rename one.
public enum WirelessButton: String, CaseIterable, Sendable, Hashable {
    case left, right

    /// Bit in the button report (report 3, byte 1).
    public var mask: UInt8 { self == .left ? 0x01 : 0x02 }
}

/// What a SpaceMouse Wireless button does: a SolidCraft view through the navigation bridge, or a keystroke to the app
/// in front. Stored as text: `view:<name>` for a view, otherwise `ButtonAction`'s text (`none`, `cmd+z`, …).
public enum WirelessButtonAction: Equatable, Sendable, Hashable {
    case view(String)
    case action(ButtonAction)

    /// The bridge's standard views (SolidCraft docs/3d-mouse.md).
    public static let views = ["top", "bottom", "front", "back", "left", "right", "iso", "fit"]

    public init(text: String) {
        if text.hasPrefix("view:"), Self.views.contains(String(text.dropFirst(5))) { self = .view(String(text.dropFirst(5))) }
        else { self = .action(ButtonAction(text: text)) }
    }

    public var text: String {
        switch self {
        case .view(let name): "view:" + name
        case .action(let action): action.text
        }
    }

    /// Choices for the settings, with labels: the SolidCraft views first, then the keystroke presets.
    public static var presets: [(label: String, text: String)] {
        let views: [(label: String, text: String)] = [
            (tr("action.preset.viewFit", "Fit All (SolidCraft)"), "view:fit"), (tr("action.preset.viewIso", "Isometric View (SolidCraft)"), "view:iso"),
            (tr("action.preset.viewTop", "Top View (SolidCraft)"), "view:top"), (tr("action.preset.viewBottom", "Bottom View (SolidCraft)"), "view:bottom"),
            (tr("action.preset.viewFront", "Front View (SolidCraft)"), "view:front"), (tr("action.preset.viewBack", "Back View (SolidCraft)"), "view:back"),
            (tr("action.preset.viewRight", "Right View (SolidCraft)"), "view:right"), (tr("action.preset.viewLeft", "Left View (SolidCraft)"), "view:left")]
        let keys = ButtonAction.presets.filter { $0.text != "default" }
        return views + keys
    }
}

/// Settings of the SpaceMouse Wireless: its buttons. Its SolidCraft axes and speed are `AppSettings.wirelessBridgeAxes`
/// and `wirelessBridgeSpeed`.
public struct SpaceMouseWirelessSettings: Equatable, Sendable {
    public var buttons: [WirelessButton: WirelessButtonAction] = [:]

    public init() {}

    /// Out of the box the right button fits the model in the view (as 3DxWare's default) and the left one shows the
    /// isometric view.
    public static func defaultAction(for button: WirelessButton) -> WirelessButtonAction {
        button == .left ? .view("iso") : .view("fit")
    }

    public func action(for button: WirelessButton) -> WirelessButtonAction {
        buttons[button] ?? Self.defaultAction(for: button)
    }

    static let prefix = "device.\(DeviceKind.spaceMouseWireless.settingsKey).button."

    public static func load(from defaults: UserDefaults) -> SpaceMouseWirelessSettings {
        var value = SpaceMouseWirelessSettings()
        for button in WirelessButton.allCases {
            if let text = defaults.string(forKey: prefix + button.rawValue) { value.buttons[button] = WirelessButtonAction(text: text) }
        }
        return value
    }

    public func save(to defaults: UserDefaults) {
        for button in WirelessButton.allCases {
            if let action = buttons[button], action != Self.defaultAction(for: button) {
                defaults.set(action.text, forKey: Self.prefix + button.rawValue)
            } else {
                defaults.removeObject(forKey: Self.prefix + button.rawValue)
            }
        }
    }
}

public extension AppSettings {
    var spaceMouseWireless: SpaceMouseWirelessSettings {
        get { SpaceMouseWirelessSettings.load(from: defaults) }
        set { newValue.save(to: defaults) }
    }

    /// Which cap axis drives which SolidCraft movement for the SpaceMouse Wireless (its own, apart from the Enterprise).
    var wirelessBridgeAxes: BridgeAxes {
        get { BridgeAxes.load(from: defaults, kind: .spaceMouseWireless) }
        set { newValue.save(to: defaults, kind: .spaceMouseWireless) }
    }

    /// Overall speed of the SpaceMouse Wireless in SolidCraft (0.25…4).
    var wirelessBridgeSpeed: Double {
        get { min(max(defaults.object(forKey: "device.spaceMouseWireless.bridgeSpeed") as? Double ?? 1, 0.25), 4) }
        set { defaults.set(min(max(newValue, 0.25), 4), forKey: "device.spaceMouseWireless.bridgeSpeed") }
    }
}
