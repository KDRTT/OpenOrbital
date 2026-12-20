import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// An app's own bar (docs/history/PLAN-app-layouts.md, "An app's own bar"): Screen, Keys, Special and Cap under each app, with Any
/// Application as the level for every app. The settings model, the fallback at run time, and what existing users keep.
@MainActor
struct AppBarTests {
    typealias B = BuiltInDevices
    static let solidCraft = ModuleCatalog.solidCraftApp, claude = "com.anthropic.claudefordesktop", xcode = "com.apple.dt.Xcode"
    static let six = try! DeviceFixture.read(DeviceFixture.base).device!
    static var sixKind: DeviceKind { DeviceKind(settingsKey: six.settingsKey) }

    // MARK: The pages

    @Test func aDeviceWithTwoPartsPerAppGetsTheAppBar() {
        let enterprise = DevicePage(recipe: B.enterprise), wireless = DevicePage(recipe: B.wireless), cadMouse = DevicePage(recipe: B.cadMouse)
        #expect(enterprise.appParts == [.screen, .keys, .special, .cap] && enterprise.hasAppBar)
        #expect(enterprise.appBar(anyApp: false) == [.overview, .screen, .keys, .special, .cap])
        #expect(enterprise.appBar(anyApp: true) == [.screen, .keys, .special, .cap])
        // The SpaceMouse Wireless keeps Cap (its only part per app, with the app pop-up); the CadMouse is unchanged.
        #expect(wireless.appParts == [.cap] && !wireless.hasAppBar && wireless.tabs == [.device, .cap, .buttons])
        #expect(cadMouse.appParts.isEmpty && cadMouse.tabs == [.device, .scrolling, .buttons, .tools])
        // An added device's keys are "Buttons" on its bar; the Enterprise's are "Keys".
        #expect(AppPart.keys.title(for: DevicePage(recipe: Self.six)) == "Buttons" && AppPart.keys.title(for: enterprise) == "Keys")
        #expect(wireless.capRoles == [.bridge] && enterprise.capRoles == [.bridge, .stream, .scroll])
    }

    @Test func whatTheCapDoesComesFromTheRecipe() throws {
        let all: Set<CapRole> = [.bridge, .stream, .scroll]
        func app(_ change: (inout [String: Any]) -> Void) throws -> AppRecipe {
            var object = RecipeFixture.base
            change(&object)
            return try #require(try RecipeFixture.read(object).app)
        }
        #expect(CapRole.of(try app { $0["provider"] = "solidcraft" }, roles: all) == .bridge)
        #expect(CapRole.of(try app { $0["provider"] = "claude" }, roles: all) == .scroll)
        let stream = try app { $0["formatVersion"] = 2; $0.removeValue(forKey: "provider"); $0["motion"] = ["axes": ["x"]]
            $0["commands"] = [["id": "robot.grip", "label": "Grip", "symbol": "a", "run": "stream"]]; $0["blocks"] = [] }
        #expect(CapRole.of(stream, roles: all) == .stream)
        #expect(CapRole.of(try app { $0["provider"] = "robot" }, roles: all) == .none)
        #expect(CapRole.of(nil, roles: all) == .none)                              // no recipe, or its recipe is off
        // The SpaceMouse Wireless only drives SolidCraft: an app that receives the stream gets nothing from it.
        #expect(CapRole.of(stream, roles: [.bridge]) == .none)
        // The name decides nothing: a recipe for SolidCraft's bundle id without its provider does not move the view.
        #expect(CapRole.of(try app { $0["app"] = Self.solidCraft; $0["provider"] = "robot" }, roles: all) == .none)
    }

    // MARK: The remembered place

    @Test func aTabStoredBeforeTheAppBarOpensItsSegmentUnderApps() {
        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        for part in ["Screen", "Keys", "Special", "Cap"] {
            defaults.set(part, forKey: "ui.enterpriseTab"); defaults.removeObject(forKey: "ui.appsPage")
            DevicePage(recipe: B.enterprise).migrateRememberedTab(defaults)
            #expect(defaults.string(forKey: "ui.enterpriseTab") == "Apps" && defaults.string(forKey: "ui.appTab.spaceMouseEnterprise") == part.lowercased())
            #expect(defaults.bool(forKey: "ui.appsPage"))
        }
        for tab in ["Device", "Apps", "Tools"] {
            defaults.set(tab, forKey: "ui.enterpriseTab"); defaults.removeObject(forKey: "ui.appTab.spaceMouseEnterprise")
            DevicePage(recipe: B.enterprise).migrateRememberedTab(defaults)
            #expect(defaults.string(forKey: "ui.enterpriseTab") == tab && defaults.object(forKey: "ui.appTab.spaceMouseEnterprise") == nil)
        }
        // The Wireless keeps its Cap tab; an added device's Buttons were its keys in layouts.
        defaults.set("Cap", forKey: "ui.wirelessTab")
        DevicePage(recipe: B.wireless).migrateRememberedTab(defaults)
        #expect(defaults.string(forKey: "ui.wirelessTab") == "Cap")
        defaults.set("Buttons", forKey: "ui.tab.exampleSixKeys")
        DevicePage(recipe: Self.six).migrateRememberedTab(defaults)
        #expect(defaults.string(forKey: "ui.tab.exampleSixKeys") == "Apps" && defaults.string(forKey: "ui.appTab.exampleSixKeys") == "keys")
        // `ui.*` is window state: never a setting, never in a backup.
        if case .notStored = StoredKeys.kind(of: "ui.appTab.spaceMouseEnterprise") {} else { Issue.record("ui.appTab is a stored setting") }
        if case .notStored = StoredKeys.kind(of: "ui.appsPage") {} else { Issue.record("ui.appsPage is a stored setting") }
    }

    // MARK: The cap per app

    @Test func anAppsCapFallsBackToTheDeviceThenTheDefault() {
        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        // Nothing stored: the built-in defaults, for every device and app.
        for device in [DeviceKind.spaceMouseEnterprise, .spaceMouseWireless, Self.sixKind] {
            // SolidCraft alone starts at its own default (see `solidCraftStartsAtOneAndAHalfUntilASpeedIsStored`).
            #expect(settings.capSpeed(of: device, app: Self.solidCraft) == CapSettings.solidCraftDefaultSpeed)
            #expect(settings.cap(of: device).speed == 1 && settings.capSpeed(of: device, app: Self.xcode) == 1)
        }
        // The device's own values (Any Application) are every app's.
        settings.bridgeSpeed = 2; settings.scrollInverted = true; settings.wirelessBridgeSpeed = 0.5
        settings.setCap(CapSettings(speed: 3, reverseScroll: false), of: Self.sixKind)
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: Self.solidCraft) == 2 && settings.cap(of: .spaceMouseEnterprise, app: Self.claude).reverseScroll)
        #expect(settings.capSpeed(of: .spaceMouseWireless, app: Self.solidCraft) == 0.5 && settings.capSpeed(of: Self.sixKind, app: Self.solidCraft) == 3)
        #expect(!settings.cap(of: Self.sixKind, app: Self.claude).reverseScroll)
        // An app's own values win, on its device only; the others follow the device.
        settings.setAppCap(AppCap(speed: 1.5), of: .spaceMouseEnterprise, app: Self.solidCraft)
        settings.setAppCap(AppCap(reverseScroll: false), of: .spaceMouseEnterprise, app: Self.claude)
        settings.setAppCap(AppCap(speed: 9), of: Self.sixKind, app: Self.solidCraft)                         // clamped
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: Self.solidCraft) == 1.5 && settings.capSpeed(of: .spaceMouseEnterprise, app: Self.xcode) == 2)
        #expect(!settings.cap(of: .spaceMouseEnterprise, app: Self.claude).reverseScroll && settings.cap(of: .spaceMouseEnterprise, app: Self.xcode).reverseScroll)
        #expect(settings.capSpeed(of: .spaceMouseWireless, app: Self.solidCraft) == 0.5 && settings.capSpeed(of: Self.sixKind, app: Self.solidCraft) == 4)
        #expect(settings.appCaps(of: .spaceMouseEnterprise) == [Self.solidCraft: AppCap(speed: 1.5), Self.claude: AppCap(reverseScroll: false)])
        // A change of the device's value reaches every app without its own.
        settings.bridgeSpeed = 0.25
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: Self.xcode) == 0.25 && settings.capSpeed(of: .spaceMouseEnterprise, app: Self.solidCraft) == 1.5)
        // "Use Any Application's": the app's keys go, the app follows the device again.
        settings.setAppCap(AppCap(), of: .spaceMouseEnterprise, app: Self.solidCraft)
        #expect(defaults.object(forKey: "device.spaceMouseEnterprise.app.io.tangencylabs.solidcraft.capSpeed") == nil)
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: Self.solidCraft) == 0.25 && settings.appCaps(of: .spaceMouseEnterprise).keys.sorted() == [Self.claude])
    }

    /// SolidCraft out of the box (2026-12-20): 1.5× on every SpaceMouse while nothing is stored; stream apps keep 1×;
    /// a stored device value or SolidCraft's own wins.
    @Test func solidCraftStartsAtOneAndAHalfUntilASpeedIsStored() {
        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        let devices = [DeviceKind.spaceMouseEnterprise, .spaceMouseWireless, Self.sixKind]
        for device in devices {
            #expect(settings.capSpeed(of: device, app: Self.solidCraft) == 1.5 && settings.capSpeed(of: device, app: Self.xcode) == 1)
            #expect(settings.cap(of: device).speed == 1 && !settings.hasOwnCapSpeed(of: device))
            // Nothing is written by reading, and the stored list stays empty; the list in effect carries SolidCraft's 1.5×.
            #expect(settings.appCaps(of: device).isEmpty && settings.appCapsInEffect(of: device) == [Self.solidCraft: AppCap(speed: 1.5)])
        }
        // An added device's cap source, made as `AddedDeviceSession.reloadSettings` makes it: SolidCraft 1.5×, others 1×.
        let source = CapSource(device: Self.six.settingsKey, settings: settings.cap(of: Self.sixKind), apps: settings.appCapsInEffect(of: Self.sixKind))
        #expect(source.settings(forApp: Self.solidCraft).speed == 1.5 && source.settings(forApp: Self.xcode).speed == 1)
        #expect(source.settings(forApp: Self.solidCraft).reverseScroll == source.settings.reverseScroll)
        // A stored device value wins, also one of 1×.
        settings.bridgeSpeed = 1; settings.wirelessBridgeSpeed = 2
        defaults.set(0.5, forKey: "device.\(Self.six.settingsKey).bridgeSpeed")
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: Self.solidCraft) == 1 && settings.capSpeed(of: .spaceMouseWireless, app: Self.solidCraft) == 2)
        #expect(settings.capSpeed(of: Self.sixKind, app: Self.solidCraft) == 0.5 && settings.appCapsInEffect(of: Self.sixKind).isEmpty)
        // SolidCraft's own value wins over both.
        for device in devices { settings.setAppCap(AppCap(speed: 3), of: device, app: Self.solidCraft) }
        for device in devices { #expect(settings.capSpeed(of: device, app: Self.solidCraft) == 3) }
        // "Use Any Application's" with no device value stored: back to 1.5×.
        defaults.removeObject(forKey: "bridgeSpeed")
        settings.setAppCap(AppCap(), of: .spaceMouseEnterprise, app: Self.solidCraft)
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: Self.solidCraft) == 1.5)
        // The settings model shows what is in use: 1.5× for SolidCraft, nothing of its own, 1× for Any Application.
        let (fresh, freshName) = StoredKeysTests.freshDefaults()
        defer { fresh.removePersistentDomain(forName: freshName) }
        let store = SettingsStore(defaults: fresh, registry: Recipes.registry(), linked: false, strings: Strings(systemLanguages: ["en"]))
        for device in devices {
            #expect(store.settings.cap(of: device, app: Self.solidCraft).speed == 1.5 && store.cap(of: device).speed == 1)
            #expect(store.appCap(Self.solidCraft, of: device) == AppCap())
        }
    }

    @Test func theCapSourceOfAnAddedDeviceTakesTheAppsValues() {
        let source = CapSource(device: "exampleSixKeys", settings: CapSettings(speed: 2, reverseScroll: true),
                               apps: [Self.solidCraft: AppCap(speed: 0.5), Self.claude: AppCap(reverseScroll: false)])
        #expect(source.settings(forApp: Self.solidCraft).speed == 0.5 && source.settings(forApp: Self.solidCraft).reverseScroll)
        #expect(!source.settings(forApp: Self.claude).reverseScroll && source.settings(forApp: Self.claude).speed == 2)
        #expect(source.settings(forApp: Self.xcode) == source.settings && source.settings(forApp: nil) == source.settings)
    }

    @Test func theScrollDirectionIsTheScrollingAppsThenTheDevices() {
        let env = SpecialActionControllerTests.Env(), (c, _) = SpecialActionControllerTests().make(env)
        c.frontmostChanged(bundleID: Self.claude, pid: 9)
        #expect(c.capApp == Self.claude && !c.reverseScroll(source: nil))
        c.setScrollInverted(true)
        #expect(c.reverseScroll(source: nil))
        c.capApps = [Self.claude: AppCap(reverseScroll: false)]
        #expect(!c.reverseScroll(source: nil))
        // An added device's cap: its own values, then the app's on that device.
        let added = CapSource(device: "exampleSixKeys", settings: CapSettings(reverseScroll: true), apps: [Self.claude: AppCap(reverseScroll: false)])
        #expect(!c.reverseScroll(source: added))
        #expect(c.reverseScroll(source: CapSource(device: "exampleSixKeys", settings: CapSettings(reverseScroll: true))))
    }

    @Test func theOverallSpeedScalesTheStreamAndKeepsItsRange() {
        var table = StreamAxes.defaults
        table.settings[.x] = StreamAxisSetting(source: .x, speed: 2)
        let report = [350, 0, 0, 0, 0, -175]
        let plain = table.deflections(report: report)
        #expect(table.deflections(report: report, overall: 1) == plain)                       // 1×: exactly as before
        #expect(table.deflections(report: report, overall: 0.5).map { ($0 * 1000).rounded() } == plain.map { ($0 * 500).rounded() })
        #expect(table.deflections(report: report, overall: 4).allSatisfy { abs($0) <= 4 })   // never past the protocol's −4…4
        #expect(table.deflections(report: report, overall: .nan) == plain)
    }

    // MARK: Special actions per app

    @Test func anAppTurnsAPairOffAndAddsItsOwn() {
        var pairs = DevicePairs(recipe: B.enterprise)
        pairs.set(.media(.mute), for: KeyPair("alt", "v2"))
        pairs.setApp(.nothing, for: KeyPair("fit", "lock"), app: Self.solidCraft)
        pairs.setApp(.keystroke("r", .frontApp), for: KeyPair("shift", "fit"), app: Self.solidCraft)
        pairs.setApp(.media(.next), for: KeyPair("enter", "esc"), app: Self.solidCraft)                  // Enter can't be held: ignored
        let solid = pairs.effective(for: Self.solidCraft)
        #expect(solid[KeyPair("fit", "lock")] == nil && solid[KeyPair("shift", "fit")] == .keystroke("r", .frontApp))
        #expect(solid[KeyPair("shift", "lock")] == .system(.lockMac) && solid[KeyPair("alt", "v2")] == .media(.mute) && solid.count == 3)
        #expect(pairs.effective(for: Self.xcode) == pairs.actions && pairs.effective(for: nil) == pairs.actions)
        // Any Application's pairs in the recipe's key order (on, or off here), then the app's own.
        #expect(pairs.appRows(Self.solidCraft).map(\.source) == [.fromAny, .fromAny, .offHere, .onlyHere])
        #expect(pairs.appRows(Self.solidCraft).map(\.pair) == [KeyPair("shift", "lock"), KeyPair("alt", "v2"), KeyPair("fit", "lock"), KeyPair("shift", "fit")])
        #expect(pairs.appActions(Self.solidCraft).count == 2 && pairs.appsWithOwn == [Self.solidCraft])
        // Back to Any Application's, one pair or all.
        var back = pairs
        back.setApp(nil, for: KeyPair("fit", "lock"), app: Self.solidCraft)
        #expect(back.effective(for: Self.solidCraft)[KeyPair("fit", "lock")] == .system(.lockMac))
        back.resetApp(Self.solidCraft)
        #expect(back.effective(for: Self.solidCraft) == back.actions && back.appsWithOwn.isEmpty)
    }

    @Test func anAppsPairsAreStoredBesideTheDevicesAndReadBack() {
        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var pairs = DevicePairs(recipe: B.enterprise)
        pairs.setApp(.nothing, for: KeyPair("fit", "lock"), app: Self.solidCraft)
        pairs.setApp(.media(.mute), for: KeyPair("ctrl", "esc"), app: Self.xcode)
        pairs.save(to: defaults)
        let stored = Set(defaults.persistentDomain(forName: name)!.keys)
        #expect(stored == ["special.spaceMouseEnterprise.pair.fit.lock.app.io.tangencylabs.solidcraft",
                           "special.spaceMouseEnterprise.pair.ctrl.esc.app.com.apple.dt.Xcode"])
        #expect(DevicePairs.load(from: defaults, recipe: B.enterprise) == pairs)
        // Own mode's reader (by key name) and the older reader of Any Application's pairs agree: the app keys are not its.
        #expect(SpecialActions.load(from: defaults, device: "spaceMouseEnterprise") == SpecialActions())
        let apps = DevicePairs.loadApps(from: defaults, device: "spaceMouseEnterprise") { SpecialPair(text: $0.text)?.isValid == true }
        #expect(apps == [Self.solidCraft: [KeyPair("fit", "lock"): .nothing], Self.xcode: [KeyPair("ctrl", "esc"): .media(.mute)]])
        // Taking one back removes its key.
        pairs.setApp(nil, for: KeyPair("ctrl", "esc"), app: Self.xcode)
        pairs.save(to: defaults)
        #expect(Set(defaults.persistentDomain(forName: name)!.keys) == ["special.spaceMouseEnterprise.pair.fit.lock.app.io.tangencylabs.solidcraft"])
        // An added device keeps them under its own name.
        var sixPairs = DevicePairs(recipe: Self.six)
        sixPairs.setApp(.nothing, for: KeyPair("key1", "key2"), app: Self.xcode)
        sixPairs.save(to: defaults)
        #expect(defaults.string(forKey: "device.exampleSixKeys.pair.key1.key2.app.com.apple.dt.Xcode") == "none")
        #expect(DevicePairs.load(from: defaults, recipe: Self.six).effective(for: Self.xcode).isEmpty)
    }

    @Test func ownModeRunsThePairsOfTheAppThatHasTheKeys() {
        let env = SpecialActionControllerTests.Env(), test = SpecialActionControllerTests(), (c, bridge) = test.make(env)
        c.appPairs = [Self.solidCraft: [KeyPair("fit", "lock"): .nothing, KeyPair("ctrl", "esc"): .system(.sleepDisplay)]]
        // SolidCraft in front: Fit + Lock is off there (Fit fits at once), Ctrl + Esc is its own.
        test.hold(c, .fit, newest: 2)
        #expect(bridge.views == ["fit"])
        test.hold(c, .fit, .lock, newest: 27); test.hold(c, .fit); test.hold(c)
        #expect(env.system.isEmpty && env.locks == 1)
        test.hold(c, .ctrl, newest: 26); test.hold(c, .ctrl, .esc, newest: 23); test.hold(c, .ctrl); test.hold(c)
        #expect(env.system == [.sleepDisplay])
        // Another app in front: Any Application's pairs.
        c.frontmostChanged(bundleID: Self.xcode, pid: 8)
        test.hold(c, .fit, newest: 2); test.hold(c, .fit, .lock, newest: 27); test.hold(c, .fit); test.hold(c)
        #expect(env.system == [.sleepDisplay, .lockMac])
        // Locked into Claude with Xcode in front: the device works for Claude, and so do Claude's pairs. (SolidCraft keeps
        // the Lock key for its rotation lock, so the lock goes into Claude here.)
        c.appPairs[Self.claude] = [KeyPair("fit", "lock"): .nothing]
        c.frontmostChanged(bundleID: Self.claude, pid: 9)
        #expect(c.toggleLock())
        c.frontmostChanged(bundleID: Self.xcode, pid: 8)
        #expect(c.activeApp == Self.claude && c.effectivePairs[KeyPair("fit", "lock")] == nil)
        _ = c.toggleLock()
        #expect(c.activeApp == Self.xcode && c.effectivePairs[KeyPair("fit", "lock")] == .system(.lockMac))
        // A layer over all apps (a V key) changes the screen, not whose pairs run.
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7)
        let before = c.effectivePairs
        for key in ["V1", "V2"] { c.pressScreenKey(key) }
        #expect(c.activeApp == Self.solidCraft && c.effectivePairs == before && before[KeyPair("ctrl", "esc")] == .system(.sleepDisplay))
    }

    @Test func anAddedDeviceRunsThePairsOfTheAppInFront() throws {
        let env = AddedDevicesTests.Env([try DeviceFixture.read(DeviceFixture.base)])
        var pairs = DevicePairs.load(from: env.defaults, recipe: Self.six)
        pairs.setApp(.nothing, for: KeyPair("key1", "key2"), app: Self.xcode)
        pairs.save(to: env.defaults)
        env.inputs.present = [MadeUp.interface()]
        env.driver.start()
        env.driver.sync()
        // SolidCraft in front: key 1 + key 2 mutes (the recipe's pair).
        env.inputs.report([2, 0b1]); env.inputs.report([2, 0b11]); env.inputs.report([2, 0])
        #expect(env.media == [.mute])
        // Xcode in front: the pair is off there, so key 1 is no first key and acts at once.
        env.controller.frontmostChanged(bundleID: Self.xcode, pid: 8)
        env.inputs.report([2, 0b1])
        #expect(env.sent == ["escape"])
        env.inputs.report([2, 0b11]); env.inputs.report([2, 0])
        #expect(env.media == [.mute])
    }

    // MARK: Stored keys and backups

    @Test func theNewKeysAreStoredKeysOfTheirDevice() throws {
        let keys: [(String, Any, String)] = [
            ("device.spaceMouseEnterprise.app.io.tangencylabs.solidcraft.capSpeed", 1.5, "spaceMouseEnterprise"),
            ("device.spaceMouseWireless.app.io.tangencylabs.solidcraft.capSpeed", 0.5, "spaceMouseWireless"),
            ("device.exampleSixKeys.app.com.anthropic.claudefordesktop.scrollInverted", true, "exampleSixKeys"),
            ("special.spaceMouseEnterprise.pair.fit.lock.app.io.tangencylabs.solidcraft", "none", "spaceMouseEnterprise"),
            ("device.exampleSixKeys.pair.key1.key2.app.com.apple.dt.Xcode", "media:mute", "exampleSixKeys"),
        ]
        for (key, value, device) in keys {
            guard case .ok(_, let group) = StoredKeys.check(key, value) else { Issue.record("\(key) is not a stored key of its type"); continue }
            #expect(group == .device(device), "\(key)")
        }
        // A backup takes them and gives them back as they were; a speed out of range or a pair that can't be is refused.
        let checked = try BackupReviewFixTests.read(Dictionary(uniqueKeysWithValues: keys.map { ($0.0, $0.1) }))
        #expect(checked.backup.settings.count == keys.count, "\(checked.leftOut)")
        #expect(try BackupReviewFixTests.read(["device.spaceMouseEnterprise.app.com.x.capSpeed": 9.0]).backup.settings.isEmpty)
        #expect(try BackupReviewFixTests.read(["special.spaceMouseEnterprise.pair.enter.esc.app.com.x": "none"]).backup.settings.isEmpty)
        // The older keys keep their own forms: an app's pair is never read as Any Application's.
        #expect(StoredKeys.setting(for: "special.spaceMouseEnterprise.pair.fit.lock.app.io.tangencylabs.solidcraft")?.pattern
                == "special.<device>.pair.<first>.<second>.app.<bundle>")
        #expect(StoredKeys.setting(for: "device.exampleSixKeys.scrollInverted")?.pattern == "device.<addedDevice>.scrollInverted")
    }

    // MARK: Existing users

    /// Settings as the app stored them before the app bar (`Tests/Fixtures/app-bar/before.plist`): every
    /// app reads exactly the device's values, the pairs are Any Application's everywhere, and the remembered Cap tab opens
    /// Apps on its segment. No key is added, changed or removed by reading them.
    @Test func settingsFromBeforeTheAppBarReadTheSameEverywhere() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/app-bar/before.plist")
        let stored = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        for (key, value) in stored { defaults.set(value, forKey: key) }
        for (key, value) in stored where !key.hasPrefix("ui.") {
            guard case .ok = StoredKeys.check(key, value) else { Issue.record("\(key) is not a stored key of its type"); continue }
        }
        let settings = AppSettings(defaults: defaults)
        let apps: [String?] = [nil, Self.solidCraft, Self.claude, Self.xcode, "com.example.robotarm"]
        for device in [DeviceKind.spaceMouseEnterprise, .spaceMouseWireless, Self.sixKind] {
            #expect(settings.appCaps(of: device).isEmpty)
            for app in apps { #expect(settings.cap(of: device, app: app) == settings.cap(of: device), "\(device.settingsKey) \(app ?? "any")") }
        }
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: Self.solidCraft) == 2 && settings.cap(of: .spaceMouseEnterprise, app: Self.claude).reverseScroll)
        #expect(settings.capSpeed(of: .spaceMouseWireless, app: Self.solidCraft) == 0.5 && settings.capSpeed(of: Self.sixKind, app: Self.solidCraft) == 3)
        #expect(!settings.cap(of: Self.sixKind, app: Self.claude).reverseScroll)
        // The stream: the axis table alone at 1×; a device at 2× now scales its apps (the decision taken for the owner).
        #expect(settings.capSpeed(of: .spaceMouseEnterprise, app: "com.example.robotarm") == 2)
        for recipe in [B.enterprise, Self.six] {
            let pairs = DevicePairs.load(from: defaults, recipe: recipe)
            #expect(pairs.appsWithOwn.isEmpty)
            for app in apps { #expect(pairs.effective(for: app) == pairs.actions) }
        }
        #expect(DevicePairs.load(from: defaults, recipe: B.enterprise).actions == [KeyPair("shift", "lock"): .system(.lockMac), KeyPair("ctrl", "esc"): .media(.mute)])
        #expect(DevicePairs.loadApps(from: defaults, device: "spaceMouseEnterprise") { _ in true }.isEmpty)
        // Reading changed nothing that is stored.
        let settingsKeys = { Set((defaults.persistentDomain(forName: name) ?? [:]).keys.filter { !$0.hasPrefix("ui.") }) }
        #expect(settingsKeys() == Set(stored.keys.filter { !$0.hasPrefix("ui.") }))
        // The remembered place: the Enterprise's Cap opens Apps on its segment; the Wireless keeps its Cap tab.
        DevicePage(recipe: B.enterprise).migrateRememberedTab(defaults)
        DevicePage(recipe: B.wireless).migrateRememberedTab(defaults)
        DevicePage(recipe: Self.six).migrateRememberedTab(defaults)
        #expect(defaults.string(forKey: "ui.enterpriseTab") == "Apps" && defaults.string(forKey: "ui.appTab.spaceMouseEnterprise") == "cap")
        #expect(defaults.string(forKey: "ui.wirelessTab") == "Cap" && defaults.string(forKey: "ui.appTab.exampleSixKeys") == "keys")
        #expect(defaults.bool(forKey: "ui.appsPage") && defaults.string(forKey: "ui.configure") == Self.solidCraft)
        #expect(settingsKeys() == Set(stored.keys.filter { !$0.hasPrefix("ui.") }))
    }
}
