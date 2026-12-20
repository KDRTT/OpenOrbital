import Foundation

/// What became of one added device recipe, for the app and the settings.
public enum AddedDeviceState: Equatable, Sendable {
    /// Not there, or there without the interface the recipe names.
    case notConnected
    /// The device has a part no recipe may read; nothing was opened. The code is `DeviceInterfaceCheck.Refusal.code`.
    case refused(String)
    /// macOS refused to open it (Input Monitoring is missing, or another program holds it). Tried again on every change.
    case cannotOpen
    case listening

    public static func refused(_ refusal: DeviceInterfaceCheck.Refusal) -> AddedDeviceState { .refused(refusal.code) }

    /// As the app tells the settings screens ("refused:keyboard").
    public var text: String {
        switch self {
        case .notConnected: "notConnected"
        case .refused(let code): "refused:" + code
        case .cannotOpen: "cannotOpen"
        case .listening: "listening"
        }
    }

    public init?(text: String) {
        switch text {
        case "notConnected": self = .notConnected
        case "cannotOpen": self = .cannotOpen
        case "listening": self = .listening
        case _ where text.hasPrefix("refused:"): self = .refused(String(text.dropFirst("refused:".count)))
        default: return nil
        }
    }
}

/// Which device recipes have their device connected, and how (for the settings and the menu).
public enum ConnectedDevices {
    /// Settings key → transport. `present`: the devices macOS lists. `added`: what the driver of added recipes found; a
    /// recipe whose interface is not there is not connected, whatever its ids say. A 3Dconnexion device no recipe describes
    /// is listed under its own name, as before.
    public static func transports(_ present: [DeviceIdentity], added: [String: AddedDeviceState], registry: RecipeRegistry) -> [String: String] {
        var out: [String: String] = [:]
        for device in present {
            let recipes = registry.allRecipes.compactMap(\.device).filter { $0.match.vendorID == device.vendorID && $0.match.productID == device.productID }
            for recipe in recipes where added[recipe.settingsKey] != .notConnected { out[recipe.settingsKey] = device.transport }
            if recipes.isEmpty, device.vendorID == DeviceKind.vendor3Dconnexion {
                out[DeviceKind.unknown3Dconnexion(productID: device.productID).settingsKey] = device.transport
            }
        }
        return out
    }
}
