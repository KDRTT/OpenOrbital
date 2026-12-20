import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

/// The one settings page: what each device gets, from its recipe (stage D, part 2).
@MainActor struct DevicePageTests {
    typealias B = BuiltInDevices
    func page(_ recipe: DeviceRecipe) -> DevicePage { DevicePage(recipe: recipe) }
    static let six = try! DeviceFixture.read(DeviceFixture.base).device!

    @Test func theBuiltInDevicesKeepTheirPages() {
        // Screen, Keys, Special and Cap moved under each app (the app bar); the recipe's tabs are as before.
        #expect(page(B.enterprise).tabs == [.device, .apps, .tools])
        #expect(page(B.enterprise).recipeTabs == [.device, .apps, .screen, .keys, .special, .cap, .tools])
        #expect(page(B.cadMouse).tabs == [.device, .scrolling, .buttons, .tools])
        #expect(page(B.wireless).tabs == [.device, .cap, .buttons])
        #expect([B.enterprise, B.cadMouse, B.wireless].map { page($0).firstTab } == [.device, .scrolling, .cap])
        #expect(page(B.enterprise).deviceRows == [.mode, .connection, .threeDxWare, .recipeSwitch])
        #expect(page(B.cadMouse).deviceRows == [.connection, .battery, .firmware, .productID, .recipeSwitch])
        #expect(page(B.wireless).deviceRows == [.connection, .battery, .productID, .recipeSwitch])
        #expect(page(B.enterprise).checks == [.accessibility, .threeDxWare, .profile])
        #expect(page(B.cadMouse).checks == [.accessibility, .smartScrolling, .extraButtons])
        #expect([B.enterprise, B.cadMouse, B.wireless].map { page($0).keyStore } == [.layouts, .cadMouse, .wireless])
        #expect(page(B.enterprise).capScrolls && !page(B.wireless).capScrolls)
        // The tab names are stored: the old ones keep working, under the old keys.
        #expect(DeviceSettingsView.tabKey("cadMouseProWireless") == "ui.cadMouseTab" && DeviceSettingsView.tabKey("spaceMouseEnterprise") == "ui.enterpriseTab")
        #expect(DeviceSettingsView.tabKey("spaceMouseWireless") == "ui.wirelessTab" && DeviceSettingsView.tabKey("exampleSixKeys") == "ui.tab.exampleSixKeys")
    }

    @Test func anAddedDeviceGetsThePageOfWhatItHas() throws {
        #expect(page(Self.six).tabs == [.device, .apps] && page(Self.six).firstTab == .device)
        #expect(page(Self.six).recipeTabs == [.device, .special, .cap, .buttons] && page(Self.six).appParts == [.keys, .special, .cap])
        #expect(page(Self.six).deviceRows == [.connection, .productID, .problem, .recipeSwitch])
        #expect(page(Self.six).keyStore == .layouts && page(Self.six).capScrolls && page(Self.six).checks.isEmpty)
        let keysOnly = try DeviceFixture.read({ var o = DeviceFixture.base; o["has"] = ["battery": true]; o["pairs"] = []
            o["input"] = ["reports": [["id": 2, "minLength": 3, "bits": [["key": "key1", "byte": 1, "bit": 0]], "battery": ["byte": 2, "max": 100]]]]; return o }()).device!
        #expect(page(keysOnly).tabs == [.device, .apps] && page(keysOnly).appParts == [.keys, .special] && page(keysOnly).deviceRows.contains(.battery))
        // A driver the app doesn't know gives nothing: no screen tabs, whatever the name says.
        var unknown = Self.six; unknown.driver = "acme"
        #expect(page(unknown).isAdded && page(unknown).tabs == page(Self.six).tabs)
    }

    @Test func drawingsHaveTheirWidths() {
        func widths(_ recipe: DeviceRecipe) -> [CGFloat] { recipe.drawings.map { page(recipe).width(of: LineArtDrawing($0, of: recipe)) } }
        #expect(widths(B.enterprise) == [250] && widths(B.cadMouse) == [210, 270] && widths(B.wireless) == [220] && widths(Self.six) == [270])
    }

    @Test func everyKeySaysWhatItDoes() {
        for id in EnterpriseKeyID.allCases { #expect(B.enterprise.does(B.enterprise.key(id.rawValue)!) == id.does, "\(id)") }
        var key = Self.six.key("key2")!
        #expect(Self.six.does(key) == "Does nothing yet." && Self.six.does(Self.six.key("key1")!) == "Sends Escape to the app in front.")
        key.job = .lock
        #expect(Self.six.does(key) == "Locks the device to the app in front.")
        let labels = [B.enterprise.key("esc")!, B.enterprise.key("shift")!, Self.six.key("key1")!].map(DeviceSettingsView.defaultLabel)
        #expect(labels == ["Default (⎋)", "Default", "Default (⎋)"])
    }

    @Test func specialActionRowsDefaultsAndProblems() {
        let recipe = B.enterprise
        var special = DevicePairs(recipe: recipe)
        #expect(special.rows.map(\.pair) == [KeyPair("shift", "lock"), KeyPair("fit", "lock")])
        #expect(special.rows.allSatisfy { $0.isDefault && $0.isOn } && !special.differsFromDefaults)
        #expect(recipe.newPair == KeyPair("ctrl", "esc"))                                      // as before
        special.set(nil, for: KeyPair("fit", "lock")); special.set(.media(.mute), for: KeyPair("ctrl", "esc"))
        let rows = special.rows
        #expect(rows.count == 3 && rows.last == .init(pair: KeyPair("ctrl", "esc"), action: .media(.mute), isDefault: false))
        #expect(rows.first { $0.pair == KeyPair("fit", "lock") }?.isOn == false && special.differsFromDefaults)
        #expect(recipe.slowedNote(KeyPair("fit", "lock")) == "Fit acts on release" && recipe.slowedNote(KeyPair("ctrl", "esc")) == "No key slowed")
        #expect(recipe.problem(adding: KeyPair("ctrl", "esc"), to: special) == "Ctrl then Esc is already in the list.")
        #expect(recipe.problem(adding: KeyPair("fit", "lock"), to: special) == "Fit then Lock is already in the list.")   // a default that is off
        #expect(recipe.problem(adding: KeyPair("esc", "esc"), to: special) == "Pick two different keys.")
        #expect(recipe.problem(adding: KeyPair("enter", "esc"), to: special)?.hasPrefix("Enter can't be held") == true)
        #expect(recipe.problem(adding: KeyPair("alt", "v2"), to: special) == nil)
        #expect(special.firstKeys.contains { $0.id == "shift" } && !special.firstKeys.contains { $0.id == "topBottom" })
        #expect(Self.six.newPair == KeyPair("key1", "key2"))
    }

    /// Every refusal of the check has a sentence of its own, not the one for "not understood".
    @Test func everyRefusalHasASentence() {
        typealias R = DeviceInterfaceCheck.Refusal
        let unclear = DeviceReason.text(code: "?")
        for refusal in [R.appleDevice, .keyboard, .keypad, .keyboardPage, .mouse, .pointer, .wheel, .digitizer, .securityKey, .consumerKeypad, .telephonyKeypad,
                        .unicode, .braille, .magneticStripe, .transport, .vendorIDSource] {
            #expect(DeviceReason.text(code: refusal.code) != unclear, "\(refusal.code)")
        }
        for refusal in [R.vendorDiffers, .descriptorUnreadable(.empty), .usagePageDiffers, .usageDiffers, .primaryUsageNotDeclared] {
            #expect(DeviceReason.text(code: refusal.code) == unclear)
        }
        #expect(DeviceReason.text(.listening) == nil && DeviceReason.text(.notConnected) == nil && DeviceReason.text(nil) == nil)
        #expect(DeviceReason.text(.refused(.mouse)) == "A mouse, or it has a pointer or a wheel." && DeviceReason.text(.cannotOpen) != nil)
    }
}
