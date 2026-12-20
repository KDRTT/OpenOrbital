import Foundation

/// Which device a HID interface belongs to: the settings key of the device recipe that matches it
/// (docs/history/DESIGN-device-recipe.md, step 4). New devices come from recipes, not from code. `==`, `switch … case
/// .spaceMouseEnterprise` and `.settingsKey` work as they did when this was an enum.
public struct DeviceKind: Hashable, Sendable, CustomStringConvertible {
    /// Stable name for settings keys (`device.<settingsKey>.<key>`). Stored in users' settings: never change one.
    public let settingsKey: String

    public init(settingsKey: String) { self.settingsKey = settingsKey }

    public static let spaceMouseEnterprise = DeviceKind(settingsKey: "spaceMouseEnterprise")
    public static let cadMouseProWireless = DeviceKind(settingsKey: "cadMouseProWireless")
    /// A SpaceMouse Wireless through its USB Universal Receiver. The receiver has the product id, not the SpaceMouse.
    public static let spaceMouseWireless = DeviceKind(settingsKey: "spaceMouseWireless")
    /// Any other maker (a Logitech mouse, the trackpad).
    public static let other = DeviceKind(settingsKey: "other")
    /// A 3Dconnexion device no recipe describes.
    public static func unknown3Dconnexion(productID: Int) -> DeviceKind {
        DeviceKind(settingsKey: String(format: "3dconnexion-%04x", productID))
    }

    public static let vendor3Dconnexion = DeviceDrivers.vendor3Dconnexion

    /// The device recipe for these ids (switched on or off: it is still that device), else an unknown 3Dconnexion device
    /// or another maker's. The Universal Receiver (0xC652) is the SpaceMouse Wireless's recipe; a CadMouse on the receiver
    /// is not supported in format version 1.
    public init(vendorID: Int, productID: Int, registry: RecipeRegistry = .current) {
        if let recipe = registry.device(vendorID: vendorID, productID: productID) { self.init(settingsKey: recipe.settingsKey) }
        else if vendorID == Self.vendor3Dconnexion { self = .unknown3Dconnexion(productID: productID) }
        else { self = .other }
    }

    /// The device recipe stored under this kind's settings key, switched on or off.
    public var recipe: DeviceRecipe? { RecipeRegistry.current.device(settingsKey: settingsKey) }

    public var displayName: String {
        if let recipe { return recipe.shownName }
        if self == .other { return tr("action.device.other", "Other device") }
        if settingsKey.hasPrefix("3dconnexion-") { return tr("action.device.unknown3Dconnexion", "3Dconnexion device {id}", ["id": settingsKey.dropFirst("3dconnexion-".count).uppercased()]) }
        return settingsKey
    }

    public var is3Dconnexion: Bool { recipe.map { $0.match.vendorID == Self.vendor3Dconnexion } ?? (self != .other) }

    public var description: String { settingsKey }
}

/// What the IORegistry says about one HID interface of a device.
public struct DeviceIdentity: Hashable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public var name: String
    public var transport: String
    public var serial: String?
    public var locationID: Int?

    public init(vendorID: Int, productID: Int, name: String = "", transport: String = "", serial: String? = nil, locationID: Int? = nil) {
        self.vendorID = vendorID; self.productID = productID; self.name = name
        self.transport = transport; self.serial = serial; self.locationID = locationID
    }

    public var kind: DeviceKind { DeviceKind(vendorID: vendorID, productID: productID) }

    /// 3DxWare's driver publishes virtual mouse, keyboard and data devices for its mappings; they are not hardware.
    public var isVirtual: Bool {
        (serial?.hasPrefix("com.3dconnexion.") ?? false) || name.localizedCaseInsensitiveContains("virtual")
    }

    /// One physical device can have several HID interfaces (the CadMouse: mouse and vendor). They share this key.
    public var physicalKey: String {
        "\(String(format: "%04x:%04x", vendorID, productID))/\(serial ?? locationID.map { String($0) } ?? name)"
    }

    /// Reads the identity from a chain of IORegistry property tables, from an event service up to the root.
    /// The first entry that carries both a vendor and a product id wins.
    public static func from(chain: [[String: Any]]) -> DeviceIdentity? {
        for properties in chain {
            guard let vendor = (properties["VendorID"] as? NSNumber)?.intValue,
                  let product = (properties["ProductID"] as? NSNumber)?.intValue else { continue }
            let serial = (properties["SerialNumber"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return DeviceIdentity(vendorID: vendor, productID: product,
                                  name: properties["Product"] as? String ?? "",
                                  transport: properties["Transport"] as? String ?? "",
                                  serial: serial,
                                  locationID: (properties["LocationID"] as? NSNumber)?.intValue)
        }
        return nil
    }
}
