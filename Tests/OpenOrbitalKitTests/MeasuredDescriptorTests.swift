import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// A HID interface as it was read from the IORegistry of a real device (`Tests/Fixtures/hid/`).
struct MeasuredInterface: Decodable {
    var vendorID: Int, productID: Int, transport: String
    var primaryUsagePage: Int, primaryUsage: Int, maxInputReportSize: Int
    var reportDescriptor: [String]

    var bytes: [UInt8] {
        let digits = Array(reportDescriptor.joined())
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...($0 + 1)]), radix: 16)! }
    }

    static func load(_ name: String) throws -> MeasuredInterface {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/hid/\(name).json")
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

/// The SpaceMouse Enterprise's descriptor, measured 2026-12-16 (docs/history/DESIGN-device-recipe.md, "What the next step needs", 1).
struct MeasuredDescriptorTests {
    typealias U = HIDDescriptor.Usage

    @Test func theEnterprisesInterfaceIsAMultiAxisControllerWithTheReportsTheRecipeReads() throws {
        let measured = try MeasuredInterface.load("spacemouse-enterprise")
        let descriptor = try HIDDescriptor.parse(measured.bytes)
        #expect(descriptor.collections.filter { $0.depth == 0 }.map(\.usage) == [U(page: 1, id: 8)])
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == nil)
        // Report 1: six 16-bit axes. Report 3: 31 button bits. Report 28: six 16-bit key codes, of which the app reads the
        // first one's low byte (as it always did). Lengths count the report id.
        #expect(descriptor.report(.input, id: 1)?.length == 13 && descriptor.report(.input, id: 3)?.length == 5)
        #expect(descriptor.report(.input, id: 28)?.length == 13 && descriptor.report(.input, id: 1)?.length == measured.maxInputReportSize)
    }

    @Test func theBuiltInRecipeIsAllowedOnItWithoutAWarning() throws {
        let measured = try MeasuredInterface.load("spacemouse-enterprise"), recipe = BuiltInDevices.enterprise
        #expect(recipe.match == .init(vendorID: measured.vendorID, productID: measured.productID,
                                      usagePage: measured.primaryUsagePage, usage: measured.primaryUsage))
        #expect(DeviceInterfaceCheck.check(descriptor: measured.bytes, primaryUsagePage: measured.primaryUsagePage,
                                           primaryUsage: measured.primaryUsage, vendorID: measured.vendorID, recipe: recipe) == .allowed(warnings: []))
    }

    /// Naming the interface must not let an added recipe in beside a core driver's built-in one.
    @Test func noAddedRecipeSharesADeviceOrADriverWithABuiltInOne() throws {
        typealias D = DeviceFixture
        func match(_ product: String, _ page: String, _ usage: String? = nil) -> [String: Any] {
            var value = ["vendorId": "0x256F", "productId": product, "usagePage": page]
            if let usage { value["usage"] = usage }
            return value
        }
        // The Enterprise's driver opens one interface: a recipe can leave it out, never name another.
        #expect(D.error(in: D.screen) { $0["match"] = match("0xC633", "0x0001", "0x0008") } == nil)
        #expect(D.error(in: D.screen) { $0["match"] = match("0xC633", "0xFF00") } == .wrongDevice(driver: "tdx-enterprise", match: "0x256F:0xC633 page 0xFF00"))
        #expect(D.error(in: D.screen) { $0["match"] = match("0xC633", "0x0001", "0x0004") } != nil)
        for off in [[], Set(Recipes.ids)] {
            let registry = Recipes.registry(off: off)
            #expect(throws: RecipeError.self) { try registry.add(try D.read(D.screen)) }
            // The receiver's driver opens the whole page 0xFF00, so a usage on it makes no other interface.
            for driver in ["tdx-receiver", nil] {
                var recipe = D.base
                recipe["match"] = match("0xC652", "0xFF00", "0x0001"); recipe["driver"] = driver
                let read = try D.read(recipe)
                #expect(throws: RecipeError.alreadyLoaded("0x256F:0xC652 page 0xFF00", at: "match")) { try registry.add(read) }
            }
        }
    }
}

/// The SpaceMouse Wireless's USB Universal Receiver, page 0xFF00 (real device, read 2026-12-20).
@MainActor
struct MeasuredReceiverDescriptorTests {
    typealias U = HIDDescriptor.Usage

    @Test func theReceiversVendorInterfaceHasNoKeyboardMousePointerWheelOrDigitizerAndIsNotRefusedForSeizing() throws {
        let measured = try MeasuredInterface.load("spacemouse-wireless-receiver")
        let descriptor = try HIDDescriptor.parse(measured.bytes)
        #expect(measured.bytes.count == 448)
        // Three top-level collections: a vendor one (0xFF00:0xFF00), Generic Desktop's Multi-axis Controller (0x01:0x08), and
        // another vendor one (0xFF0A:0x0001).
        #expect(descriptor.collections.filter { $0.depth == 0 }.map(\.usage) == [U(page: 0xFF00, id: 0xFF00), U(page: 1, id: 8), U(page: 0xFF0A, id: 1)])
        // The cap's report 1 is six 16-bit axes (13 bytes with the id).
        #expect(descriptor.report(.input, id: 1)?.length == 13 && descriptor.report(.input, id: 1)?.length == measured.maxInputReportSize)
        #expect(DeviceInterfaceCheck.forbiddenPart(of: descriptor) == nil)
        let interface = MadeUp.interface(1, vendor: measured.vendorID, product: measured.productID, page: measured.primaryUsagePage,
                                         usage: measured.primaryUsage, measured.bytes)
        #expect(SpaceMouseWirelessController.seizeRefusal([interface], recipe: BuiltInDevices.wireless) == nil)
    }
}
