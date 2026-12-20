import Foundation

// Stage D: reads a HID report descriptor (the byte string macOS keeps for each HID interface, IORegistry key
// "ReportDescriptor") into its collections and its reports, so `DeviceInterfaceCheck` can refuse any interface with a
// keyboard, keypad, mouse, pointer, wheel, pen, touch or security-key part (docs/history/DESIGN-device-recipe.md, "Ruling for
// stage D"). Pure: no IOKit. The bytes come from a device, so every number is bounded and a descriptor that cannot be read
// to the end is an error, never a partial result; the caller refuses the interface then.
//
// The item format is HID 1.11, section 6.2.2: a prefix byte with bSize (bits 0-1: 0, 1, 2 or 4 data bytes), bType (bits
// 2-3: main, global, local, reserved) and bTag (bits 4-7); 0xFE starts a long item.

/// A parsed HID report descriptor.
public struct HIDDescriptor: Hashable, Sendable {
    /// A usage: its page and its id within the page.
    public struct Usage: Hashable, Sendable, CustomStringConvertible {
        public var page: Int
        public var id: Int
        public init(page: Int, id: Int) { self.page = page; self.id = id }
        public var description: String { String(format: "0x%04X:0x%04X", page, id) }
    }

    /// Usages page:min…max (a single usage is a range of one). Ranges are never expanded into lists.
    public struct UsageRange: Hashable, Sendable {
        public var page: Int
        public var min: Int
        public var max: Int
        public func contains(_ usage: Usage) -> Bool { usage.page == page && (min...max).contains(usage.id) }
        public func touches(page: Int) -> Bool { self.page == page }
    }

    public struct Collection: Hashable, Sendable {
        /// 0 physical, 1 application, 2 logical, 3 report, 4 named array, 5 usage switch, 6 usage modifier, 0x80-0xFF vendor.
        public var type: Int
        /// Its usage: the first usage before it (the minimum of a range), nil when it has none.
        public var usage: Usage?
        /// Every reading of its usages. A short usage takes the page in force at the usage item; HID 1.11 is read both
        /// ways by real parsers when the page changes before the collection item, so the page in force at the
        /// collection item is added too. The check refuses on any of them.
        public var usages: [UsageRange]
        /// 0 for a top-level collection.
        public var depth: Int
        /// Index of the enclosing collection.
        public var parent: Int?
    }

    public enum ReportKind: String, Hashable, Sendable { case input, output, feature }

    public struct Report: Hashable, Sendable {
        public var kind: ReportKind
        /// 0 when the descriptor uses no report ids.
        public var id: Int
        /// The data bits of all its fields.
        public var bits: Int
        /// Its length in bytes as a recipe counts them: byte 0 is the report id (for a device without report ids, the 0 the
        /// driver puts in front), then the data.
        public var length: Int { 1 + (bits + 7) / 8 }
    }

    /// The fields of one Input item: `count` values of `size` bits, one after the other. What a report's bits are, as far as
    /// the device says (learning mode starts from it; the check does not use it).
    public struct Field: Hashable, Sendable {
        public var reportID: Int
        /// Where its first bit is, counted from the first data bit (byte 1 of a report as a recipe counts bytes).
        public var firstBit: Int
        public var size: Int
        public var count: Int
        /// Padding: never carries anything.
        public var isConstant: Bool
        /// Each value is one control; otherwise (an array) each value names the control that is on.
        public var isVariable: Bool
        public var page: Int
        public var logicalMinimum: Int
        public var logicalMaximum: Int
        /// The usages it names, in order.
        public var usages: [UsageRange]

        /// The usage of its value number `index`: the named ones in order, the last one for the rest.
        public func usage(at index: Int) -> Usage? {
            var left = index
            for range in usages {
                let size = range.max - range.min + 1
                if left < size { return Usage(page: range.page, id: range.min + left) }
                left -= size
            }
            return usages.last.map { Usage(page: $0.page, id: $0.max) }
        }
    }

    public enum ParseError: Error, Hashable, Sendable {
        case empty
        case tooLong(Int)
        /// An item runs past the end.
        case truncated(at: Int)
        /// A long item (0xFE): HID 1.11 defines none, so its meaning is unknown.
        case longItem(at: Int)
        /// bType 3 other than 0xFE, or a tag HID 1.11 reserves.
        case reservedItem(at: Int)
        case endWithoutCollection(at: Int)
        case collectionNotClosed
        case tooDeep(at: Int)
        case tooManyCollections(at: Int)
        case popWithoutPush(at: Int)
        case pushTooDeep(at: Int)
        /// Report ID 0 or above 255.
        case badReportID(at: Int)
        /// Some reports have an id and others not.
        case mixedReportIDs(at: Int)
        /// A report size, count or length beyond the bounds below.
        case absurdSize(at: Int)
        /// A usage page above 0xFFFF, a usage range without both ends, backwards, or across pages.
        case badUsage(at: Int)
        case badDelimiter(at: Int)
        case reservedCollectionType(at: Int)
        case tooManyItems(at: Int)

        /// A stable code for logs and tests.
        public var code: String {
            switch self {
            case .empty: "empty"
            case .tooLong: "too-long"
            case .truncated: "truncated"
            case .longItem: "long-item"
            case .reservedItem: "reserved-item"
            case .endWithoutCollection: "end-without-collection"
            case .collectionNotClosed: "collection-not-closed"
            case .tooDeep: "too-deep"
            case .tooManyCollections: "too-many-collections"
            case .popWithoutPush: "pop-without-push"
            case .pushTooDeep: "push-too-deep"
            case .badReportID: "bad-report-id"
            case .mixedReportIDs: "mixed-report-ids"
            case .absurdSize: "absurd-size"
            case .badUsage: "bad-usage"
            case .badDelimiter: "bad-delimiter"
            case .reservedCollectionType: "reserved-collection-type"
            case .tooManyItems: "too-many-items"
            }
        }
    }

    // Bounds. Real descriptors are a few hundred bytes; the largest known ones are a few kilobytes.
    public static let maxLength = 16_384
    public static let maxDepth = 32
    public static let maxCollections = 1_024
    public static let maxPushDepth = 8
    /// Usages and ranges kept in one local state (a keyboard names its keys with one range).
    public static let maxLocalUsages = 1_024
    /// Bits of one field (HID 1.11 does not bound it; Linux refuses more than 256).
    public static let maxReportSize = 256
    /// Fields of one main item (Linux: HID_MAX_USAGES, 12,288).
    public static let maxReportCount = 12_288
    /// Bytes of one report.
    public static let maxReportBytes = 16_384

    public var collections: [Collection]
    /// In the order they first appear.
    public var reports: [Report]
    /// Every usage the descriptor names, in collections and in fields, each reading (see `Collection.usages`).
    public var usages: [UsageRange]
    /// The usage page in force at each main item (collections and fields), once each: a field on a page needs no usage
    /// item to be on it.
    public var pages: [Int] = []
    /// The fields of the input reports, in order.
    public var fields: [Field] = []

    public func report(_ kind: ReportKind, id: Int) -> Report? { reports.first { $0.kind == kind && $0.id == id } }

    /// Reads the whole descriptor, or throws at the first thing it cannot read.
    public static func parse(_ bytes: [UInt8]) throws -> HIDDescriptor {
        guard !bytes.isEmpty else { throw ParseError.empty }
        guard bytes.count <= maxLength else { throw ParseError.tooLong(bytes.count) }

        struct Globals { var usagePage = 0, reportSize = 0, reportCount = 0, reportID = 0, minimum = 0, maximum = 0, maximumSize = 0 }
        struct LocalUsage { var range: UsageRange; var extended: Bool }
        var globals = Globals()
        var stack: [Globals] = []
        var locals: [LocalUsage] = []
        // The ends of a usage range, each resolved on the page in force at its own item.
        var pendingMinimum: (page: Int, id: Int, extended: Bool)?, pendingMaximum: (page: Int, id: Int, extended: Bool)?
        var delimiterOpen = false
        var collections: [Collection] = []
        var open: [Int] = []
        var reports: [Report] = []
        var usages: [UsageRange] = []
        var sawID = false, sawNoID = false
        var pages: [Int] = []
        var fields: [Field] = []

        /// A little-endian value of `size` bytes as a signed number.
        func signed(_ value: Int, _ size: Int) -> Int { size > 0 && value >> (8 * size - 1) & 1 == 1 ? value - 1 << (8 * size) : value }
        func clearLocals() { locals.removeAll(keepingCapacity: true); pendingMinimum = nil; pendingMaximum = nil }
        /// The local usages, each reading: as written, and (for a short one) on the page in force now.
        func readings(at offset: Int) throws -> [UsageRange] {
            guard pendingMinimum == nil, pendingMaximum == nil else { throw ParseError.badUsage(at: offset) }
            var out: [UsageRange] = []
            for local in locals {
                out.append(local.range)
                if !local.extended, local.range.page != globals.usagePage {
                    out.append(UsageRange(page: globals.usagePage, min: local.range.min, max: local.range.max))
                }
            }
            return out
        }
        func addLocal(_ range: UsageRange, extended: Bool, at offset: Int) throws {
            guard locals.count < maxLocalUsages else { throw ParseError.tooManyItems(at: offset) }
            locals.append(LocalUsage(range: range, extended: extended))
        }
        /// A usage item's value: 4 data bytes hold page and id; fewer hold the id on the current page. A 4-byte value whose
        /// page part is 0 is read as a short one (page 0 holds nothing; some parsers use the current page for it).
        func usage(_ value: Int, size: Int) -> (page: Int, id: Int, extended: Bool) {
            size == 4 && value >> 16 != 0 ? (value >> 16, value & 0xFFFF, true) : (globals.usagePage, value & 0xFFFF, false)
        }
        func notePage() { if !pages.contains(globals.usagePage) { pages.append(globals.usagePage) } }
        func closeRange(at offset: Int) throws {
            guard let lo = pendingMinimum, let hi = pendingMaximum else { return }
            // Both ends on one page (a page change between them, or ends of different sizes on different pages, is an
            // error), and in order.
            guard lo.page == hi.page, lo.id <= hi.id else { throw ParseError.badUsage(at: offset) }
            pendingMinimum = nil; pendingMaximum = nil
            // Only a range whose two ends both name their page is read on that page alone.
            try addLocal(UsageRange(page: lo.page, min: lo.id, max: hi.id), extended: lo.extended && hi.extended, at: offset)
        }

        var i = 0
        while i < bytes.count {   // every item moves i on by at least one byte: no loop can run forever
            let offset = i
            let prefix = bytes[i]
            // Zero bytes after a complete descriptor are padding (Linux accepts them too): nothing but zeros may follow.
            if prefix == 0, !collections.isEmpty, open.isEmpty, bytes[i...].allSatisfy({ $0 == 0 }) { break }
            if prefix == 0xFE {
                // Long item: bDataSize, bLongItemTag, then the data.
                guard i + 2 < bytes.count else { throw ParseError.truncated(at: offset) }
                let size = Int(bytes[i + 1])
                guard i + 3 + size <= bytes.count else { throw ParseError.truncated(at: offset) }
                throw ParseError.longItem(at: offset)
            }
            let size = [0, 1, 2, 4][Int(prefix & 0x03)]
            let type = Int(prefix >> 2) & 0x03
            let tag = Int(prefix >> 4)
            guard i + 1 + size <= bytes.count else { throw ParseError.truncated(at: offset) }
            var value = 0
            for n in 0..<size { value |= Int(bytes[i + 1 + n]) << (8 * n) }
            i += 1 + size

            switch type {
            case 0:   // main
                switch tag {
                case 0x8, 0x9, 0xB:   // Input, Output, Feature
                    let kind: ReportKind = tag == 0x8 ? .input : tag == 0x9 ? .output : .feature
                    try closeRange(at: offset)
                    usages += try readings(at: offset)
                    notePage()
                    if globals.reportID == 0 { sawNoID = true } else { sawID = true }
                    guard !(sawID && sawNoID) else { throw ParseError.mixedReportIDs(at: offset) }
                    let bits = globals.reportSize * globals.reportCount   // both bounded: no overflow
                    if kind == .input, bits > 0 {
                        fields.append(Field(reportID: globals.reportID, firstBit: reports.first { $0.kind == .input && $0.id == globals.reportID }?.bits ?? 0,
                                            size: globals.reportSize, count: globals.reportCount, isConstant: value & 1 == 1, isVariable: value & 2 == 2,
                                            page: globals.usagePage, logicalMinimum: globals.minimum,
                                            // The same bytes are a signed number only beside a negative minimum.
                                            logicalMaximum: globals.minimum < 0 ? signed(globals.maximum, globals.maximumSize) : globals.maximum,
                                            usages: locals.map(\.range)))
                    }
                    if let n = reports.firstIndex(where: { $0.kind == kind && $0.id == globals.reportID }) {
                        reports[n].bits += bits
                        guard reports[n].bits <= maxReportBytes * 8 else { throw ParseError.absurdSize(at: offset) }
                    } else {
                        guard bits <= maxReportBytes * 8, reports.count < 3 * 256 else { throw ParseError.absurdSize(at: offset) }
                        reports.append(Report(kind: kind, id: globals.reportID, bits: bits))
                    }
                    clearLocals()
                case 0xA:   // Collection
                    guard value <= 0x06 || (0x80...0xFF).contains(value) else { throw ParseError.reservedCollectionType(at: offset) }
                    guard open.count < maxDepth else { throw ParseError.tooDeep(at: offset) }
                    guard collections.count < maxCollections else { throw ParseError.tooManyCollections(at: offset) }
                    try closeRange(at: offset)
                    let all = try readings(at: offset)
                    usages += all
                    notePage()
                    let first = locals.first.map { Usage(page: $0.range.page, id: $0.range.min) }
                    collections.append(Collection(type: value, usage: first, usages: all, depth: open.count, parent: open.last))
                    open.append(collections.count - 1)
                    clearLocals()
                case 0xC:   // End Collection
                    guard open.popLast() != nil else { throw ParseError.endWithoutCollection(at: offset) }
                    // Usages left over before it belong to nothing, but they are still checked.
                    try closeRange(at: offset)
                    usages += try readings(at: offset)
                    clearLocals()
                default:
                    throw ParseError.reservedItem(at: offset)
                }
            case 1:   // global
                switch tag {
                case 0x0:   // Usage Page
                    guard value <= 0xFFFF else { throw ParseError.badUsage(at: offset) }
                    globals.usagePage = value
                case 0x1: globals.minimum = signed(value, size)   // Logical Minimum
                case 0x2: globals.maximum = value; globals.maximumSize = size   // Logical Maximum
                case 0x3, 0x4, 0x5, 0x6:   // Physical Min/Max, Unit Exponent, Unit: not needed
                    break
                case 0x7:   // Report Size
                    guard value <= maxReportSize else { throw ParseError.absurdSize(at: offset) }
                    globals.reportSize = value
                case 0x8:   // Report ID
                    guard (1...255).contains(value) else { throw ParseError.badReportID(at: offset) }
                    globals.reportID = value
                case 0x9:   // Report Count
                    guard value <= maxReportCount else { throw ParseError.absurdSize(at: offset) }
                    globals.reportCount = value
                case 0xA:   // Push
                    guard stack.count < maxPushDepth else { throw ParseError.pushTooDeep(at: offset) }
                    stack.append(globals)
                case 0xB:   // Pop
                    guard let top = stack.popLast() else { throw ParseError.popWithoutPush(at: offset) }
                    globals = top
                default:
                    throw ParseError.reservedItem(at: offset)
                }
            case 2:   // local
                switch tag {
                case 0x0:   // Usage
                    let u = usage(value, size: size)
                    try addLocal(UsageRange(page: u.page, min: u.id, max: u.id), extended: u.extended, at: offset)
                case 0x1:   // Usage Minimum
                    guard pendingMinimum == nil else { throw ParseError.badUsage(at: offset) }
                    pendingMinimum = usage(value, size: size)
                    try closeRange(at: offset)
                case 0x2:   // Usage Maximum
                    guard pendingMaximum == nil else { throw ParseError.badUsage(at: offset) }
                    pendingMaximum = usage(value, size: size)
                    try closeRange(at: offset)
                case 0x3, 0x4, 0x5, 0x7, 0x8, 0x9:   // Designator and String Index/Minimum/Maximum: not needed
                    break
                case 0xA:   // Delimiter: 1 opens a set of alternative usages, 0 closes it. All alternatives are kept.
                    guard value == (delimiterOpen ? 0 : 1) else { throw ParseError.badDelimiter(at: offset) }
                    delimiterOpen.toggle()
                default:
                    throw ParseError.reservedItem(at: offset)
                }
            default:   // bType 3 is reserved (0xFE, the long item, is handled above)
                throw ParseError.reservedItem(at: offset)
            }
        }
        guard open.isEmpty else { throw ParseError.collectionNotClosed }
        guard !delimiterOpen else { throw ParseError.badDelimiter(at: bytes.count) }
        // Usages after the last main item belong to nothing, but they are still checked.
        try closeRange(at: bytes.count)
        usages += try readings(at: bytes.count)
        return HIDDescriptor(collections: collections, reports: reports, usages: usages, pages: pages, fields: fields)
    }
}
