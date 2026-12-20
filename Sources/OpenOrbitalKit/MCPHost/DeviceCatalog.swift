import Foundation
import IOKit
import IOKit.hid
import OpenOrbitalBridge

/// The HID interfaces connected to this Mac, of every maker, for `list_devices` and `describe_device`
/// (docs/history/DESIGN-mcp.md 3.2 and 3.3). Read from the IORegistry only: no device is ever opened, so macOS asks for no
/// permission and nothing is read from a device.
public enum DeviceCatalog {
    /// More than any Mac has; the rest is not looked at.
    static let maxInterfaces = 512

    public static func interfaces() -> [HIDInterfaceRecord] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [HIDInterfaceRecord] = []
        while found.count < maxInterfaces, case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var properties = DeviceRegistry.properties(of: service)
            for key in [kIOHIDReportDescriptorKey, kIOHIDDeviceUsagePairsKey, kIOHIDMaxInputReportSizeKey] {
                if let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() { properties[key] = value }
            }
            if let record = record(properties) { found.append(record) }
        }
        return found
    }

    /// An interface from its IORegistry properties; nil without a vendor and product id.
    static func record(_ properties: [String: Any]) -> HIDInterfaceRecord? {
        guard let identity = DeviceIdentity.from(chain: [properties]) else { return nil }
        func number(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }
        let pairs = (properties[kIOHIDDeviceUsagePairsKey] as? [[String: Any]] ?? []).compactMap { pair -> HIDDescriptor.Usage? in
            guard let page = number(pair[kIOHIDDeviceUsagePageKey]), let usage = number(pair[kIOHIDDeviceUsageKey]) else { return nil }
            return .init(page: page, id: usage)
        }
        return HIDInterfaceRecord(identity: identity, usagePage: number(properties[kIOHIDPrimaryUsagePageKey]) ?? 0,
                                  usage: number(properties[kIOHIDPrimaryUsageKey]) ?? 0, usagePairs: pairs,
                                  descriptor: (properties[kIOHIDReportDescriptorKey] as? Data).map { [UInt8]($0) } ?? [],
                                  maxInputReportBytes: number(properties[kIOHIDMaxInputReportSizeKey]))
    }
}

/// The handles the assistant gets for devices (`d-41c2a9f0`): random, for as long as the app runs. They stand for what
/// never leaves the app: the serial number, the location and the IORegistry id.
public final class DeviceRefs: @unchecked Sendable {
    private let lock = NSLock()
    private var byKey: [String: String] = [:]
    private var byRef: [String: String] = [:]
    private let random: @Sendable () -> UInt32

    public init(random: @escaping @Sendable () -> UInt32 = { .random(in: .min ... .max) }) { self.random = random }

    func ref(for key: String) -> String {
        lock.withLock {
            if let known = byKey[key] { return known }
            var ref = ""
            repeat { ref = String(format: "d-%08x", random()) } while byRef[ref] != nil
            byKey[key] = ref; byRef[ref] = key
            return ref
        }
    }

    func key(for ref: String) -> String? { lock.withLock { byRef[ref] } }
}
