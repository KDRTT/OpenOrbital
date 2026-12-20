import Foundation

// Stage D: may a recipe read this device at all? (docs/history/DESIGN-device-recipe.md, ruling 4 and "Apple over Bluetooth".)
// `DeviceInterfaceCheck.check` answers for one interface. This asks it for every HID interface of the physical device: one
// refused interface (the keyboard half of a composite device) refuses them all. Pure: the caller reads the interfaces from
// the IORegistry and opens nothing before this says `open`.

/// One HID interface as the IORegistry describes it, without opening it.
public struct HIDInterface: Hashable, Sendable {
    /// The IORegistry entry: the interface that was checked is the one that is opened.
    public var registryID: UInt64
    public var vendorID: Int
    public var productID: Int
    /// Who gave the vendor id: 1 the Bluetooth SIG (a company id), 2 the USB-IF. Nil over USB.
    public var vendorIDSource: Int?
    /// "USB", "Bluetooth", "Bluetooth Low Energy"; "SPI", "FIFO" and others for what is built into a Mac.
    public var transport: String
    /// Where the device is plugged in: the same for every interface of one device. Nil or 0 when macOS gives none.
    public var locationID: Int?
    public var product: String
    /// The maker's name as the device gives it ("" when it gives none). Untrusted, like `product`.
    public var manufacturer: String
    public var primaryUsagePage: Int
    public var primaryUsage: Int
    public var descriptor: [UInt8]
    public var maxInputReportSize: Int

    public init(registryID: UInt64, vendorID: Int, productID: Int, vendorIDSource: Int? = nil, transport: String = "USB",
                locationID: Int? = nil, product: String = "", manufacturer: String = "", primaryUsagePage: Int, primaryUsage: Int, descriptor: [UInt8],
                maxInputReportSize: Int = 64) {
        self.registryID = registryID; self.vendorID = vendorID; self.productID = productID; self.vendorIDSource = vendorIDSource
        self.transport = transport; self.locationID = locationID; self.product = product; self.manufacturer = manufacturer
        self.primaryUsagePage = primaryUsagePage; self.primaryUsage = primaryUsage; self.descriptor = descriptor
        self.maxInputReportSize = maxInputReportSize
    }
}

public extension DeviceInterfaceCheck {
    /// `VendorIDSource` values (Bluetooth Device ID profile).
    static let bluetoothVendorSource = 1, usbVendorSource = 2
    /// How a device a recipe may read is connected. Everything else is built into the Mac or made by software.
    /// macOS writes Bluetooth Low Energy with spaces (`kIOHIDTransportBluetoothLowEnergyValue`); older versions without.
    static let externalTransports: Set<String> = ["USB", "Bluetooth", "Bluetooth Low Energy", "BluetoothLowEnergy"]

    enum DeviceVerdict: Hashable, Sendable {
        /// Every interface of the device passed; these are the ones the recipe's `match` names.
        case open([HIDInterface], warnings: [Warning])
        /// One interface refuses the whole device.
        case refused(Refusal, by: HIDInterface)
        /// The device is not there, or it has no interface with the recipe's usage page and usage.
        case noInterface

        public var refusal: Refusal? { if case .refused(let refusal, _) = self { refusal } else { nil } }
    }

    /// The physical devices among interfaces with one vendor and product id, by where they are plugged in. An interface
    /// without a location could belong to any of them, so it counts for all.
    static func physicalDevices(_ interfaces: [HIDInterface]) -> [[HIDInterface]] {
        func hasPlace(_ i: HIDInterface) -> Bool { (i.locationID ?? 0) != 0 }
        let unplaced = interfaces.filter { !hasPlace($0) }
        let placed = Dictionary(grouping: interfaces.filter(hasPlace), by: { $0.locationID! }).sorted { $0.key < $1.key }
        if placed.isEmpty { return unplaced.isEmpty ? [] : [unplaced] }
        return placed.map { $0.value + unplaced }
    }

    /// May the reader open `recipe`'s interface of this one physical device? `interfaces`: all its HID interfaces.
    static func checkDevice(_ interfaces: [HIDInterface], recipe: DeviceRecipe) -> DeviceVerdict {
        var matching: [HIDInterface] = [], found: [Warning] = []
        for interface in interfaces {
            if appleVendorIDs.contains(interface.vendorID) { return .refused(.appleDevice, by: interface) }
            guard externalTransports.contains(interface.transport) else { return .refused(.transport, by: interface) }
            // A recipe names USB ids; a Bluetooth company id with the same number is another maker. Over USB macOS gives no
            // source (the id is a USB one); over Bluetooth a missing source says nothing, so it is refused too.
            guard interface.vendorIDSource == usbVendorSource || (interface.vendorIDSource == nil && interface.transport == "USB") else {
                return .refused(.vendorIDSource, by: interface)
            }
            switch check(descriptor: interface.descriptor, primaryUsagePage: interface.primaryUsagePage, primaryUsage: interface.primaryUsage,
                         vendorID: interface.vendorID, recipe: recipe) {
            case .allowed(let warnings):
                guard interface.productID == recipe.match.productID else { continue }
                matching.append(interface); found += warnings
            // The device's other interfaces: they passed every safety rule (the page and usage are compared last).
            case .refused(.usagePageDiffers), .refused(.usageDiffers): continue
            case .refused(let refusal): return .refused(refusal, by: interface)
            }
        }
        return matching.isEmpty ? .noInterface : .open(matching, warnings: found)
    }
}
