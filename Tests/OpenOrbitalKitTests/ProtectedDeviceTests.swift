import Foundation
import Testing
@testable import OpenOrbitalCore

/// Release review (2026-12-20), finding 5: a device recipe naming the usage page of a security key (FIDO), a phone keypad
/// (telephony), typed characters (Unicode), a Braille display or a card reader (magnetic stripe) is refused by the validator
/// itself, before any device is seen, as docs/REVIEWING-RECIPES.md says.
struct ProtectedDeviceTests {
    typealias D = DeviceFixture

    static func match(_ page: String, _ usage: String? = nil) -> RecipeError? {
        D.error { $0["match"] = ["vendorId": "0x1209", "productId": "0x0001", "usagePage": page].merging(usage.map { ["usage": $0] } ?? [:]) { $1 } }
    }

    @Test func theReviewersSecurityKeyIsRefused() throws {
        let data = try Data(contentsOf: DuplicateKeyTests.folder.appendingPathComponent("device/d02-yubikey.openorbital-recipe"))
        #expect(throws: RecipeError.readsProtectedDevice("0x1050:0x0407 page 0xF1D0")) { try RecipeValidator.read(data, source: .user) }
    }

    @Test func everyProtectedPageIsRefusedWithAnyUsage() {
        for page in ["0xF1D0", "0x000B", "0x0010", "0x0041", "0x008E"] {
            #expect(Self.match(page) == .readsProtectedDevice("0x1209:0x0001 page \(page)"), "\(page)")
            #expect(Self.match(page, "0x0001") == .readsProtectedDevice("0x1209:0x0001 page \(page) usage 0x0001"), "\(page)")
        }
        #expect(DeviceInterfaceCheck.protectedPages == [0xF1D0, 0x0B, 0x10, 0x41, 0x8E])
        // Its neighbours stay allowed: a vendor page, the consumer page with a usage, a multi-axis controller.
        #expect(Self.match("0xFF00") == nil)
        #expect(Self.match("0xF1D1") == nil)
        #expect(Self.match("0x0001", "0x0008") == nil)
    }

    @Test func theRefusalHasItsCodePathAndSentence() {
        let error = RecipeError.readsProtectedDevice("0x1050:0x0407 page 0xF1D0")
        #expect(error.code == "reads-protected-device" && error.path == "match.usagePage")
        #expect(error.description == "The recipe would read 0x1050:0x0407 page 0xF1D0, a security key, phone keypad, Unicode or Braille keyboard, or card reader: a recipe can never read one.")
    }
}
