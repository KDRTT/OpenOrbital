import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

struct DeviceKindTests {
    @Test func knownProductIdsMapToTheirKind() {
        #expect(DeviceKind(vendorID: 0x256F, productID: 0xC633) == .spaceMouseEnterprise)
        #expect(DeviceKind(vendorID: 0x256F, productID: 0xC654) == .cadMouseProWireless)
        #expect(DeviceKind(vendorID: 0x256F, productID: 0xC999) == .unknown3Dconnexion(productID: 0xC999))
        #expect(DeviceKind(vendorID: 0x046D, productID: 0xB034) == .other)
    }

    @Test func settingsKeysAreStable() {
        // Stored in users' settings: these strings must never change.
        #expect(DeviceKind.spaceMouseEnterprise.settingsKey == "spaceMouseEnterprise")
        #expect(DeviceKind.cadMouseProWireless.settingsKey == "cadMouseProWireless")
        #expect(DeviceKind.unknown3Dconnexion(productID: 0xC999).settingsKey == "3dconnexion-c999")
    }
}

/// Stage A2, step 4: `DeviceKind` comes from the device recipes.
struct DeviceKindFromRecipesTests {
    @Test func theKindComesFromTheRecipes() {
        #expect(DeviceKind(vendorID: 0x256F, productID: 0xC652) == .spaceMouseWireless)
        #expect(DeviceKind.spaceMouseEnterprise.displayName == "SpaceMouse Enterprise")
        #expect(DeviceKind.cadMouseProWireless.displayName == "CadMouse Pro Wireless")
        #expect(DeviceKind.spaceMouseWireless.displayName == "SpaceMouse Wireless")
        #expect(DeviceKind.spaceMouseEnterprise.recipe?.id == "openorbital.spacemouse-enterprise")
        #expect(DeviceKind.unknown3Dconnexion(productID: 0xC999).displayName == "3Dconnexion device C999")
        #expect(DeviceKind.other.displayName == "Other device" && !DeviceKind.other.is3Dconnexion && DeviceKind.spaceMouseWireless.is3Dconnexion)
        // `switch` still works through `~=`.
        let name: String = switch DeviceKind(vendorID: 0x256F, productID: 0xC654) {
        case .spaceMouseEnterprise: "enterprise"
        case .cadMouseProWireless: "cadmouse"
        default: "other"
        }
        #expect(name == "cadmouse")
    }

    @Test func withoutRecipesEveryDeviceIsUnknownAndTheStoredKeysStay() {
        RecipeRegistry.$override.withValue(RecipeRegistry()) {
            #expect(DeviceKind(vendorID: 0x256F, productID: 0xC633) == .unknown3Dconnexion(productID: 0xC633))
            #expect(DeviceKind(vendorID: 0x256F, productID: 0xC633).displayName == "3Dconnexion device C633")
            #expect(DeviceKind(vendorID: 0x046D, productID: 0xB034) == .other)
            #expect(DeviceKind.spaceMouseEnterprise.settingsKey == "spaceMouseEnterprise" && DeviceKind.spaceMouseEnterprise.recipe == nil)
            #expect(DeviceKind.spaceMouseEnterprise.displayName == "spaceMouseEnterprise")
        }
        // A switched-off recipe still names its device (only its driver stops).
        RecipeRegistry.$override.withValue(Recipes.registry(off: ["openorbital.spacemouse-enterprise"])) {
            #expect(DeviceKind(vendorID: 0x256F, productID: 0xC633) == .spaceMouseEnterprise)
        }
    }
}

struct DeviceIdentityTests {
    @Test func theFirstEntryWithVendorAndProductWins() {
        let chain: [[String: Any]] = [
            ["PrimaryUsagePage": NSNumber(value: 1)],   // the event service itself has no ids
            ["VendorID": NSNumber(value: 0x256F), "ProductID": NSNumber(value: 0xC654), "Product": "CadMouse Pro Wireless",
             "Transport": "Bluetooth Low Energy", "SerialNumber": ""],
            ["VendorID": NSNumber(value: 1), "ProductID": NSNumber(value: 2)],
        ]
        let identity = DeviceIdentity.from(chain: chain)
        #expect(identity?.kind == .cadMouseProWireless)
        #expect(identity?.transport == "Bluetooth Low Energy")
        #expect(identity?.serial == nil)   // an empty serial counts as none
    }

    @Test func noIdsMeansNoIdentity() {
        #expect(DeviceIdentity.from(chain: [["Product": "Apple Internal Keyboard / Trackpad"]]) == nil)
        #expect(DeviceIdentity.from(chain: []) == nil)
    }

    @Test func driverVirtualDevicesAreRecognised() {
        #expect(DeviceIdentity(vendorID: 0x256F, productID: 0xC671, name: "3Dconnexion Virtual Mouse").isVirtual)
        #expect(DeviceIdentity(vendorID: 0x256F, productID: 0xC671, serial: "com.3dconnexion.virtual.mouse").isVirtual)
        #expect(!DeviceIdentity(vendorID: 0x256F, productID: 0xC654, name: "CadMouse Pro Wireless").isVirtual)
    }

    @Test func interfacesOfOneDeviceShareAPhysicalKey() {
        let mouse = DeviceIdentity(vendorID: 0x256F, productID: 0xC654, name: "CadMouse Pro Wireless", locationID: 42)
        var vendor = mouse; vendor.transport = "Bluetooth Low Energy"
        #expect(mouse.physicalKey == vendor.physicalKey)
        var other = mouse; other.locationID = 43
        #expect(mouse.physicalKey != other.physicalKey)
    }
}

struct InputTallyTests {
    @Test func countsPerDeviceAndKindAndListsButtons() {
        var tally = InputTally()
        tally.record(device: "CadMouse Pro Wireless", kind: .scroll)
        tally.record(device: "CadMouse Pro Wireless", kind: .scroll)
        tally.record(device: "CadMouse Pro Wireless", kind: .down(3))
        tally.record(device: "CadMouse Pro Wireless", kind: .down(0))
        tally.record(device: "no sender", kind: .move)
        #expect(tally.counts["CadMouse Pro Wireless"]?[.scroll] == 2)
        #expect(tally.buttons(of: "CadMouse Pro Wireless") == [0, 3])
        #expect(tally.summary.first == "CadMouse Pro Wireless: 4 events — scroll 2, button 0 down 1, button 3 down 1")
        #expect(tally.summary.count == 2)
    }
}
