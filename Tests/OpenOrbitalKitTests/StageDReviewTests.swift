import Testing
import Foundation
@testable import OpenOrbitalCore

/// Stage D review fixes (2026-12-13): each finding of the independent review, from the bytes it gave. P is a complete,
/// allowed six-axis descriptor the attacks are added to.
struct StageDReviewTests {
    static let p = "05 01 09 08 A1 01 85 01 06 00 FF 09 01 75 08 95 0C 81 02 C0"
    static func part(_ text: String) throws -> DeviceInterfaceCheck.Refusal? {
        DeviceInterfaceCheck.forbiddenPart(of: try HIDDescriptor.parse(Descriptors.hex(text)))
    }
    static func withP(_ text: String) throws -> DeviceInterfaceCheck.Refusal? { try part(p + " " + text) }

    @Test func pAloneIsAllowed() throws {
        #expect(try Self.part(Self.p) == nil)
    }

    /// 1. Apple's Bluetooth devices report the Bluetooth company id 0x004C.
    @Test func appleIsRefusedByItsUSBAndItsBluetoothVendorID() throws {
        let recipe = try Interfaces.recipe(reports: [["id": 1, "minLength": 8, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        // A trackpad-like vendor-page interface: allowed for another vendor, refused for Apple's two ids.
        #expect(Interfaces.check(Descriptors.vendor, page: 0xFF00, usage: 1, recipe: recipe) == .allowed(warnings: []))
        for vendor in [0x05AC, 0x004C] {
            #expect(Interfaces.check(Descriptors.vendor, page: 0xFF00, usage: 1, vendor: vendor, recipe: recipe) == .refused(.appleDevice))
        }
        // The validator refuses a recipe that names either id.
        for vendor in ["0x05AC", "0x004C"] {
            #expect(DeviceFixture.error { $0["match"] = ["vendorId": vendor, "productId": "0x0265", "usagePage": "0xFF00"] } == .appleDevice(vendor))
        }
        #expect(RecipeError.appleDevice("0x004C").code == "apple-device" && RecipeError.appleDevice("0x004C").path == "match.vendorId")
        #expect(RecipeError.appleDevice("0x004C").description.hasSuffix("."))
    }

    /// 2. A field on a forbidden page with no usage item.
    @Test func aFieldOnAForbiddenPageNeedsNoUsageItem() throws {
        #expect(try Self.withP("05 07 15 00 26 FF 00 85 02 75 08 95 06 81 00") == .keyboardPage)
        #expect(try Self.withP("05 0D 85 03 75 08 95 01 91 02") == .digitizer)                 // an output item
        #expect(try Self.withP("06 D0 F1 85 04 75 08 95 01 B1 02") == .securityKey)            // a feature item
        #expect(try Self.withP("05 41 85 05 75 08 95 01 81 02") == .braille)
    }

    /// 3. A 4-byte usage whose page part is 0 is also read on the page in force.
    @Test func aFourByteUsageOnPageZeroIsReadOnThePageInForce() throws {
        #expect(try Self.withP("05 01 0B 06 00 00 00 A1 01 85 02 75 08 95 01 81 02 C0") == .keyboard)
        // The page at the usage item counts even when another page is in force at the main item.
        #expect(try Self.withP("05 01 0B 06 00 00 00 06 00 FF A1 01 85 02 75 08 95 01 81 02 C0") == .keyboard)
        #expect(try Self.withP("05 07 1B 00 00 00 00 2B FF 00 00 00 06 00 FF 85 02 75 08 95 01 81 00") == .keyboardPage)
    }

    /// 4. More classes that type or point.
    @Test func moreUsageClassesAreRefused() throws {
        func field(_ usage: String) throws -> DeviceInterfaceCheck.Refusal? { try Self.withP(usage + " 85 02 75 08 95 01 81 02") }
        #expect(try field("05 41 09 01") == .braille)
        #expect(try field("05 10 09 41") == .unicode)
        #expect(try field("05 0B 09 06") == .telephonyKeypad)
        #expect(try field("05 0B 09 B5") == .telephonyKeypad)
        #expect(try field("05 0B 19 B0 29 BB") == .telephonyKeypad)
        #expect(try field("05 0B 09 20") == nil)                                                // Hook Switch: not a key pad
        #expect(try field("05 0C 09 02") == .consumerKeypad)
        #expect(try field("05 8E 09 01") == .magneticStripe)
        for scroll in ["0A 33 02", "0A 34 02", "0A 35 02", "0A 36 02", "0A 37 02", "0A 38 02", "1A 00 02 2A 33 02"] {
            #expect(try field("05 0C " + scroll) == .wheel, "\(scroll)")
        }
        #expect(try field("05 0C 0A 32 02") == nil && field("05 0C 0A 39 02") == nil)
        let codes: [DeviceInterfaceCheck.Refusal] = [.consumerKeypad, .telephonyKeypad, .unicode, .braille, .magneticStripe]
        #expect(codes.map(\.code) == ["consumer-keypad", "telephony-keypad", "unicode", "braille", "magnetic-stripe"])
    }

    /// 5. Ruling: a joystick or gamepad is allowed; a Pointer collection inside it is not.
    @Test func gamepadsAndJoysticksAreAllowedWithoutAPointerCollection() throws {
        let gamepad = "05 01 09 05 A1 01 85 01 05 09 19 01 29 10 15 00 25 01 75 01 95 10 81 02 05 01 09 30 09 31 15 81 25 7F 75 08 95 02 81 02 C0"
        #expect(try Self.part(gamepad) == nil)
        #expect(try Self.part(gamepad.replacingOccurrences(of: "09 05 A1 01", with: "09 04 A1 01")) == nil)    // joystick
        #expect(try Self.part("05 01 09 05 A1 01 09 01 A1 00 85 01 09 30 09 31 75 08 95 02 81 02 C0 C0") == .pointer)
    }

    /// 6. Usages left before an End Collection are checked.
    @Test func usagesBeforeAnEndCollectionAreChecked() throws {
        #expect(try Self.part("06 00 FF 09 01 A1 01 85 01 75 08 95 01 09 01 81 02 05 07 09 04 C0") == .keyboardPage)
        #expect(try Self.part("06 00 FF 09 01 A1 01 85 01 75 08 95 01 09 01 81 02 05 01 09 06 06 00 FF C0") == .keyboard)
    }

    /// 7. Every scaled axis is clamped to a 16-bit integer's range.
    @Test func scaledAxesAreClampedToSixteenBits() throws {
        let recipe = try InputReportReaderRuleTests.recipe(cap: ["x", "y"], reports: [[
            "id": 1,
            "axes": [["axis": "x", "byte": 1, "size": 4, "signed": true, "order": "big", "full": 1, "invert": true],
                     ["axis": "y", "byte": 5, "size": 4, "signed": true, "order": "big", "full": 1]],
        ]])
        var reader = try InputReportReader(recipe)
        #expect(reader.read([1, 0x80, 0, 0, 0, 0x80, 0, 0, 0]) == [.axes([.init(.x, 32767), .init(.y, -32768)])])
        #expect(reader.read([1, 0, 0, 0, 93, 0, 0, 0, 94]) == [.axes([.init(.x, -32550), .init(.y, 32767)])])
        #expect(InputReportReader.axisRange == -32768...32767)
    }

    /// 8. Zero bytes after a complete descriptor are padding; anything else after it is still read.
    @Test func zeroPaddingAfterACompleteDescriptorIsAllowed() throws {
        let plain = try HIDDescriptor.parse(Descriptors.hex(Self.p))
        #expect(try HIDDescriptor.parse(Descriptors.hex(Self.p + " 00 00 00")) == plain)
        #expect(throws: HIDDescriptor.ParseError.reservedItem(at: 20)) { try HIDDescriptor.parse(Descriptors.hex(Self.p + " 00 01")) }
        // Inside an open collection, or with nothing before it, a zero is still an error.
        #expect(throws: HIDDescriptor.ParseError.reservedItem(at: 6)) { try HIDDescriptor.parse(Descriptors.hex("05 01 09 08 A1 01 00 00 C0")) }
        #expect(throws: HIDDescriptor.ParseError.reservedItem(at: 0)) { try HIDDescriptor.parse([0, 0, 0]) }
        // Padding after a forbidden part does not hide it.
        #expect(try Self.part("05 01 09 06 A1 01 C0 00 00") == .keyboard)
    }
}
