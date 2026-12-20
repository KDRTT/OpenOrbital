import Foundation
import IOKit
import IOKit.hid
import OpenOrbitalCore

/// Reads HID interfaces from the IORegistry for the checks before opening (docs/history/DESIGN-device-recipe.md). Read-only: it
/// opens no device.
public enum HIDInterfaceReader {
    /// Every HID interface with these ids that is there now.
    public static func interfaces(vendorID: Int, productID: Int) -> [HIDInterface] {
        let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
        matching[kIOHIDVendorIDKey] = vendorID
        matching[kIOHIDProductIDKey] = productID
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [HIDInterface] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            found.append(read(service))
            IOObjectRelease(service)
        }
        return found.sorted { $0.registryID < $1.registryID }
    }

    /// Every HID interface there is now, for "Add a Device…"'s list. Read from the IORegistry only: it opens no device.
    /// At most `limit` interfaces are read.
    public static func allInterfaces(limit: Int = 512) -> [HIDInterface] {
        let matching = IOServiceMatching(kIOHIDDeviceKey)
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [HIDInterface] = []
        while found.count < limit, case let service = IOIteratorNext(iterator), service != 0 {
            found.append(read(service))
            IOObjectRelease(service)
        }
        return found.sorted { $0.registryID < $1.registryID }
    }

    /// The name a connected device with a recipe's ids gives itself ("" when it has none); nil when it is not connected.
    public static func connectedName(_ match: DeviceRecipe.Match) -> String? {
        let found = interfaces(vendorID: match.vendorID, productID: match.productID)
        return (found.first { $0.primaryUsagePage == match.usagePage } ?? found.first)?.product
    }

    /// The HID interface with this registry id.
    public static func interface(registryID: UInt64) -> HIDInterface? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return read(service)
    }

    /// What is missing is read as what the check refuses (no transport, an empty descriptor, usage page 0).
    private static func read(_ service: io_service_t) -> HIDInterface {
        func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        func number(_ key: String) -> Int? { (value(key) as? NSNumber)?.intValue }
        return HIDInterface(registryID: DeviceRegistry.registryID(of: service),
                            vendorID: number(kIOHIDVendorIDKey) ?? 0, productID: number(kIOHIDProductIDKey) ?? 0,
                            vendorIDSource: number(kIOHIDVendorIDSourceKey), transport: value(kIOHIDTransportKey) as? String ?? "",
                            locationID: number(kIOHIDLocationIDKey), product: value(kIOHIDProductKey) as? String ?? "",
                            manufacturer: value(kIOHIDManufacturerKey) as? String ?? "",
                            primaryUsagePage: number(kIOHIDPrimaryUsagePageKey) ?? 0, primaryUsage: number(kIOHIDPrimaryUsageKey) ?? 0,
                            descriptor: (value(kIOHIDReportDescriptorKey) as? Data).map { [UInt8]($0) } ?? [],
                            maxInputReportSize: number(kIOHIDMaxInputReportSizeKey) ?? 64)
    }
}

/// The interfaces and the check's answer in words, for the log and `--device-probe`.
public enum DeviceCheckText {
    /// One interface with its descriptor as hex, and what the check finds in it whatever the recipe.
    public static func lines(_ interface: HIDInterface) -> [String] {
        var head = String(format: "interface %04x:%04x registry 0x%llx via %@, usage page 0x%x usage 0x%x, location 0x%x, max input report %d",
                          interface.vendorID, interface.productID, interface.registryID, interface.transport.isEmpty ? "?" : interface.transport,
                          interface.primaryUsagePage, interface.primaryUsage, interface.locationID ?? 0, interface.maxInputReportSize)
        if let source = interface.vendorIDSource { head += ", vendor id source \(source)" }
        let hex = interface.descriptor.map { String(format: "%02x", $0) }.joined()
        let finding: String
        do {
            finding = DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(interface.descriptor)).map { "refused (\($0.code))" } ?? "nothing a recipe may not read"
        } catch { finding = "unreadable (\(error))" }
        return [head, "descriptor (\(interface.descriptor.count) bytes): \(hex)", "descriptor check: \(finding)"]
    }

    public static func line(_ verdict: DeviceInterfaceCheck.DeviceVerdict) -> String {
        switch verdict {
        case .open(let interfaces, let warnings):
            "allowed, \(interfaces.count) interface(s)" + (warnings.isEmpty ? "" : ", warnings: \(warnings)")
        case .refused(let refusal, let interface):
            String(format: "refused (%@) by the interface on usage page 0x%x usage 0x%x", refusal.code, interface.primaryUsagePage, interface.primaryUsage)
        case .noInterface: "no interface matches the recipe"
        }
    }
}
