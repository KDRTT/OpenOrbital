import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Connected devices for the assistant tests: what IORegistry would say, made up.
enum FakeDevices {
    /// A vendor-page device with two input reports (13 and 2 bytes with their ids).
    static let vendorDescriptor: [UInt8] = [0x06, 0x00, 0xFF, 0x09, 0x01, 0xA1, 0x01, 0x85, 0x01, 0x09, 0x02, 0x15, 0x00, 0x25, 0xFF, 0x75, 0x08, 0x95, 0x0C, 0x81, 0x02,
                                            0x85, 0x02, 0x09, 0x03, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02, 0xC0]
    static let keyboardDescriptor: [UInt8] = [0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02, 0xC0]

    static func interface(vendor: Int = 0x1209, product: Int = 0x0001, name: String = "Six Keys", transport: String = "USB", serial: String? = "SERIAL-12345",
                          page: Int = 0xFF00, usage: Int = 1, pairs: [(Int, Int)] = [], descriptor: [UInt8] = vendorDescriptor) -> HIDInterfaceRecord {
        HIDInterfaceRecord(identity: .init(vendorID: vendor, productID: product, name: name, transport: transport, serial: serial, locationID: 0x1420_0000),
                           usagePage: page, usage: usage, usagePairs: pairs.map { .init(page: $0.0, id: $0.1) }, descriptor: descriptor, maxInputReportBytes: 13)
    }
    static let keyboard = interface(vendor: 0x046D, product: 0xC31C, name: "Sam's Keyboard", serial: "KB-777", page: 1, usage: 6, descriptor: keyboardDescriptor)
}

@Suite struct DeviceEligibilityTests {
    typealias F = FakeDevices

    @Test func aVendorPageDeviceMayBeWatched() throws {
        #expect(DeviceEligibility.refusal(of: [F.interface()]) == nil)
        let reports = try HIDDescriptor.parse(F.vendorDescriptor).reports
        #expect(reports.map(\.id) == [1, 2] && reports.map(\.length) == [13, 2])
    }

    @Test(arguments: [(1, 1, "pointer"), (1, 2, "mouse"), (1, 6, "keyboard"), (1, 7, "keypad"), (7, 1, "keyboard-page"), (0x0D, 4, "digitizer"), (0xF1D0, 1, "security-key")])
    func oneSuchUsageOnAnyInterfaceRefusesTheWholeDevice(_ page: Int, _ usage: Int, _ code: String) {
        // As the second interface's primary usage, and as one of the pairs of an otherwise fine one.
        #expect(DeviceEligibility.refusal(of: [F.interface(), F.interface(page: page, usage: usage)])?.code == code)
        #expect(DeviceEligibility.refusal(of: [F.interface(pairs: [(0xFF00, 1), (page, usage)])])?.code == code)
    }

    @Test func aKeyboardHiddenInTheDescriptorIsFound() {
        #expect(DeviceEligibility.refusal(of: [F.interface(descriptor: F.vendorDescriptor + F.keyboardDescriptor)])?.code == "keyboard")
        #expect(DeviceEligibility.refusal(of: [F.interface(descriptor: [])])?.code == "descriptor-unreadable")
        #expect(DeviceEligibility.refusal(of: [F.interface(descriptor: Array(F.vendorDescriptor.dropLast(3)))])?.code == "descriptor-unreadable")
    }

    @Test func appleVirtualAndBuiltInDevicesAreRefused() {
        #expect(DeviceEligibility.refusal(of: [F.interface(vendor: 0x05AC)])?.code == "apple-device")
        #expect(DeviceEligibility.refusal(of: [F.interface(vendor: 0x004C)])?.code == "apple-device")
        #expect(DeviceEligibility.refusal(of: [F.interface(serial: "com.3dconnexion.virtual")]) == .virtual)
        for transport in ["SPI", "FIFO", ""] { #expect(DeviceEligibility.refusal(of: [F.interface(transport: transport)]) == .builtIn) }
    }

    @Test func interfacesOfOneDeviceAreGrouped() {
        let devices = DeviceEligibility.devices([F.interface(), F.keyboard, F.interface(page: 0x0C, usage: 1), F.interface(serial: "other")])
        #expect(devices.map(\.interfaces.count).sorted() == [1, 1, 2])
    }

    @Test func theRegistryIsReadWithoutOpeningAnything() throws {
        // Whatever this Mac has: only that reading works and names a vendor.
        #expect(DeviceCatalog.interfaces().allSatisfy { $0.identity.vendorID >= 0 })
        let record = try #require(DeviceCatalog.record(["VendorID": 0x1209, "ProductID": 1, "Product": "X", "Transport": "USB", "PrimaryUsagePage": 0xFF00, "PrimaryUsage": 1,
                                                        "ReportDescriptor": Data([1, 2]), "MaxInputReportSize": 13,
                                                        "DeviceUsagePairs": [["DeviceUsagePage": 1, "DeviceUsage": 6]]]))
        #expect(record.usagePairs == [.init(page: 1, id: 6)] && record.descriptor == [1, 2] && record.maxInputReportBytes == 13 && record.usagePage == 0xFF00)
        #expect(DeviceCatalog.record(["Product": "no ids"]) == nil)
    }
}
