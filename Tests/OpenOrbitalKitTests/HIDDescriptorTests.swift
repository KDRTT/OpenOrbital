import Testing
import Foundation
@testable import OpenOrbitalCore

/// Hand-written report descriptors, in HID 1.11 short items, for `HIDDescriptor` and `DeviceInterfaceCheck`.
enum Descriptors {
    static func hex(_ text: String) -> [UInt8] { text.split(separator: " ").map { UInt8($0, radix: 16)! } }

    /// A boot keyboard: modifiers, a reserved byte, six key codes; the LEDs as an output report.
    static let bootKeyboard = hex("""
        05 01 09 06 A1 01 05 07 19 E0 29 E7 15 00 25 01 75 01 95 08 81 02 95 01 75 08 81 01 \
        95 05 75 01 05 08 19 01 29 05 91 02 95 01 75 03 91 01 \
        95 06 75 08 15 00 25 65 05 07 19 00 29 65 81 00 C0
        """)
    /// A boot mouse: three buttons, x, y and a wheel, in a pointer collection inside a mouse collection.
    static let mouse = hex("""
        05 01 09 02 A1 01 09 01 A1 00 05 09 19 01 29 03 15 00 25 01 95 03 75 01 81 02 95 01 75 05 81 01 \
        05 01 09 30 09 31 09 38 15 81 25 7F 75 08 95 03 81 06 C0 C0
        """)
    /// A keyboard and its media keys in one interface (report 1 the keys, report 2 the consumer controls).
    static let keyboardWithConsumer = hex("""
        05 01 09 06 A1 01 85 01 05 07 19 E0 29 E7 15 00 25 01 75 01 95 08 81 02 95 06 75 08 26 FF 00 19 00 2A FF 00 81 00 C0 \
        05 0C 09 01 A1 01 85 02 15 00 25 01 75 01 95 03 09 E9 09 EA 09 E2 81 02 95 05 81 01 C0
        """)
    /// Media keys only: volume up, volume down, mute (no report ids).
    static let consumerOnly = hex("05 0C 09 01 A1 01 15 00 25 01 75 01 95 03 09 E9 09 EA 09 E2 81 02 95 05 81 01 C0")
    /// A vendor-defined interface (page 0xFF00): input report 1 of 7 bytes, output report 2 of 63.
    static let vendor = hex("06 00 FF 09 01 A1 01 85 01 15 00 26 FF 00 75 08 95 07 09 01 81 02 85 02 95 3F 09 02 91 02 C0")
    /// A six-axis controller (generic desktop, multi-axis controller): report 1 six 16-bit axes, report 3 32 buttons,
    /// report 23 a vendor battery byte.
    static let multiAxis = hex("""
        05 01 09 08 A1 01 \
        A1 00 85 01 16 A2 FE 26 5E 01 75 10 95 06 09 30 09 31 09 32 09 33 09 34 09 35 81 02 C0 \
        A1 00 85 03 05 09 19 01 29 20 15 00 25 01 75 01 95 20 81 02 C0 \
        A1 02 85 17 06 00 FF 09 23 15 00 25 64 75 08 95 01 81 02 C0 \
        C0
        """)
    /// A pen: tip switch and x, y.
    static let digitizer = hex("""
        05 0D 09 02 A1 01 09 20 A1 00 09 42 15 00 25 01 75 01 95 01 81 02 95 07 81 01 \
        05 01 09 30 09 31 26 FF 7F 75 10 95 02 81 02 C0 C0
        """)
    /// A FIDO security key: 64-byte input and output reports.
    static let fido = hex("06 D0 F1 09 01 A1 01 09 20 15 00 26 FF 00 75 08 95 40 81 02 09 21 95 40 91 02 C0")
    /// Nested collections with push and pop: report 5 is 16 + 16 + 16 bits.
    static let nested = hex("""
        06 00 FF 09 01 A1 01 85 05 75 08 95 02 A4 75 10 95 01 09 10 81 02 B4 09 11 81 02 \
        09 12 A1 02 09 13 A1 02 09 14 81 02 C0 C0 C0
        """)
}

struct HIDDescriptorTests {
    typealias D = Descriptors
    typealias U = HIDDescriptor.Usage

    @Test func aBootKeyboardIsReadAndRefused() throws {
        let descriptor = try HIDDescriptor.parse(D.bootKeyboard)
        #expect(descriptor.collections.map(\.usage) == [U(page: 1, id: 6)] && descriptor.collections[0].type == 1)
        #expect(descriptor.report(.input, id: 0)?.length == 9 && descriptor.report(.output, id: 0)?.length == 2)
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == .keyboard)
    }

    @Test func aMouseIsRefused() throws {
        let descriptor = try HIDDescriptor.parse(D.mouse)
        #expect(descriptor.collections.map(\.usage) == [U(page: 1, id: 2), U(page: 1, id: 1)])
        #expect(descriptor.collections.map(\.depth) == [0, 1] && descriptor.collections[1].parent == 0)
        #expect(descriptor.report(.input, id: 0)?.length == 5)
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == .mouse)
    }

    @Test func aKeyboardsMediaKeysInTheSameInterfaceDoNotHideTheKeyboard() throws {
        let descriptor = try HIDDescriptor.parse(D.keyboardWithConsumer)
        #expect(descriptor.collections.map(\.usage) == [U(page: 1, id: 6), U(page: 0x0C, id: 1)])
        #expect(descriptor.report(.input, id: 1)?.length == 8 && descriptor.report(.input, id: 2)?.length == 2)
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == .keyboard)
        // Even when macOS names the consumer collection as the interface's primary usage.
        let recipe = try Interfaces.recipe(page: "0x000C", usage: "0x0001", reports: [["id": 2, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        #expect(Interfaces.check(D.keyboardWithConsumer, page: 0x0C, usage: 1, recipe: recipe) == .refused(.keyboard))
    }

    @Test func mediaKeysAloneAreAllowed() throws {
        let descriptor = try HIDDescriptor.parse(D.consumerOnly)
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == nil && descriptor.report(.input, id: 0)?.length == 2)
        let recipe = try Interfaces.recipe(page: "0x000C", usage: "0x0001", reports: [["id": 0, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        #expect(Interfaces.check(D.consumerOnly, page: 0x0C, usage: 1, recipe: recipe) == .allowed(warnings: []))
    }

    @Test func aVendorInterfaceIsAllowedAndItsReportsAreCompared() throws {
        let descriptor = try HIDDescriptor.parse(D.vendor)
        #expect(descriptor.collections.map(\.usage) == [U(page: 0xFF00, id: 1)])
        #expect(descriptor.report(.input, id: 1)?.length == 8 && descriptor.report(.output, id: 2)?.length == 64)
        let recipe = try Interfaces.recipe(reports: [
            ["id": 1, "minLength": 8, "bits": [["key": "a", "byte": 1, "bit": 0]]],
            ["id": 2, "bits": [["key": "b", "byte": 1, "bit": 0]]],                     // an output report, not an input one
            ["id": 3, "minLength": 4, "code": ["byte": 2, "codes": [["key": "c", "code": 1]]]],
            ["id": 4, "bits": [["key": "a", "byte": 9, "bit": 0]]],
        ])
        #expect(Interfaces.check(D.vendor, page: 0xFF00, usage: 1, recipe: recipe)
                == .allowed(warnings: [.reportNotDeclared(id: 2), .reportNotDeclared(id: 3), .reportNotDeclared(id: 4)]))
        let longer = try Interfaces.recipe(reports: [["id": 1, "bits": [["key": "a", "byte": 9, "bit": 0]]]])
        #expect(Interfaces.check(D.vendor, page: 0xFF00, usage: 1, recipe: longer) == .allowed(warnings: [.lengthDiffers(id: 1, recipe: 10, descriptor: 8)]))
    }

    @Test func aSixAxisControllerIsAllowed() throws {
        let descriptor = try HIDDescriptor.parse(D.multiAxis)
        #expect(descriptor.collections.map(\.type) == [1, 0, 0, 2] && descriptor.collections.map(\.depth) == [0, 1, 1, 1])
        #expect(descriptor.collections[0].usage == U(page: 1, id: 8) && descriptor.collections[1].usage == nil)
        #expect(descriptor.reports.map(\.id) == [1, 3, 23] && descriptor.reports.map(\.length) == [13, 5, 2])
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == nil)
        // The built-in Wireless recipe's reports, on a device whose primary page is generic desktop: the page differs.
        #expect(Interfaces.check(D.multiAxis, page: 1, usage: 8, vendor: 0x256F, recipe: BuiltInDevices.wireless) == .refused(.usagePageDiffers))
        let recipe = try Interfaces.recipe(page: "0x0001", usage: "0x0008", cap: true, reports: [
            ["id": 1, "minLength": 13, "axes": CapAxis.allCases.enumerated().map { n, axis in
                ["axis": axis.rawValue, "byte": 1 + 2 * n, "size": 2, "signed": true, "full": 350] }],
            ["id": 3, "minLength": 2, "bits": [["key": "a", "byte": 1, "bit": 0], ["key": "b", "byte": 1, "bit": 1]]],
        ])
        #expect(Interfaces.check(D.multiAxis, page: 1, usage: 8, recipe: recipe) == .allowed(warnings: []))   // report 3 is longer than the recipe needs
        #expect(Interfaces.check(D.multiAxis, page: 1, usage: 8, vendor: 0x05AC, recipe: recipe) == .refused(.appleDevice))
        #expect(Interfaces.check(D.multiAxis, page: 1, usage: 8, vendor: 0x046D, recipe: recipe) == .refused(.vendorDiffers))
        #expect(Interfaces.check(D.multiAxis, page: 1, usage: 4, recipe: recipe) == .refused(.primaryUsageNotDeclared))
        let other = try Interfaces.recipe(page: "0x0001", usage: "0x0004", reports: [["id": 3, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        #expect(Interfaces.check(D.multiAxis, page: 1, usage: 8, recipe: other) == .refused(.usageDiffers))
    }

    @Test func aPenATouchSurfaceAndASecurityKeyAreRefused() throws {
        #expect(DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(D.digitizer)) == .digitizer)
        #expect(DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(D.fido)) == .securityKey)
        #expect(try HIDDescriptor.parse(D.fido).report(.input, id: 0)?.length == 65)
        // A touch pad's usage on a vendor page's collection: the digitizer page anywhere refuses it.
        let touch = D.hex("06 00 FF 09 01 A1 01 05 0D 09 05 15 00 25 01 75 08 95 01 81 02 C0")
        #expect(DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(touch)) == .digitizer)
    }

    @Test func nestedCollectionsWithPushAndPop() throws {
        let descriptor = try HIDDescriptor.parse(D.nested)
        #expect(descriptor.collections.map(\.depth) == [0, 1, 2] && descriptor.collections.map(\.parent) == [nil, 0, 1])
        #expect(descriptor.collections.map(\.usage) == [U(page: 0xFF00, id: 1), U(page: 0xFF00, id: 0x12), U(page: 0xFF00, id: 0x13)])
        #expect(descriptor.report(.input, id: 5)?.bits == 48 && descriptor.report(.input, id: 5)?.length == 7)
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == nil)
    }

    /// Keyboard, wheel and pointer parts hidden in a vendor collection, by an extended usage or by a page change.
    @Test func forbiddenPartsAreFoundWhereverTheyAre() throws {
        func part(_ text: String) throws -> DeviceInterfaceCheck.Refusal? { DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(D.hex(text))) }
        // A key of the keyboard page as an extended usage (0x0007_0004, "a") in a vendor collection.
        #expect(try part("06 00 FF 09 01 A1 01 0B 04 00 07 00 75 08 95 01 81 02 C0") == .keyboardPage)
        // The page changes between the usage and the collection: read both ways, 0x0C:0x06 is also 0x01:0x06, a keyboard.
        #expect(try part("05 0C 09 06 05 01 A1 01 C0") == .keyboard)
        #expect(try part("06 00 FF 09 01 A1 01 05 01 09 38 15 81 25 7F 75 08 95 01 81 06 C0") == .wheel)
        #expect(try part("06 00 FF 09 01 A1 01 05 0C 0A 38 02 75 08 95 01 81 06 C0") == .wheel)                  // AC Pan
        #expect(try part("06 00 FF 09 01 A1 01 05 01 09 07 A1 00 C0 C0") == .keypad)
        #expect(try part("06 00 FF 09 01 A1 01 05 01 09 01 A1 00 C0 C0") == .pointer)
        // A usage range is checked without being spelled out: page 1, usages 0…0xFFFF holds the keyboard.
        #expect(try part("06 00 FF 09 01 A1 01 1B 00 00 01 00 2B FF FF 01 00 75 01 95 08 81 02 C0") == .keyboard)
        // Usages after the last main item are still checked.
        #expect(try part("06 00 FF 09 01 A1 01 C0 05 07 09 04") == .keyboardPage)
        // A delimiter's alternatives are all checked.
        #expect(try part("06 00 FF A9 01 09 01 05 01 09 02 A9 00 A1 01 C0") == .mouse)
    }

    /// The reviewer's first attacks (design, "Stage D foundation"): a page change between a usage and its main item,
    /// delimiters, extended usages, range ends of different sizes, and a keyboard after the primary collection.
    @Test func hiddenForbiddenPartsAreFound() throws {
        func part(_ text: String) throws -> DeviceInterfaceCheck.Refusal? { DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(D.hex(text))) }
        // A page change between a field's usage and its Input item: 0x0C:0x06 written, 0x01:0x06 in force at the item.
        #expect(try part("06 00 FF 09 01 A1 01 05 0C 09 06 05 01 75 08 95 01 81 02 C0") == .keyboard)
        #expect(try part("06 00 FF 09 01 A1 01 05 0C 09 02 05 01 75 08 95 01 81 02 C0") == .mouse)
        // The same with the pages the other way round (written on the generic desktop page, Input on the consumer page).
        #expect(try part("06 00 FF 09 01 A1 01 05 01 09 38 05 0C 75 08 95 01 81 02 C0") == .wheel)
        // An extended usage names its page: a later page change adds no second reading.
        #expect(try part("06 00 FF 09 01 A1 01 0B 01 00 00 FF 05 01 75 08 95 01 81 02 C0") == nil)
        // Extended usages for the collection itself, on any page in force.
        #expect(try part("0B 06 00 01 00 A1 01 C0") == .keyboard)
        #expect(try part("06 00 FF 0B 02 00 0D 00 A1 01 C0") == .digitizer)
        #expect(try part("05 0C 0B 01 00 D0 F1 A1 01 C0") == .securityKey)
        // Delimiters: a keyboard as the second alternative of a field's usage, and as the first.
        #expect(try part("06 00 FF 09 01 A1 01 A9 01 09 01 0B 04 00 07 00 A9 00 75 08 95 01 81 02 C0") == .keyboardPage)
        #expect(try part("06 00 FF 09 01 A1 01 A9 01 0B 06 00 01 00 09 05 A9 00 75 08 95 01 81 02 C0") == .keyboard)
        // Range ends of different sizes: a short minimum and an extended maximum on one page form one range.
        #expect(try part("06 00 FF 09 01 A1 01 05 01 19 00 2B 10 00 01 00 75 01 95 08 81 02 C0") == .keyboard)
        #expect(try part("06 00 FF 09 01 A1 01 05 01 1B 30 00 01 00 29 35 75 01 95 08 81 02 C0") == nil)
        // A short end read on the page in force later is also checked.
        #expect(try part("06 00 FF 09 01 A1 01 05 0C 19 00 2B 10 00 0C 00 05 07 75 01 95 08 81 02 C0") == .keyboardPage)
        // Ends on different pages, by sizes or by a page change between them: unreadable, so refused.
        #expect(throws: HIDDescriptor.ParseError.badUsage(at: 11)) { try HIDDescriptor.parse(D.hex("06 00 FF 09 01 A1 01 05 0C 19 00 2B 10 00 01 00 81 02 C0")) }
        #expect(throws: HIDDescriptor.ParseError.badUsage(at: 11)) { try HIDDescriptor.parse(D.hex("06 00 FF 09 01 A1 01 19 00 05 01 29 10 81 02 C0")) }
    }

    /// A keyboard in a later top-level collection than the one macOS names as the primary usage still refuses the interface.
    @Test func aKeyboardAfterThePrimaryCollectionRefusesTheInterface() throws {
        let descriptor = D.vendor + D.hex("05 01 09 06 A1 01 85 09 05 07 19 E0 29 E7 75 01 95 08 81 02 C0")
        #expect(try HIDDescriptor.parse(descriptor).collections.map(\.depth) == [0, 0])
        let recipe = try Interfaces.recipe(reports: [["id": 1, "minLength": 8, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        #expect(Interfaces.check(D.vendor, page: 0xFF00, usage: 1, recipe: recipe) == .allowed(warnings: []))
        #expect(Interfaces.check(descriptor, page: 0xFF00, usage: 1, recipe: recipe) == .refused(.keyboard))
        // Also nested deep inside a vendor collection.
        let nested = D.hex("06 00 FF 09 01 A1 01 A1 02 A1 02 05 01 09 06 A1 02 C0 C0 C0 C0")
        #expect(Interfaces.check(nested, page: 0xFF00, usage: 1, recipe: recipe) == .refused(.keyboard))
    }

    @Test func malformedDescriptorsAreErrors() {
        func error(_ bytes: [UInt8]) -> HIDDescriptor.ParseError? {
            do { _ = try HIDDescriptor.parse(bytes); return nil } catch { return error as? HIDDescriptor.ParseError }
        }
        let h = D.hex
        // Truncated in each item kind.
        #expect(error(h("05 01 09 08 A1")) == .truncated(at: 4))                    // main
        #expect(error(h("05")) == .truncated(at: 0))                                // global
        #expect(error(h("06 00")) == .truncated(at: 0))
        #expect(error(h("05 01 09")) == .truncated(at: 2))                          // local
        #expect(error(h("05 01 0B 01 02 03")) == .truncated(at: 2))
        #expect(error(h("FE 05 00 01")) == .truncated(at: 0))                       // long
        #expect(error(h("FE")) == .truncated(at: 0))
        #expect(error(h("05 01 09 08 A1 01")) == .collectionNotClosed)
        #expect(error(h("C0")) == .endWithoutCollection(at: 0))
        #expect(error(h("06 00 FF 09 01 A1 01 C0 C0")) == .endWithoutCollection(at: 8))
        #expect(error(h("FE 00 10")) == .longItem(at: 0))
        #expect(error([UInt8](repeating: 0, count: 65_536)) == .tooLong(65_536))
        #expect(error([UInt8](repeating: 0, count: 4_096)) == .reservedItem(at: 0))
        #expect(error([]) == .empty)
        #expect(error(h("0C")) == .reservedItem(at: 0) && error(h("F4")) == .reservedItem(at: 0) && error(h("68 01")) == .reservedItem(at: 0))
        // A usage range of 2^32 (across every page), backwards, or with one end missing.
        #expect(error(h("1B 00 00 00 00 2B FF FF FF FF A1 01 C0")) == .badUsage(at: 5))
        #expect(error(h("05 01 19 09 29 01 A1 01 C0")) == .badUsage(at: 4))
        #expect(error(h("05 01 19 01 A1 01 C0")) == .badUsage(at: 4))
        #expect(error(h("07 00 00 01 00")) == .badUsage(at: 0))                       // usage page above 0xFFFF
        // Absurd sizes and counts.
        #expect(error(h("97 FF FF FF FF")) == .absurdSize(at: 0))
        #expect(error(h("77 00 00 00 01")) == .absurdSize(at: 0))
        #expect(error(h("75 FF 95 FF")) == nil)                                      // 255 bits is allowed, 255 fields too
        #expect(error(h("06 00 FF 09 01 A1 01 76 00 01 96 00 30 81 02 C0")) == .absurdSize(at: 13))   // 256 × 12,288 bits
        // Report ids, push and pop, delimiters, collection types.
        #expect(error(h("85 00")) == .badReportID(at: 0))
        #expect(error(h("86 00 01")) == .badReportID(at: 0))
        #expect(error(h("06 00 FF 09 01 A1 01 75 08 95 01 81 02 85 01 81 02 C0")) == .mixedReportIDs(at: 15))
        #expect(error(h("B4")) == .popWithoutPush(at: 0))
        #expect(error([UInt8](repeating: 0xA4, count: 9)) == .pushTooDeep(at: 8))
        #expect(error(h("A9 00")) == .badDelimiter(at: 0) && error(h("A9 01 A9 01")) == .badDelimiter(at: 2) && error(h("A9 01")) == .badDelimiter(at: 2))
        #expect(error(h("A1 07 C0")) == .reservedCollectionType(at: 0))
        #expect(error([UInt8](repeating: 0x08, count: 1_025) + [0xA1, 0x01, 0xC0]) == .tooManyItems(at: 1_024))
        #expect(error([UInt8](repeating: 0xA1, count: 66).enumerated().map { $0.offset % 2 == 0 ? 0xA1 : 0x01 }) == .tooDeep(at: 64))
    }

    @Test func anUnreadableDescriptorRefusesTheInterface() throws {
        let recipe = try Interfaces.recipe(reports: [["id": 1, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        #expect(Interfaces.check(Array(D.vendor.dropLast()), page: 0xFF00, usage: 1, recipe: recipe) == .refused(.descriptorUnreadable(.collectionNotClosed)))
        #expect(Interfaces.check([], page: 0xFF00, usage: 1, recipe: recipe)?.refusal?.code == "descriptor-unreadable")
        // Every reason has its own stable code.
        let all: [DeviceInterfaceCheck.Refusal] = [.appleDevice, .vendorDiffers, .descriptorUnreadable(.empty), .keyboard, .keypad, .keyboardPage, .mouse,
                                                   .pointer, .wheel, .digitizer, .securityKey, .usagePageDiffers, .usageDiffers, .primaryUsageNotDeclared]
        #expect(all.map(\.code) == ["apple-device", "vendor-differs", "descriptor-unreadable", "keyboard", "keypad", "keyboard-page", "mouse", "pointer",
                                    "wheel", "digitizer", "security-key", "usage-page-differs", "usage-differs", "primary-usage-not-declared"])
    }

    /// Random bytes and mutated real descriptors: never a crash, a bounded time, and anything that cannot be read to the
    /// end refuses the interface.
    @Test func fuzzedDescriptorsAreReadOrRefusedInBoundedTime() throws {
        var random = SeededRandom(seed: 0x05AC_256F)
        let recipe = try Interfaces.recipe(reports: [["id": 1, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        let valid = [D.bootKeyboard, D.mouse, D.keyboardWithConsumer, D.consumerOnly, D.vendor, D.multiAxis, D.digitizer, D.fido, D.nested]
        let clock = ContinuousClock()
        var parsed = 0, slowest = Duration.zero
        let started = clock.now
        for n in 0..<6_000 {
            var bytes: [UInt8]
            if n % 3 == 0 {
                bytes = random.bytes(Int(random.next() % (n % 100 == 0 ? 20_000 : 300)))
            } else {
                bytes = valid[Int(random.next() % UInt64(valid.count))]
                for _ in 0..<(1 + Int(random.next() % 4)) {
                    let at = bytes.isEmpty ? 0 : Int(random.next() % UInt64(bytes.count))
                    switch random.next() % 4 {
                    case 0 where !bytes.isEmpty: bytes[at] = random.byte()
                    case 1: bytes.insert(random.byte(), at: at)
                    case 2 where !bytes.isEmpty: bytes.remove(at: at)
                    default: bytes = Array(bytes.prefix(at))
                    }
                }
            }
            let start = clock.now
            let result = Result { try HIDDescriptor.parse(bytes) }
            let verdict = DeviceInterfaceCheck.check(descriptor: bytes, primaryUsagePage: 0xFF00, primaryUsage: 1, vendorID: 0x1209, recipe: recipe)
            slowest = max(slowest, clock.now - start)
            switch result {
            case .failure(let error):
                #expect(verdict == .refused(.descriptorUnreadable(error as! HIDDescriptor.ParseError)), "\(bytes)")
            case .success(let descriptor):
                parsed += 1
                if let part = DeviceInterfaceCheck.forbiddenPart(of: descriptor) { #expect(verdict == .refused(part)) }
                #expect(descriptor.collections.count <= HIDDescriptor.maxCollections && descriptor.reports.allSatisfy { $0.length <= 1 + HIDDescriptor.maxReportBytes })
            }
        }
        #expect(parsed > 0)
        #expect(slowest < .milliseconds(250) && clock.now - started < .seconds(30))
    }
}

enum Interfaces {
    /// A valid recipe for vendor 0x1209 (page 0xFF00 unless given) that reads these reports.
    static func recipe(page: String = "0xFF00", usage: String? = nil, cap: Bool = false, reports: [[String: Any]]) throws -> DeviceRecipe {
        var match: [String: Any] = ["vendorId": "0x1209", "productId": "0x0001", "usagePage": page]
        if let usage { match["usage"] = usage }
        var has: [String: Any] = [:]
        if cap { has["cap"] = ["axes": CapAxis.allCases.map(\.rawValue)] }
        let object: [String: Any] = [
            "format": "openorbital.recipe", "kind": "device", "formatVersion": 1, "id": "com.example.interface", "name": "Interface test",
            "brand": "Example", "settingsKey": "exampleInterface", "match": match, "has": has,
            "keys": ["a", "b", "c"].map { ["id": $0, "label": $0.uppercased()] }, "input": ["reports": reports],
        ]
        return try #require(try DeviceFixture.read(object).device)
    }

    static func check(_ descriptor: [UInt8], page: Int, usage: Int, vendor: Int = 0x1209, recipe: DeviceRecipe) -> DeviceInterfaceCheck.Verdict? {
        DeviceInterfaceCheck.check(descriptor: descriptor, primaryUsagePage: page, primaryUsage: usage, vendorID: vendor, recipe: recipe)
    }
}
