import Foundation

// The core's device drivers (docs/history/DESIGN-device-recipe.md, "Driver table"). A device recipe can only name a driver; what
// the driver drives and which device ids it accepts are core code, so a recipe can never aim the screen writer or the
// lights at another device. The drivers themselves (TDxDirect, CadMouseController, SpaceMouseWirelessController) read
// their ids from here, and tests check that they agree.

public enum DeviceDrivers {
    /// A device id a driver accepts: vendor and product, and the interface it opens (usage page, and usage when known).
    public struct Accepted: Hashable, Sendable {
        public var vendorID: Int
        public var productID: Int
        public var usagePage: Int?
        public var usage: Int?
        /// A recipe may leave the interface out: the device has only one. It may still not name another one.
        public var interfaceIsOptional = false

        /// True when a recipe's `match` is this id (its interface must be the driver's when the driver names one).
        public func accepts(_ match: DeviceRecipe.Match) -> Bool {
            guard match.vendorID == vendorID, match.productID == productID else { return false }
            if usagePage == nil || (interfaceIsOptional && match.usagePage == nil) { return true }
            return match.usagePage == usagePage && (usage == nil || match.usage == usage)
        }
    }

    public struct Driver: Hashable, Sendable {
        public var name: String
        public var accepts: [Accepted]
        /// The screen it writes, in pixels.
        public var screen: (width: Int, height: Int)?
        public var lights: [String] = []
        public var pointer = false
        public var wheel = false
        public var battery = false
        /// It has setup checks (the settings' Tools tab).
        public var hasSetupChecks = false

        public static func == (a: Driver, b: Driver) -> Bool { a.name == b.name }
        public func hash(into hasher: inout Hasher) { hasher.combine(name) }

        /// The first id it accepts (the drivers open exactly this one).
        public var device: Accepted { accepts[0] }
    }

    public static let vendor3Dconnexion = 0x256F
    /// Logitech, whose 0xC6xx products are 3Dconnexion's older 3D mice.
    public static let vendorLogitech = 0x046D

    /// A 3Dconnexion device by its ids (vendor 0x256F, or one of Logitech's 3Dconnexion products 0xC600…0xC6FF): 3DxWare
    /// reads it while 3DconnexionHelper runs, so an added recipe for it is left alone then (stage D ruling, 2026-12-16).
    public static func is3DxWareDevice(vendorID: Int, productID: Int) -> Bool {
        vendorID == vendor3Dconnexion || (vendorID == vendorLogitech && (0xC600...0xC6FF).contains(productID))
    }

    /// The SpaceMouse Enterprise: its screen and lights over USB interface 0 and HID (TDxDirect). It opens the device and
    /// hands over the raw reports; the recipe's `input` says what they mean. Its one HID interface is a multi-axis
    /// controller (page 0x01, usage 0x08; measured 2026-12-16).
    public static let enterprise = Driver(name: "tdx-enterprise",
                                          accepts: [Accepted(vendorID: vendor3Dconnexion, productID: 0xC633, usagePage: 0x0001, usage: 0x0008,
                                                             interfaceIsOptional: true)],
                                          screen: (640, 150), lights: ["ring", "lockKey"], hasSetupChecks: true)
    /// The CadMouse Pro Wireless: pointer, wheel and battery (a pointer device is always a core driver).
    public static let cadMouse = Driver(name: "tdx-cadmouse", accepts: [Accepted(vendorID: vendor3Dconnexion, productID: 0xC654)],
                                        pointer: true, wheel: true, battery: true, hasSetupChecks: true)
    /// The Universal Receiver's six-axis channel (a SpaceMouse Wireless): battery. It opens the device and the recipe's
    /// `input` says what its reports mean. Writes nothing.
    public static let receiver = Driver(name: "tdx-receiver",
                                        accepts: [Accepted(vendorID: vendor3Dconnexion, productID: 0xC652, usagePage: 0xFF00)],
                                        battery: true)

    public static let all = [enterprise, cadMouse, receiver]

    public static func driver(named name: String) -> Driver? { all.first { $0.name == name } }
}
