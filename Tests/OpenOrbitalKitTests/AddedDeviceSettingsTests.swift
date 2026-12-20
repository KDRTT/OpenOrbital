import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Stored pairs and cap settings of added devices, and what the app publishes about them (stage D, part 2).
@MainActor
struct AddedDeviceSettingsTests {
    static let six = try! DeviceFixture.read(DeviceFixture.base).device!
    static let device = DeviceKind(settingsKey: "exampleSixKeys")

    @Test func pairsStartFromTheRecipeAndStoreOnlyWhatDiffers() {
        let defaults = Recipes.defaults()
        var pairs = DevicePairs.load(from: defaults, recipe: Self.six)
        #expect(pairs.actions == [KeyPair("key1", "key2"): .media(.mute)] && !pairs.differsFromDefaults)
        pairs.save(to: defaults)
        #expect(!defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("device.exampleSixKeys") })
        pairs.set(.media(.next), for: KeyPair("key1", "key3"))
        pairs.set(.media(.next), for: KeyPair("key2", "key3"))                                // key 2 can't be held
        pairs.set(.media(.next), for: KeyPair("key1", "nope")); pairs.set(.media(.next), for: KeyPair("key1", "key1"))
        pairs.set(nil, for: KeyPair("key1", "key2"))
        pairs.save(to: defaults)
        #expect(defaults.string(forKey: "device.exampleSixKeys.pair.key1.key3") == "media:next")
        #expect(defaults.string(forKey: "device.exampleSixKeys.pair.key1.key2") == "none")
        defaults.set("media:play", forKey: "device.exampleSixKeys.pair.key3.key1")             // another version's, not this recipe's
        let read = DevicePairs.load(from: defaults, recipe: Self.six)
        #expect(read == pairs && read.actions == [KeyPair("key1", "key3"): .media(.next)])
        #expect(read.rows == [.init(pair: KeyPair("key1", "key2"), action: nil, isDefault: true),
                              .init(pair: KeyPair("key1", "key3"), action: .media(.next), isDefault: false)])
        var back = read
        back.set(.media(.mute), for: KeyPair("key1", "key2")); back.set(nil, for: KeyPair("key1", "key3"))
        back.save(to: defaults)
        #expect(Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("device.exampleSixKeys") }) == ["device.exampleSixKeys.pair.key3.key1"])
    }

    /// The Enterprise's pairs through the recipe are `SpecialActions`, name for name.
    @Test func theEnterprisesPairsAreStoredAsBefore() {
        let defaults = Recipes.defaults(), recipe = BuiltInDevices.enterprise
        var old = SpecialActions()
        old.set(nil, for: SpecialPair(.fit, .lock)); old.set(.media(.mute), for: SpecialPair(.ctrl, .esc))
        old.save(to: defaults, device: "spaceMouseEnterprise")
        let names = Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("special.") })
        var pairs = DevicePairs.load(from: defaults, recipe: recipe)
        #expect(pairs.actions == PairDetector.actions(old))
        pairs.set(.media(.next), for: KeyPair("alt", "tab"))
        pairs.save(to: defaults)
        #expect(Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("special.") }) == names.union(["special.spaceMouseEnterprise.pair.alt.tab"]))
        #expect(PairDetector.actions(SpecialActions.load(from: defaults, device: "spaceMouseEnterprise")) == pairs.actions)
        for first in EnterpriseKeyID.allCases { for second in EnterpriseKeyID.allCases {
            #expect(pairs.isValid(KeyPair(first.rawValue, second.rawValue)) == SpecialPair(first, second).isValid, "\(first) \(second)")
        } }
    }

    @Test func eachDeviceHasItsOwnCap() {
        let settings = AppSettings(defaults: Recipes.defaults())
        settings.scrollInverted = true
        #expect(settings.cap(of: Self.device) == CapSettings(reverseScroll: true))               // follows the app's
        var cap = settings.cap(of: Self.device)
        cap.speed = 9; settings.setCap(cap, of: Self.device)
        #expect(settings.cap(of: Self.device).speed == 4 && settings.defaults.object(forKey: "device.exampleSixKeys.scrollInverted") == nil)
        settings.scrollInverted = false
        #expect(!settings.cap(of: Self.device).reverseScroll)
        cap = settings.cap(of: Self.device); cap.reverseScroll = true; settings.setCap(cap, of: Self.device)
        #expect(settings.cap(of: Self.device).reverseScroll && !settings.scrollInverted && settings.bridgeSpeed == 1 && settings.wirelessBridgeSpeed == 1)
        // The built-in devices keep their stored names.
        for kind in [DeviceKind.spaceMouseEnterprise, .spaceMouseWireless] {
            var value = settings.cap(of: kind); value.speed = 2; value.axes.settings[.zoom] = BridgeAxisSetting(source: .x)
            settings.setCap(value, of: kind)
        }
        #expect(settings.bridgeSpeed == 2 && settings.wirelessBridgeSpeed == 2)
        #expect(settings.bridgeAxes.setting(for: .zoom).source == .x && settings.wirelessBridgeAxes.setting(for: .zoom).source == .x)
    }

    @Test func theDriverUsesTheStoredPairsAndCap() throws {
        let env = try AddedDevicesTests().sixKeys()
        env.inputs.present = [MadeUp.interface()]
        env.driver.start()
        env.inputs.report(capReport([350, 0, 0, 0, 0, 0])); env.time = 0.016
        env.inputs.report(capReport([350, 0, 0, 0, 0, 0]))
        #expect(env.bridge.lines.contains { $0.contains(#""t":"axis""#) } && !env.bridge.lines.contains { $0.contains("zoom") })
        // Pushing right zooms now, on this device only.
        var cap = CapSettings()
        cap.axes = BridgeAxes(settings: [.zoom: BridgeAxisSetting(source: .x), .panX: BridgeAxisSetting(source: .y)])
        AppSettings(defaults: env.defaults).setCap(cap, of: Self.device)
        var pairs = DevicePairs(recipe: Self.six)
        pairs.set(.media(.next), for: KeyPair("key1", "key3")); pairs.save(to: env.defaults)
        env.driver.sync()
        env.bridge.lines = []
        env.time = 0.032; env.inputs.report(capReport([350, 0, 0, 0, 0, 0]))
        #expect(env.bridge.lines.count == 1 && env.bridge.lines[0].contains(#""t":"zoom""#))
        env.inputs.report([2, 0b1]); env.inputs.report([2, 0b101]); env.inputs.report([2, 0])
        #expect(env.media == [.next])
        // The Enterprise's own cap keeps its axes.
        env.bridge.lines = []
        env.controller.handle(report: capReport([350, 0, 0, 0, 0, 0])); env.time = 0.048
        env.controller.handle(report: capReport([350, 0, 0, 0, 0, 0]))
        #expect(env.bridge.lines.contains { $0.contains(#""t":"axis""#) } && !env.bridge.lines.contains { $0.contains("zoom") })
    }

    @Test func theSettingsEditADevicesKeysPairsAndCapApartFromTheEnterprises() {
        let defaults = Recipes.defaults()
        let store = SettingsStore(defaults: defaults, registry: Recipes.registry(), linked: false, strings: Strings(), systemLanguages: { ["en"] })
        store.editLayouts(of: Self.device) { $0.setSideKey("key1", to: .media(.next), in: .anyApp) }
        #expect(store.layouts(of: Self.device).sideKey("key1", in: .anyApp) == .media(.next) && store.layouts == store.layouts(of: .spaceMouseEnterprise))
        #expect(store.layouts.sideKey("key1", in: .anyApp) == .builtIn)
        store.editPairs(of: BuiltInDevices.enterprise) { $0.set(nil, for: KeyPair("fit", "lock")) }
        #expect(store.special.action(for: SpecialPair(.fit, .lock)) == nil)
        var cap = store.cap(of: .spaceMouseEnterprise); cap.speed = 3; cap.reverseScroll = true
        store.setCap(cap, of: .spaceMouseEnterprise)
        #expect(store.bridgeSpeed == 3 && store.scrollInverted && store.cap(of: Self.device).reverseScroll)
        // Settings of a newer app: nothing is written.
        store.settings.settingsFormatVersion = 99
        store.editLayouts(of: Self.device) { $0.setSideKey("key1", to: .nothing, in: .anyApp) }
        store.editPairs(of: Self.six) { $0.set(nil, for: KeyPair("key1", "key2")) }
        store.setCap(CapSettings(speed: 4), of: Self.device)
        #expect(store.layouts(of: Self.device).sideKey("key1", in: .anyApp) == .media(.next) && !store.pairs(of: Self.six).differsFromDefaults)
        #expect(store.cap(of: Self.device).speed == 1)
    }

    @Test func theConnectedDevicesAreThoseOfEveryRecipe() throws {
        let registry = try RecipeRegistry(Recipes.builtIn + [try DeviceFixture.read(DeviceFixture.base)])
        func id(_ vendor: Int, _ product: Int, _ transport: String = "USB") -> DeviceIdentity { DeviceIdentity(vendorID: vendor, productID: product, transport: transport) }
        let present = [id(0x256F, 0xC633), id(0x256F, 0xC652), id(0x1209, 1, "Bluetooth Low Energy"), id(0x256F, 0xC6AB), id(0x046D, 1)]
        #expect(ConnectedDevices.transports(present, added: ["exampleSixKeys": .listening], registry: registry)
                == ["spaceMouseEnterprise": "USB", "spaceMouseWireless": "USB", "exampleSixKeys": "Bluetooth Low Energy", "3dconnexion-c6ab": "USB"])
        #expect(ConnectedDevices.transports(present, added: ["exampleSixKeys": .notConnected], registry: registry)["exampleSixKeys"] == nil)
        #expect(ConnectedDevices.transports(present, added: ["exampleSixKeys": .refused(.keyboard)], registry: registry)["exampleSixKeys"] != nil)
        #expect(DeviceMonitor.others(in: registry) == [DeviceIDs(vendorID: 0x1209, productID: 1)])
        registry.setSwitchedOff(["com.example.sixkeys"])                                        // off: still that device
        #expect(DeviceMonitor.others(in: registry).count == 1 && DeviceMonitor.others(in: Recipes.registry()).isEmpty)
    }

    @Test func theSettingsReadTheStateAndTheBattery() {
        let defaults = Recipes.defaults()
        for state in [AddedDeviceState.notConnected, .cannotOpen, .listening, .refused(.securityKey)] { #expect(AddedDeviceState(text: state.text) == state) }
        #expect(AddedDeviceState(text: "x") == nil)
        defaults.set(["exampleSixKeys": "refused:keyboard", "other": "?"], forKey: SettingsLink.addedDevicesKey)
        defaults.set(["exampleSixKeys": 40], forKey: SettingsLink.addedBatteriesKey)
        defaults.set(70, forKey: SettingsLink.batteryKey)
        let store = SettingsStore(defaults: defaults, registry: Recipes.registry(), linked: false, strings: Strings(), systemLanguages: { ["en"] })
        #expect(store.addedDevices == ["exampleSixKeys": .refused("keyboard")])
        #expect(store.battery(of: Self.device)?.percent == 40 && store.battery(of: .cadMouseProWireless)?.percent == 70 && store.battery(of: .spaceMouseEnterprise) == nil)
    }
}
