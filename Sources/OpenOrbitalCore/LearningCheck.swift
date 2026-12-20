import Foundation

// "Add a Device…", step 1 and the check right before listening (docs/history/DESIGN-device-recipe.md, "Stage D, part 2"; the rules
// of DESIGN-mcp.md 3.10 and 7.3). Pure: what the IORegistry says about every HID interface in, the devices that can and can't
// be taught out. Nothing here opens a device.

/// One physical device as step 1 lists it.
public struct LearnableDevice: Hashable, Sendable, Identifiable {
    public enum Connection: String, Hashable, Sendable { case usb, bluetooth }

    public var vendorID: Int
    public var productID: Int
    /// Where it is plugged in; 0 when macOS gives none.
    public var locationID: Int
    /// As the device gives them: untrusted, never shown without quoting.
    public var name: String
    public var brand: String
    public var connection: Connection
    /// Every HID interface of the device: the whole device is checked, one interface is listened to.
    public var interfaces: [HIDInterface]
    /// Why it can't be taught (a `DeviceInterfaceCheck.Refusal` code, "supported" or "added"); nil when it can.
    public var refusal: String?
    /// The interface that would be listened to; nil when refused.
    public var interface: HIDInterface?

    public var id: String { String(format: "%04x:%04x@%x", vendorID, productID, locationID) }
    public var ids: (vendorID: Int, productID: Int) { (vendorID, productID) }
    public var canBeAdded: Bool { refusal == nil && interface != nil }
}

public enum LearningCheck {
    /// Who already reads a device with these ids: a recipe or driver that comes with the app, or one the user added.
    public enum Known: Hashable, Sendable { case supported, added }

    /// The longest name or brand shown (the window quotes and cuts it).
    public static let shownLength = 40

    /// The devices among these interfaces, those that can be added first, each list in a fixed order. What is built into
    /// the Mac or made by software (no USB or Bluetooth transport) is left out.
    public static func devices(_ interfaces: [HIDInterface], known: (Int, Int) -> Known?) -> [LearnableDevice] {
        let external = interfaces.filter { DeviceInterfaceCheck.externalTransports.contains($0.transport) }
        let byIDs = Dictionary(grouping: external) { $0.vendorID << 16 | $0.productID }
        var out: [LearnableDevice] = []
        for (_, group) in byIDs.sorted(by: { $0.key < $1.key }) {
            for device in DeviceInterfaceCheck.physicalDevices(group) { out.append(check(device, known: known)) }
        }
        return out.filter(\.canBeAdded) + out.filter { !$0.canBeAdded }
    }

    /// The whole device, as it is now. Also the check right before opening: it can have changed since step 1.
    public static func check(_ interfaces: [HIDInterface], known: (Int, Int) -> Known?) -> LearnableDevice {
        let first = interfaces.min { $0.registryID < $1.registryID }
        var device = LearnableDevice(vendorID: first?.vendorID ?? 0, productID: first?.productID ?? 0,
                                     locationID: interfaces.compactMap(\.locationID).first { $0 != 0 } ?? 0,
                                     name: interfaces.map(\.product).first { !$0.isEmpty } ?? "",
                                     brand: interfaces.map(\.manufacturer).first { !$0.isEmpty } ?? "",
                                     connection: first?.transport == "USB" ? .usb : .bluetooth,
                                     interfaces: interfaces.sorted { $0.registryID < $1.registryID }, refusal: nil, interface: nil)
        guard first != nil else { device.refusal = DeviceInterfaceCheck.Refusal.descriptorUnreadable(.empty).code; return device }
        var candidates: [(interface: HIDInterface, descriptor: HIDDescriptor)] = []
        for interface in device.interfaces {
            if let refusal = refusal(interface) { device.refusal = refusal.code; return device }
            guard let descriptor = try? HIDDescriptor.parse(interface.descriptor) else {
                device.refusal = DeviceInterfaceCheck.Refusal.descriptorUnreadable(.empty).code; return device
            }
            if let part = DeviceInterfaceCheck.forbiddenPart(of: descriptor) { device.refusal = part.code; return device }
            let primary = HIDDescriptor.Usage(page: interface.primaryUsagePage, id: interface.primaryUsage)
            guard descriptor.collections.contains(where: { $0.depth == 0 && $0.usages.contains { $0.contains(primary) } }) else {
                device.refusal = DeviceInterfaceCheck.Refusal.primaryUsageNotDeclared.code; return device
            }
            if !descriptor.fields.isEmpty { candidates.append((interface, descriptor)) }
        }
        // After the safety rules: a device the app already reads is left alone (so nothing in Open Orbital acts on what is
        // being taught).
        if let known = known(device.vendorID, device.productID) { device.refusal = known == .supported ? "supported" : "added"; return device }
        // The interface with a cap (a multi-axis controller), else a vendor's own, else the first with input.
        let ranked = candidates.sorted { rank($0.interface) < rank($1.interface) }
        guard let chosen = ranked.first else { device.refusal = DeviceInterfaceCheck.Refusal.primaryUsageNotDeclared.code; return device }
        device.interface = chosen.interface
        return device
    }

    /// The same physical device among the interfaces there are now (same ids and place); nil when it is gone.
    public static func find(_ device: LearnableDevice, in interfaces: [HIDInterface]) -> [HIDInterface]? {
        let same = interfaces.filter { $0.vendorID == device.vendorID && $0.productID == device.productID
            && DeviceInterfaceCheck.externalTransports.contains($0.transport) }
        let devices = DeviceInterfaceCheck.physicalDevices(same)
        return devices.first { ($0.compactMap(\.locationID).first { $0 != 0 } ?? 0) == device.locationID } ?? (device.locationID == 0 ? devices.first : nil)
    }

    private static func refusal(_ interface: HIDInterface) -> DeviceInterfaceCheck.Refusal? {
        if DeviceInterfaceCheck.appleVendorIDs.contains(interface.vendorID) { return .appleDevice }
        guard DeviceInterfaceCheck.externalTransports.contains(interface.transport) else { return .transport }
        // As for a recipe: a Bluetooth vendor id must come from the USB-IF to name the same maker as a USB one.
        guard interface.vendorIDSource == DeviceInterfaceCheck.usbVendorSource || (interface.vendorIDSource == nil && interface.transport == "USB") else {
            return .vendorIDSource
        }
        return nil
    }

    private static func rank(_ interface: HIDInterface) -> Int {
        if interface.primaryUsagePage == 0x01 && interface.primaryUsage == 0x08 { return 0 }
        if interface.primaryUsagePage >= 0xFF00 { return 1 }
        return 2
    }
}
