import Foundation

// Which connected devices an AI assistant may be told about and may ever watch (docs/history/DESIGN-mcp.md 3.2 and 3.10, ruling
// 4; docs/history/PLAN-open-platform.md, "Device rules"). Pure: what IORegistry says about a device goes in, a verdict comes out.
// The whole device is refused when ANY of its interfaces is a keyboard, keypad, mouse, pointer, pen, touch surface or
// security key, by its usage pairs or anywhere in its report descriptor (`DeviceInterfaceCheck`), and every Apple device is.

/// One HID interface as IORegistry describes it. Nothing here needs the device to be open.
public struct HIDInterfaceRecord: Hashable, Sendable {
    public var identity: DeviceIdentity
    public var usagePage: Int
    public var usage: Int
    /// `DeviceUsagePairs`: every top-level collection.
    public var usagePairs: [HIDDescriptor.Usage]
    /// `ReportDescriptor`; empty when macOS gives none.
    public var descriptor: [UInt8]
    public var maxInputReportBytes: Int?

    public init(identity: DeviceIdentity, usagePage: Int, usage: Int, usagePairs: [HIDDescriptor.Usage] = [], descriptor: [UInt8] = [],
                maxInputReportBytes: Int? = nil) {
        self.identity = identity; self.usagePage = usagePage; self.usage = usage; self.usagePairs = usagePairs
        self.descriptor = descriptor; self.maxInputReportBytes = maxInputReportBytes
    }
}

public enum DeviceEligibility {
    public enum Refusal: Hashable, Sendable {
        /// 3DxWare's virtual devices.
        case virtual
        /// Part of the Mac itself (its keyboard, trackpad and sensors).
        case builtIn
        case part(DeviceInterfaceCheck.Refusal)

        /// A stable code, for the assistant and the tests. Never change one.
        public var code: String {
            switch self {
            case .virtual: "virtual"
            case .builtIn: "built-in"
            case .part(let refusal): refusal.code
            }
        }
    }

    /// The transports of what is built into a Mac; a device without one is no device somebody plugged in or paired.
    static let builtInTransports: Set<String> = ["", "spi", "fifo", "i2c"]

    /// Why the device with these interfaces is never watched; nil when it may be.
    public static func refusal(of interfaces: [HIDInterfaceRecord]) -> Refusal? {
        for interface in interfaces {
            if interface.identity.isVirtual { return .virtual }
            if DeviceInterfaceCheck.appleVendorIDs.contains(interface.identity.vendorID) { return .part(.appleDevice) }
            if builtInTransports.contains(interface.identity.transport.lowercased()) { return .builtIn }
        }
        // The usage pairs first (they name a keyboard even when the descriptor cannot be read), then the descriptors.
        for interface in interfaces {
            let pairs = interface.usagePairs + [HIDDescriptor.Usage(page: interface.usagePage, id: interface.usage)]
            let named = HIDDescriptor(collections: [], reports: [], usages: pairs.map { .init(page: $0.page, min: $0.id, max: $0.id) })
            if let part = DeviceInterfaceCheck.forbiddenPart(of: named) { return .part(part) }
        }
        for interface in interfaces {
            do { if let part = DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(interface.descriptor)) { return .part(part) } }
            catch { return .part(.descriptorUnreadable(error as? HIDDescriptor.ParseError ?? .empty)) }
        }
        return nil
    }

    /// The interfaces grouped by device, in a fixed order.
    public static func devices(_ interfaces: [HIDInterfaceRecord]) -> [(key: String, interfaces: [HIDInterfaceRecord])] {
        Dictionary(grouping: interfaces, by: \.identity.physicalKey).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}
