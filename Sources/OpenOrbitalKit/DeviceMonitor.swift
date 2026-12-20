import Foundation
import IOKit
import IOKit.hid
import OpenOrbitalCore

/// Reads IORegistry entries. Read-only: it never opens, seizes or writes a device.
public enum DeviceRegistry {
    /// Properties of the entry with this registry id and of its parents (service plane), nearest first.
    public static func propertyChain(registryID: UInt64, maxDepth: Int = 12) -> [[String: Any]] {
        guard let matching = IORegistryEntryIDMatching(registryID) else { return [] }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)   // consumes `matching`
        guard service != 0 else { return [] }
        return propertyChain(of: service, maxDepth: maxDepth)   // releases `service`
    }

    /// Walks up from `entry` (released here) and collects each entry's properties.
    static func propertyChain(of entry: io_registry_entry_t, maxDepth: Int) -> [[String: Any]] {
        var chain: [[String: Any]] = []
        var current = entry
        for _ in 0..<maxDepth {
            chain.append(properties(of: current))
            var parent: io_registry_entry_t = 0
            let result = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            guard result == KERN_SUCCESS, parent != 0 else { return chain }
            current = parent
        }
        IOObjectRelease(current)
        return chain
    }

    static func properties(of entry: io_registry_entry_t) -> [String: Any] {
        var result: [String: Any] = [:]
        for key in ["VendorID", "ProductID", "Product", "Transport", "SerialNumber", "LocationID", "PrimaryUsagePage", "PrimaryUsage"] {
            if let value = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                result[key] = value
            }
        }
        return result
    }

    static func registryID(of entry: io_registry_entry_t) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(entry, &id)
        return id
    }
}

/// One HID interface of a 3Dconnexion device appearing or going away.
public struct DeviceChange: Sendable {
    public enum Kind: Sendable { case connected, disconnected }
    public var kind: Kind
    public var registryID: UInt64
    public var identity: DeviceIdentity
    public var usagePage: Int?
    public var usage: Int?
}

/// Watches for HID interfaces of 3Dconnexion (vendor 0x256F) and of the devices recipes name (`follow`) being plugged in, woken over Bluetooth, unplugged or put to sleep.
///
/// It uses IOKit match notifications only: the devices are never opened (so no Input Monitoring prompt), never seized and
/// never written. 3DxWare's virtual devices are skipped. Callbacks arrive on the main run loop.
@MainActor
public final class DeviceMonitor {
    public private(set) var interfaces: [UInt64: DeviceChange] = [:]
    public var onChange: ((DeviceChange) -> Void)?

    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var arrivals: Set<io_iterator_t> = []
    /// The devices of other makers that a recipe names.
    private var others: Set<DeviceIDs> = []

    public init() {}

    /// The devices to watch besides 3Dconnexion's: those of the recipes there are, switched on or off.
    nonisolated public static func others(in registry: RecipeRegistry) -> Set<DeviceIDs> {
        Set(registry.allRecipes.compactMap(\.device).filter { $0.match.vendorID != DeviceKind.vendor3Dconnexion }
            .map { DeviceIDs(vendorID: $0.match.vendorID, productID: $0.match.productID) })
    }

    /// Watches these devices too. What was there stays; `onChange` tells every interface again when the set changed.
    public func follow(_ ids: Set<DeviceIDs>) {
        guard ids != others else { return }
        others = ids
        if port != nil { stop(); start() }
    }

    /// Physical devices present now, one entry per device (an interface list collapsed by `physicalKey`).
    public var devices: [DeviceIdentity] {
        var seen: [String: DeviceIdentity] = [:]
        for change in interfaces.values { seen[change.identity.physicalKey] = change.identity }
        return seen.values.sorted { $0.name < $1.name }
    }

    public func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let watched: [(vendor: Int, product: Int?)] = [(DeviceKind.vendor3Dconnexion, nil)] + others.map { ($0.vendorID, $0.productID) }
        for (vendor, product) in watched { for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
            matching[kIOHIDVendorIDKey] = vendor
            if let product { matching[kIOHIDProductIDKey] = product }
            var iterator: io_iterator_t = 0
            let callback: IOServiceMatchingCallback = { context, iterator in
                guard let context else { return }
                let monitor = Unmanaged<DeviceMonitor>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { monitor.drain(iterator) }
            }
            // The callback runs on the main run loop, which this source was added to.
            guard IOServiceAddMatchingNotification(port, type, matching, callback, context, &iterator) == KERN_SUCCESS else { continue }
            iterators.append(iterator)
            if type == kIOFirstMatchNotification { arrivals.insert(iterator) }
            drain(iterator)   // reports what is already there and arms the notification
        } }
    }

    public func stop() {
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        arrivals = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
        interfaces = [:]
    }

    private func drain(_ iterator: io_iterator_t) {
        let arriving = arrivals.contains(iterator)
        while case let service = IOIteratorNext(iterator), service != 0 {
            let id = DeviceRegistry.registryID(of: service)
            let properties = DeviceRegistry.properties(of: service)
            IOObjectRelease(service)
            if !arriving {
                // Terminated: the properties may already be gone, so report what was seen at connect time.
                guard let known = interfaces[id] else { continue }
                interfaces[id] = nil
                var change = known; change.kind = .disconnected
                onChange?(change)
                continue
            }
            guard let identity = DeviceIdentity.from(chain: [properties]), !identity.isVirtual else { continue }
            let change = DeviceChange(kind: .connected, registryID: id, identity: identity,
                                      usagePage: (properties["PrimaryUsagePage"] as? NSNumber)?.intValue,
                                      usage: (properties["PrimaryUsage"] as? NSNumber)?.intValue)
            interfaces[id] = change
            onChange?(change)
        }
    }
}
