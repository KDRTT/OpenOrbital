import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// The names under which users' settings are stored in UserDefaults. A renamed key silently resets a setting.
struct StoredKeysTests {
    /// A scratch defaults suite, empty, and its name (to read back only what was written to it).
    static func freshDefaults() -> (UserDefaults, String) {
        let name = "test.storedkeys.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    /// These names are stored on users' Macs: the promise. Update this list only on purpose.
    static let promisedNames: Set<String> = [
        "mode", "scrollInverted", "usageWindow", "setupShown", "ledAttention", "navBridge", "showSessions",
        "bridgeSpeed", "recipes.off", "general.language",
        "device.spaceMouseEnterprise.app.io.tangencylabs.solidcraft.bridgeAxes",
        "device.cadMouseProWireless.smoothScrolling", "device.cadMouseProWireless.style",
        "device.cadMouseProWireless.smoothness", "device.cadMouseProWireless.speed",
        "device.cadMouseProWireless.glide", "device.cadMouseProWireless.momentumLength",
        "device.cadMouseProWireless.acceleration",
        "device.cadMouseProWireless.reverse", "device.cadMouseProWireless.excludedApps",
        "device.cadMouseProWireless.button.middle", "device.cadMouseProWireless.button.thumbBack",
        "device.cadMouseProWireless.button.thumbForward", "device.cadMouseProWireless.button.radial",
        "device.spaceMouseEnterprise.key.esc", "device.spaceMouseEnterprise.key.enter",
        "device.spaceMouseEnterprise.key.tab", "device.spaceMouseEnterprise.key.shift",
        "device.spaceMouseEnterprise.key.ctrl", "device.spaceMouseEnterprise.key.alt",
        "device.spaceMouseEnterprise.key.space", "device.spaceMouseEnterprise.key.menu",
        "device.spaceMouseEnterprise.key.delete", "device.spaceMouseEnterprise.key.roll",
        "device.spaceMouseEnterprise.key.topBottom", "device.spaceMouseEnterprise.key.frontBack",
        "device.spaceMouseEnterprise.key.rightLeft", "device.spaceMouseEnterprise.key.iso",
        "device.spaceMouseEnterprise.key.fit",
        "device.spaceMouseWireless.button.left", "device.spaceMouseWireless.button.right",
        "device.spaceMouseWireless.bridgeAxes", "device.spaceMouseWireless.bridgeSpeed",
        "device.spaceMouseEnterprise.app.com.example.robotarm.streamAxes",
        "layout.spaceMouseEnterprise.any", "layout.spaceMouseEnterprise._screenKeys",
        "layout.spaceMouseEnterprise._pinned",                                    // written since stage 3; listed in B2
        "layout.migrated",                                                       // written since stage 3; listed in B2
        "focus.spaceMouseEnterprise.app.com.anthropic.claudefordesktop.behaviour",
        "focus.spaceMouseEnterprise.app.com.anthropic.claudefordesktop.snap",
        "focus.spaceMouseEnterprise.part.cap", "focus.spaceMouseEnterprise.lock",
        "special.spaceMouseEnterprise.pair.fit.lock", "special.spaceMouseEnterprise.pair.ctrl.esc",
        "blocks.built",
        "settings.formatVersion", "recipes.approved", "recipes.removed",          // stage B2, added on purpose
        "backups.own",                                                           // B11 review, added on purpose
        "assistants.enabled",                                                    // stage E, added on purpose
        "navBridgePort", "stream.approved", "stream.app.com.example.robotarm.background",   // stage F, added on purpose
        "layout.spaceMouseEnterprise.com.example.cad@sketch",                    // stage B contexts, added on purpose
        "device.exampleSixKeys.bridgeSpeed", "device.exampleSixKeys.scrollInverted",   // stage D added devices, on purpose
        "device.exampleSixKeys.pair.key1.key2", "device.exampleSixKeys.pair.key1.key3", "device.exampleSixKeys.bridgeAxes",
        // An app's own bar (2026-12-20), added on purpose: an app's cap and pairs on top of the device's.
        "device.spaceMouseEnterprise.app.io.tangencylabs.solidcraft.capSpeed",
        "device.exampleSixKeys.app.com.anthropic.claudefordesktop.scrollInverted",
        "special.spaceMouseEnterprise.pair.fit.lock.app.io.tangencylabs.solidcraft",
        "device.exampleSixKeys.pair.key1.key3.app.com.apple.dt.Xcode",
    ]

    /// Writes every setting through the real code path, into `defaults`.
    static func writeEverySetting(to defaults: UserDefaults) {
        let settings = AppSettings(defaults: defaults)
        settings.mode = .own
        settings.scrollInverted = true
        settings.usageWindow = .weekly
        settings.setupShown = true
        settings.ledAttention = false
        settings.navBridge = false
        settings.assistantsEnabled = true
        settings.navBridgePort = false                                           // stage F, added on purpose
        settings.approveStream(StreamApproval(codeHash: "ab12", path: "/usr/local/bin/python3", date: Date(timeIntervalSince1970: 0)))
        settings.setStreamBackground(true, app: "com.example.robotarm")
        settings.showSessions = false
        settings.bridgeSpeed = 2
        settings.bridgeAxes = BridgeAxes.defaults
        settings.recipesOff = ["openorbital.music"]                              // stage A4, added on purpose
        settings.language = "nl"                                                 // stage C step 8, added on purpose

        var cadMouse = CadMouseSettings()
        for button in CadMouseButton.allCases { cadMouse.buttons[button] = .nothing }
        settings.cadMouse = cadMouse

        var keys = EnterpriseKeyActions()
        for key in EnterpriseKeyID.allCases where key.isAssignable { keys.actions[key] = .nothing }
        settings.enterpriseKeys = keys

        var wireless = SpaceMouseWirelessSettings()
        for button in WirelessButton.allCases { wireless.buttons[button] = .action(.nothing) }
        settings.spaceMouseWireless = wireless
        settings.wirelessBridgeAxes = BridgeAxes.defaults
        settings.wirelessBridgeSpeed = 2

        FocusSettings(apps: ["com.anthropic.claudefordesktop": AppFocus(behaviour: .onRequest, attentionSnap: true)],
                      parts: [.cap: .app("io.tangencylabs.solidcraft")], lockParts: [.display, .keys])
            .save(to: defaults, device: "spaceMouseEnterprise")

        var special = SpecialActions()
        special.set(nil, for: SpecialPair(.fit, .lock))                          // a default pair off: stored as "none"
        special.set(.media(.mute), for: SpecialPair(.ctrl, .esc))
        special.save(to: defaults, device: "spaceMouseEnterprise")

        BuiltBlockLibrary.save([BuiltBlock(id: "b-test")], to: defaults)          // stage 4b, added on purpose
        ScreenKeys(chosen: ["V3": ""]).save(to: defaults, device: "spaceMouseEnterprise")   // stage A3, added on purpose
        LayoutStore.savePinned([.action(.command("claude.send"), key: 12)], device: "spaceMouseEnterprise", to: defaults)
        LayoutStore.migrateIfNeeded(defaults)

        // Stage B2, added on purpose (nothing uses them yet).
        settings.settingsFormatVersion = 1
        settings.recipesApproved = ["robot.arm": RecipeApprovalRecord(sha256: String(repeating: "a", count: 64),
                                                                     date: Date(timeIntervalSince1970: 0), from: .file)]
        settings.recipesRemoved = ["robot.arm": RemovedRecipeRecord(name: "Robot Arm", module: "robotarm")]
        // B11 review: the record of the app's own automatic backups, written as `AutomaticBackups.write` writes it.
        OwnBackups(defaults: defaults).update {
            $0["2026-12-13 14.05.22 before import.openorbital-backup"] = OwnBackups.Record(
                sha256: String(repeating: "b", count: 64), reason: .beforeImport, sequence: 1, written: Date(timeIntervalSince1970: 0))
        }

        // Stage B contexts, added on purpose: an app's layout for one of its modes, as the settings will make it.
        var layouts = DeviceLayouts(device: "spaceMouseEnterprise")
        layouts.addContext("sketch", forApp: "com.example.cad")
        for layout in layouts.contextLayouts { LayoutStore.save(layout, to: defaults) }

        // Stage D, added on purpose: an added device's cap and pairs (one of its recipe's off, one of the user's).
        let six = try! DeviceFixture.read(DeviceFixture.base).device!
        var axes = BridgeAxes.defaults
        axes.settings[.zoom] = BridgeAxisSetting(source: .x)
        settings.setCap(CapSettings(axes: axes, speed: 2, reverseScroll: false), of: DeviceKind(settingsKey: six.settingsKey))
        var pairs = DevicePairs(recipe: six)
        pairs.set(nil, for: KeyPair("key1", "key2")); pairs.set(.media(.next), for: KeyPair("key1", "key3"))
        pairs.save(to: defaults)
        // Stage F, added on purpose: an app's axis table for the motion stream.
        StreamAxes.defaults.save(to: defaults, kind: .spaceMouseEnterprise, app: "com.example.robotarm")
        // An app's own bar (2026-12-20), added on purpose: an app's own cap speed and scroll direction, an Any Application
        // pair off in one app, and an added device's pair of one app.
        settings.setAppCap(AppCap(speed: 1.5), of: .spaceMouseEnterprise, app: "io.tangencylabs.solidcraft")
        settings.setAppCap(AppCap(reverseScroll: true), of: DeviceKind(settingsKey: six.settingsKey), app: "com.anthropic.claudefordesktop")
        var enterprisePairs = DevicePairs(recipe: BuiltInDevices.enterprise)
        enterprisePairs.set(nil, for: KeyPair("fit", "lock")); enterprisePairs.set(.media(.mute), for: KeyPair("ctrl", "esc"))
        enterprisePairs.setApp(.nothing, for: KeyPair("fit", "lock"), app: "io.tangencylabs.solidcraft")
        enterprisePairs.save(to: defaults)
        pairs.setApp(.media(.mute), for: KeyPair("key1", "key3"), app: "com.apple.dt.Xcode")
        pairs.save(to: defaults)
    }

    @Test func storedSettingsKeysNeverChange() {
        let (defaults, name) = Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        Self.writeEverySetting(to: defaults)
        let written = Set(defaults.persistentDomain(forName: name)?.keys.map { $0 } ?? [])
        #expect(written == Self.promisedNames)

        // The table in code knows every promised name, under the same name; `setupShown` as a key that is not a setting.
        for key in Self.promisedNames {
            switch StoredKeys.kind(of: key) {
            case .setting(let entry, _): #expect(entry.matches(key), "\(key)")
            case .notStored(let entry): #expect(key == "setupShown" && entry.pattern == "setupShown", "\(key)")
            case .unknown: Issue.record("StoredKeys does not know the stored key \(key)")
            }
        }
        // And the other way: every entry of the table is promised here, by at least one name.
        for entry in StoredKeys.all {
            #expect(Self.promisedNames.contains { entry.matches($0) }, "\(entry.pattern) is in StoredKeys but in no promised name")
        }
    }

    @Test func storedKeyPatternsNeverChange() {
        // The table's patterns and types, written out: a renamed or retyped entry fails here.
        let table = StoredKeys.all.map { "\($0.pattern) \($0.type.rawValue)" }
        #expect(table == [
            "mode string", "scrollInverted bool", "usageWindow string", "ledAttention bool", "showSessions bool",
            "navBridge bool", "bridgeSpeed double", "general.language string", "recipes.off stringList", "recipes.removed dictionary",
            "layout.migrated integer", "settings.formatVersion integer", "backups.own dictionary",
            "assistants.enabled bool",                                            // stage E, added on purpose
            "navBridgePort bool", "stream.approved dictionary", "stream.app.<bundle>.background bool",   // stage F, added on purpose
            "recipes.approved dictionary", "blocks.built json",
            "device.cadMouseProWireless.smoothScrolling bool", "device.cadMouseProWireless.style string",
            "device.cadMouseProWireless.smoothness double", "device.cadMouseProWireless.speed double",
            "device.cadMouseProWireless.glide bool", "device.cadMouseProWireless.momentumLength double",
            "device.cadMouseProWireless.acceleration double", "device.cadMouseProWireless.reverse bool",
            "device.cadMouseProWireless.excludedApps stringList", "device.cadMouseProWireless.button.<cadButton> string",
            "device.spaceMouseEnterprise.key.<sideKey> string", "device.spaceMouseWireless.button.<wirelessButton> string",
            "device.spaceMouseWireless.bridgeSpeed double", "device.<device>.bridgeAxes json",
            "device.<device>.app.<bundle>.bridgeAxes json",
            "device.<device>.app.<bundle>.streamAxes json",                      // stage F, added on purpose
            "layout.<device>.<layout> json", "layout.<device>._pinned json",
            "layout.<device>._screenKeys json", "focus.<device>.app.<bundle>.behaviour string",
            "focus.<device>.app.<bundle>.snap bool", "focus.<device>.part.<part> string", "focus.<device>.lock stringList",
            "special.<device>.pair.<first>.<second> string",
            "layout.<device>.<layout>@<context> json",                           // stage B contexts, added on purpose
            "device.<addedDevice>.bridgeSpeed double", "device.<addedDevice>.scrollInverted bool",   // stage D, added on purpose
            "device.<addedDevice>.pair.<heldKey>.<pressedKey> string",
            "device.<device>.app.<bundle>.capSpeed double", "device.<device>.app.<bundle>.scrollInverted bool",   // app bar, on purpose
            "special.<device>.pair.<first>.<second>.app.<bundle> string",
            "device.<addedDevice>.pair.<heldKey>.<pressedKey>.app.<bundle> string",
        ])
        #expect(StoredKeys.notStored.map(\.pattern) == ["status.*", "ui.*", "setupShown", "debugKeys", "NS*"])
        // Every pattern's placeholders are known, and every entry says what it means.
        for entry in StoredKeys.all {
            #expect(!entry.meaning.isEmpty, "\(entry.pattern)")
            for case .placeholder(let name) in entry.parts { #expect(StoredKeys.placeholders[name] != nil, "\(entry.pattern): <\(name)>") }
        }
    }

    @Test func everyReleasedKeyHasATypeAndItsValueHasIt() {
        let (defaults, name) = Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        Self.writeEverySetting(to: defaults)
        for (key, value) in defaults.persistentDomain(forName: name) ?? [:] {
            switch StoredKeys.check(key, value) {
            case .ok(let entry, _): #expect(StoredValueType.allCases.contains(entry.type))
            case .wrongType(let entry, let found): Issue.record("\(key): the code writes \(found), the table says \(entry.type)")
            case .notStored: #expect(key == "setupShown")
            case .unknown: Issue.record("\(key) is unknown")
            }
        }
        // No name matches two entries.
        for key in Self.promisedNames { #expect(StoredKeys.all.filter { $0.matches(key) }.count <= 1, "\(key)") }
    }

    @Test func aValueOfTheWrongTypeIsReported() {
        func wrong(_ key: String, _ value: Any) -> Bool {
            if case .wrongType = StoredKeys.check(key, value) { return true } else { return false }
        }
        func ok(_ key: String, _ value: Any) -> Bool {
            if case .ok = StoredKeys.check(key, value) { return true } else { return false }
        }
        #expect(wrong("mode", true) && ok("mode", "own"))
        #expect(wrong("scrollInverted", 1) && wrong("scrollInverted", "true") && ok("scrollInverted", true))
        #expect(wrong("bridgeSpeed", "fast") && wrong("bridgeSpeed", true) && ok("bridgeSpeed", 2.5) && ok("bridgeSpeed", 2))
        #expect(wrong("layout.migrated", 1.5) && wrong("layout.migrated", false) && ok("layout.migrated", 1))
        #expect(wrong("recipes.off", ["a", 1] as [Any]) && wrong("recipes.off", "a") && ok("recipes.off", ["a"]))
        #expect(wrong("blocks.built", Data("not json".utf8)) && wrong("blocks.built", "[]") && ok("blocks.built", Data("[]".utf8)))
        #expect(wrong("layout.spaceMouseEnterprise.any", ["id": "any"]) && ok("layout.spaceMouseEnterprise.any", Data("{}".utf8)))
        #expect(wrong("recipes.approved", ["a", "b"]) && ok("recipes.approved", ["x": ["sha256": "0"]]))
        #expect(wrong("focus.spaceMouseEnterprise.lock", "display") && ok("focus.spaceMouseEnterprise.lock", ["display"]))
        if case .wrongType(_, let found) = StoredKeys.check("mode", 3) { #expect(found == "integer") }
        else { Issue.record("mode = 3 was accepted") }
    }

    @MainActor @Test func statusAndUIKeysAreNotStoredKeys() {
        let status = [SettingsLink.connectedDevicesKey, SettingsLink.radialAvailableKey, SettingsLink.runningModeKey,
                      SettingsLink.lastErrorKey, SettingsLink.appRunningKey, SettingsLink.transportsKey,
                      SettingsLink.accessibilityKey, SettingsLink.smartScrollingKey, SettingsLink.driverInstalledKey,
                      SettingsLink.profileAddedKey, SettingsLink.batteryKey, SettingsLink.batteryDateKey,
                      SettingsLink.firmwareKey, SettingsLink.wirelessBatteryKey, SettingsLink.wirelessBatteryDateKey,
                      SettingsLink.bridgeStateKey, SettingsLink.addedDevicesKey, SettingsLink.addedBatteriesKey, SettingsLink.addedBatteryDatesKey]
        let ui = [DeviceSettingsView.deviceKey, DeviceSettingsView.tabKey("cadMouseProWireless"), DeviceSettingsView.tabKey("spaceMouseEnterprise"),
                  DeviceSettingsView.tabKey("spaceMouseWireless"), DeviceSettingsView.tabKey("exampleSixKeys"), DeviceSettingsView.configureKey, SettingsStore.recentIconsKey]
        for key in status + ui + [AppSettings.setupShownKey, "debugKeys", "NSWindow Frame Settings",
                                  "NSStatusItem Preferred Position Item-0", "NSNavLastRootDirectory"] {
            guard case .notStored(let entry) = StoredKeys.kind(of: key) else { Issue.record("\(key) is not listed as not stored"); continue }
            #expect(!entry.reason.isEmpty)
            #expect(StoredKeys.setting(for: key) == nil, "\(key)")
        }
        #expect(status.allSatisfy { $0.hasPrefix("status.") } && ui.allSatisfy { $0.hasPrefix("ui.") })
        // A key nobody knows is neither.
        guard case .unknown = StoredKeys.kind(of: "someOtherApp.setting") else { Issue.record("unknown key classified"); return }
    }

    @Test func patternKeysMatchWhatTheCodeWrites() {
        let (defaults, name) = Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let device = "spaceMouseEnterprise", odd = "com.example.my-app_2.Beta"
        // Layouts: Any Application, an app's (its bundle id), a layer, the pinned blocks, the V keys.
        for id in ["any", odd, "music", "solidcraft"] { LayoutStore.save(Layout(id: id, name: id, device: device), to: defaults) }
        LayoutStore.savePinned([.action(.command("claude.send"), key: 12)], device: device, to: defaults)
        ScreenKeys(chosen: ["V1": "music"]).save(to: defaults, device: device)
        // Focus for an app with dots, hyphens and underscores in its bundle id; every part; the Lock key.
        FocusSettings(apps: [odd: AppFocus(behaviour: .onRequest, attentionSnap: true)],
                      parts: Dictionary(uniqueKeysWithValues: FocusPart.allCases.map { ($0, PartFocus.app(odd)) }), lockParts: [.cap])
            .save(to: defaults, device: device)
        // Every valid special pair.
        var special = SpecialActions(pairs: [:])
        for first in EnterpriseKeyID.allCases { for second in EnterpriseKeyID.allCases { special.set(.media(.mute), for: SpecialPair(first, second)) } }
        special.save(to: defaults, device: device)
        BridgeAxes.defaults.save(to: defaults, kind: .spaceMouseWireless, app: odd)
        BridgeAxes.defaults.save(to: defaults, kind: .unknown3Dconnexion(productID: 0xC6AB))

        let expected: [(prefix: String, pattern: String)] = [
            ("layout.\(device)._pinned", "layout.<device>._pinned"), ("layout.\(device)._screenKeys", "layout.<device>._screenKeys"),
            ("layout.", "layout.<device>.<layout>"), ("focus.\(device).app.", "focus.<device>.app.<bundle>."),
            ("focus.\(device).part.", "focus.<device>.part.<part>"), ("focus.\(device).lock", "focus.<device>.lock"),
            ("special.", "special.<device>.pair.<first>.<second>"),
            ("device.spaceMouseWireless.app.", "device.<device>.app.<bundle>.bridgeAxes"),
            ("device.3dconnexion-c6ab.bridgeAxes", "device.<device>.bridgeAxes"),
        ]
        let written = defaults.persistentDomain(forName: name) ?? [:]
        #expect(written.count == 4 + 2 + 2 + FocusPart.allCases.count + 1 + special.pairs.count + 2)
        for (key, value) in written {
            guard case .ok(let entry, let group) = StoredKeys.check(key, value) else { Issue.record("\(key) is not a stored key"); continue }
            let want = expected.first { key.hasPrefix($0.prefix) }!.pattern
            #expect(entry.pattern.hasPrefix(want), "\(key) matched \(entry.pattern)")
            #expect(group == .device(key.hasPrefix("device.") ? key.split(separator: ".")[1].description : device), "\(key)")
        }
        // Forms the code never writes are not stored keys.
        for key in ["layout.spaceMouseEnterprise._other", "layout.spaceMouseEnterprise.", "layout.Space.any", "focus.spaceMouseEnterprise.app..snap",
                    "focus.spaceMouseEnterprise.part.screen", "special.spaceMouseEnterprise.pair.fit", "special.spaceMouseEnterprise.pair.fit.nope",
                    "device.spaceMouseEnterprise.key.display1", "device.spaceMouseEnterprise.key.lock", "device.cadMouseProWireless.button.left",
                    "device.3dconnexion-C6AB.bridgeAxes", "device.3dconnexion-c6ab.bridgeSpeed", "device.spaceMouseEnterprise.bridgeSpeed",
                    "device.cadMouseProWireless.pair.middle.radial", "device.exampleSixKeys.pair.key1", "device.exampleSixKeys.pair.key1.2",
                    "device.other.scrollInverted", "device.my.device.bridgeAxes", "mode.x", "blocks.built.1"] {
            #expect(StoredKeys.setting(for: key) == nil, "\(key)")
        }
    }

    @Test func eachKeyIsInItsBackupGroup() {
        func group(_ key: String) -> BackupGroup? {
            if case .setting(_, let group) = StoredKeys.kind(of: key) { group } else { nil }
        }
        #expect(group("mode") == .general && group("recipes.off") == .general && group("recipes.removed") == .general)
        #expect(group("layout.migrated") == .general && group("settings.formatVersion") == .general)
        #expect(group("recipes.approved") == .recipes && group("blocks.built") == .blocks)
        #expect(group("device.cadMouseProWireless.speed") == .device("cadMouseProWireless"))
        #expect(group("layout.spaceMouseEnterprise.com.apple.Safari") == .device("spaceMouseEnterprise"))
        #expect(group("focus.spaceMouseWireless.lock") == .device("spaceMouseWireless"))
        #expect(group("special.spaceMouseEnterprise.pair.shift.lock") == .device("spaceMouseEnterprise"))
        #expect(group("setupShown") == nil && group("status.navBridge") == nil)
    }

    @Test func theStageBKeysReadAndWrite() {
        let (defaults, name) = Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        // Absent: format 1, no approvals, no tombstones; and nothing is written by reading.
        #expect(settings.settingsFormatVersion == 1 && settings.recipesApproved.isEmpty && settings.recipesRemoved.isEmpty)
        #expect(defaults.persistentDomain(forName: name)?.isEmpty ?? true)

        settings.settingsFormatVersion = 2
        #expect(settings.settingsFormatVersion == 2)
        defaults.set("2", forKey: AppSettings.formatVersionKey)
        #expect(settings.settingsFormatVersion == 1)                              // not a whole number: read as absent

        let approval = RecipeApprovalRecord(sha256: String(repeating: "0123456789abcdef", count: 4), date: Date(timeIntervalSince1970: 7), from: .assistant)
        settings.recipesApproved = ["robot.arm": approval]
        #expect(settings.recipesApproved == ["robot.arm": approval])
        settings.recipesRemoved = ["robot.arm": RemovedRecipeRecord(name: "Robot Arm", module: "robotarm")]
        #expect(settings.recipesRemoved["robot.arm"]?.module == "robotarm")

        // A broken entry costs only itself.
        var raw = defaults.dictionary(forKey: AppSettings.recipesApprovedKey)!
        raw["bad.hash"] = ["sha256": "ABC", "date": Date(), "from": "file"]
        raw["bad.from"] = ["sha256": String(repeating: "a", count: 64), "date": Date(), "from": "mail"]
        defaults.set(raw, forKey: AppSettings.recipesApprovedKey)
        #expect(settings.recipesApproved == ["robot.arm": approval])

        settings.recipesApproved = [:]; settings.recipesRemoved = [:]
        #expect(defaults.object(forKey: AppSettings.recipesApprovedKey) == nil && defaults.object(forKey: AppSettings.recipesRemovedKey) == nil)
    }

    @MainActor @Test func storedKeyConstantsNeverChange() {
        // The same promise for the names the code refers to directly.
        #expect(AppSettings.modeKey == "mode")
        #expect(AppSettings.scrollInvertedKey == "scrollInverted")
        #expect(AppSettings.usageWindowKey == "usageWindow")
        #expect(AppSettings.setupShownKey == "setupShown")
        #expect(AppSettings.ledAttentionKey == "ledAttention")
        #expect(AppSettings.showSessionsKey == "showSessions")
        #expect(AppSettings.navBridgeKey == "navBridge")
        #expect(AppSettings.recipesOffKey == "recipes.off")
        #expect(AppSettings.formatVersionKey == "settings.formatVersion")         // stage B2, added on purpose
        #expect(AppSettings.recipesApprovedKey == "recipes.approved")              // stage B2, added on purpose
        #expect(AppSettings.recipesRemovedKey == "recipes.removed")                // stage B2, added on purpose
        #expect(RecipeApprovalRecord.Source.allCases.map(\.rawValue) == ["file", "folder", "backup", "assistant"])
        #expect(LayoutStore.migratedKey == "layout.migrated")
        #expect(StandaloneController.invertKey == "scrollInverted")
        #expect(DeviceKind.spaceMouseEnterprise.settingsKey == "spaceMouseEnterprise")
        #expect(DeviceKind.cadMouseProWireless.settingsKey == "cadMouseProWireless")
        #expect(DeviceKind.spaceMouseWireless.settingsKey == "spaceMouseWireless")
        #expect(DeviceKind.unknown3Dconnexion(productID: 0xC6AB).settingsKey == "3dconnexion-c6ab")
        #expect(DeviceKind.other.settingsKey == "other")
        #expect(FocusSettings.prefix == "focus.")
        #expect(FocusPart.allCases.map(\.rawValue) == ["display", "keys", "cap", "buttons", "wheel"])
        #expect(FocusBehaviour.allCases.map(\.rawValue) == ["magnetic", "request"])
        #expect(PartFocus.follow.text == "follow")
        #expect(SpecialActions.prefix == "special.")
        #expect(SystemAction.allCases.map(\.rawValue) == ["lockMac", "sleepDisplay", "handBack"])
        // Stage 4b: built blocks, in the library and inside layouts and exported files.
        #expect(BuiltBlockLibrary.key == "blocks.built")
        #expect(Block.builtKind == "built")
        #expect(LineWeight.allCases.map(\.rawValue) == ["thin", "regular", "bold"])
        #expect(TextSize.allCases.map(\.rawValue) == ["small", "medium", "large"])
        #expect(TextPlace.allCases.map(\.rawValue) == ["below", "beside", "textOnly"])
        #expect(PressedLook.allCases.map(\.rawValue) == ["fill", "outline", "none"])
        #expect(ActiveWhen.allCases.map(\.rawValue) == ["never", "appInFront", "musicPlaying"])
        #expect([BlockIcon.none, .line("hammer"), .letters("Ab")].map(\.text) == ["none", "line:hammer", "letters:Ab"])
    }

    @Test func defaultKeysAndButtonsAreNotStored() {
        // Saving the defaults removes the keys, so the list above is all that is ever written.
        let (defaults, name) = Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.spaceMouseWireless = SpaceMouseWirelessSettings()
        settings.enterpriseKeys = EnterpriseKeyActions()
        FocusSettings().save(to: defaults, device: "spaceMouseEnterprise")
        SpecialActions().save(to: defaults, device: "spaceMouseEnterprise")
        BuiltBlockLibrary.save([], to: defaults)
        settings.recipesApproved = [:]
        settings.recipesRemoved = [:]
        #expect(defaults.persistentDomain(forName: name)?.keys.isEmpty ?? true)
    }
}

/// Every key the app writes to its defaults domain is in `StoredKeys` (a setting) or in `StoredKeys.notStored`.
///
/// Two halves, because neither alone is enough. Running: the settings store and the Core types write through every
/// path a user's change takes, into scratch defaults, and every key they wrote is checked, with its value's type.
/// A source scan: every call in `Sources/` that writes to UserDefaults is found, and its file must be one whose writes
/// the running half covers, or its key expression must be listed below with the key it gives. So a new write in a new
/// place fails here until its key is in the table; a scan alone could not tell which key a computed name gives.
@MainActor
struct WrittenKeysTests {
    @Test func everyWrittenKeyIsAStoredKey() {
        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        // Its own lookup: `setLanguage` below would put every test running beside it in Dutch.
        let store = SettingsStore(defaults: defaults, registry: Recipes.registry(), linked: false, strings: Strings(systemLanguages: ["en"]))
        RecipeRegistry.$override.withValue(store.registry) {
            LayoutStore.migrateIfNeeded(defaults)
            store.settings.setupShown = true
            store.setMode(.own); store.setScrollInverted(true); store.setUsageWindow(.weekly)
            store.setLEDAttention(false); store.setShowSessions(false); store.setNavBridge(false)
            store.setAssistantsEnabled(true)
            store.setBridgeSpeed(3); store.setBridgeAxes(.defaults); store.setLanguage("nl")
            var cadMouse = CadMouseSettings(); cadMouse.glide = true; cadMouse.excludedApps = ["com.example.cad"]
            for button in CadMouseButton.allCases { cadMouse.buttons[button] = .nothing }
            store.setCadMouse(cadMouse)
            var wireless = SpaceMouseWirelessSettings(); wireless.buttons[.left] = .action(.nothing); wireless.buttons[.right] = .view("top")
            store.setWireless(wireless); store.setWirelessBridgeAxes(.defaults); store.setWirelessBridgeSpeed(0.5)
            StreamAxes.defaults.save(to: defaults, kind: .spaceMouseEnterprise, app: "com.example.robotarm")   // stage F
            store.setNavBridgePort(false); store.setStreamBackground(true, app: "com.example.robotarm")
            store.settings.approveStream(StreamApproval(codeHash: "ab12", path: "/usr/local/bin/python3", date: Date()))
            store.setRecipe("openorbital.music", on: false)
            store.setScreenKey("V3", to: "")
            let xcode = "com.example.Xcode-like_App"
            store.editLayouts { layouts in
                _ = layouts.addApp(xcode, name: "Xcode")
                layouts.setDisplayKey(5, to: .keystroke("cmd+c", .frontApp), label: "Copy", in: .anyApp)
                layouts.setSideKey("esc", to: .keystroke("cmd+z", .frontApp), in: .anyApp)   // also kept in the 0.1.0-style key
                layouts.setDisplayKey(1, to: .keystroke("cmd+b", .frontApp), label: "Build", in: .app(xcode))
                layouts.setSideKey("esc", to: .keystroke("cmd+.", .frontApp), in: .app(xcode))
                layouts.setDisplayKey(11, to: .command("music.playpause"), in: .app("com.anthropic.claudefordesktop"))
                layouts.pin(11, from: .app("com.anthropic.claudefordesktop"))
                layouts.addContext("sketch", forApp: xcode)                       // stage B contexts, added on purpose
                layouts.setSideKey("tab", to: .nothing, in: .appContext(xcode, context: "sketch"))
            }
            let block = BuiltBlock(id: "b-written1", name: "Build", app: xcode, icon: .line("hammer"), label: "Build",
                                   action: .keystroke("cmd+b", .app(xcode)))
            store.saveBuiltBlock(block)
            store.editLayouts { _ = $0.placeBuilt(block, at: 3, in: .app(xcode)) }
            store.editFocus { focus in
                focus.apps[xcode] = AppFocus(behaviour: .onRequest, attentionSnap: true)
                focus.keep(.cap, on: ModuleCatalog.solidCraftApp, true)
                focus.lockParts = [.display]
            }
            store.editSpecial { $0.set(.media(.mute), for: SpecialPair(.alt, .v2)); $0.set(nil, for: SpecialPair(.shift, .lock)) }
            // Stage D, added on purpose: an added device's keys, pairs and cap.
            let six = try! DeviceFixture.read(DeviceFixture.base).device!, device = DeviceKind(settingsKey: six.settingsKey)
            store.editLayouts(of: device) { $0.setSideKey("key1", to: .media(.next), in: .anyApp) }
            store.editPairs(of: six) { $0.set(.media(.next), for: KeyPair("key1", "key3")) }
            var axes = BridgeAxes.defaults; axes.settings[.zoom] = BridgeAxisSetting(source: .x)
            store.setCap(CapSettings(axes: axes, speed: 2, reverseScroll: !store.scrollInverted), of: device)
            // An app's own bar: an app's own cap and pairs, through the settings' own calls.
            store.setAppCap(AppCap(speed: 2, reverseScroll: true), app: "io.tangencylabs.solidcraft", of: .spaceMouseEnterprise)
            store.editPairs(of: BuiltInDevices.enterprise) { $0.setApp(.nothing, for: KeyPair("shift", "lock"), app: "com.apple.dt.Xcode") }
            store.editPairs(of: six) { $0.setApp(.media(.mute), for: KeyPair("key1", "key3"), app: "com.apple.dt.Xcode") }
            store.noteIconUsed("hammer")
            store.settings.settingsFormatVersion = 1
            store.settings.recipesApproved = ["robot.arm": RecipeApprovalRecord(sha256: String(repeating: "f", count: 64), date: Date(), from: .folder)]
            store.settings.recipesRemoved = ["robot.arm": RemovedRecipeRecord(name: "Robot Arm", module: "robotarm")]
            OwnBackups(defaults: store.settings.defaults).update {             // B11 review: AutomaticBackups.write's record
                $0["2026-12-13 14.05.22 before import.openorbital-backup"] = OwnBackups.Record(
                    sha256: String(repeating: "c", count: 64), reason: .beforeImport, sequence: 1, written: Date())
            }
        }

        let written = defaults.persistentDomain(forName: name) ?? [:]
        var seen = Set<String>()
        for (key, value) in written {
            switch StoredKeys.check(key, value) {
            case .ok(let entry, _): seen.insert(entry.pattern)
            case .wrongType(let entry, let found): Issue.record("\(key): written as \(found), the table says \(entry.type)")
            case .notStored(let entry): #expect(["setupShown", "ui.*"].contains(entry.pattern), "\(key)")
            case .unknown: Issue.record("The app wrote \(key), which StoredKeys does not know")
            }
        }
        // Every entry of the table was written by a real code path here.
        let missing = Set(StoredKeys.all.map(\.pattern)).subtracting(seen)
        #expect(missing.isEmpty, "never written by the running half: \(missing.sorted())")
    }

    /// Files in `Sources/` whose defaults writes `everyWrittenKeyIsAStoredKey` runs (their key names are computed).
    static let exercisedFiles: Set<String> = [
        "OpenOrbitalCore/AppSettings.swift", "OpenOrbitalCore/AppSettings+StageB.swift", "OpenOrbitalCore/BridgeAxes.swift",
        "OpenOrbitalCore/CadMouseSettings.swift", "OpenOrbitalCore/EnterpriseKeyActions.swift", "OpenOrbitalCore/Focus.swift",
        "OpenOrbitalCore/LayoutStore.swift", "OpenOrbitalCore/ScreenKeys.swift", "OpenOrbitalCore/SpaceMouseWirelessSettings.swift",
        "OpenOrbitalCore/SpecialActions.swift", "OpenOrbitalCore/BuiltBlock.swift", "OpenOrbitalCore/AutomaticBackups.swift",
        "OpenOrbitalCore/DevicePairs.swift", "OpenOrbitalCore/CapSettings.swift",
        "OpenOrbitalCore/StreamAxes.swift", "OpenOrbitalCore/AppSettings+Stream.swift",
        "OpenOrbitalCore/Assistants.swift", "OpenOrbitalCore/AppCap.swift",
    ]

    /// Other files that write defaults: each key expression and the keys it can give.
    static let writesByExpression: [String: [String: [String]]] = [
        "OpenOrbital/AppController.swift": [
            "SettingsLink.wirelessBatteryKey": [SettingsLink.wirelessBatteryKey],
            "SettingsLink.wirelessBatteryDateKey": [SettingsLink.wirelessBatteryDateKey],
            "SettingsLink.firmwareKey": [SettingsLink.firmwareKey],
            "SettingsLink.connectedDevicesKey": [SettingsLink.connectedDevicesKey],
            "SettingsLink.radialAvailableKey": [SettingsLink.radialAvailableKey],
            "SettingsLink.runningModeKey": [SettingsLink.runningModeKey],
            "SettingsLink.lastErrorKey": [SettingsLink.lastErrorKey],
            "SettingsLink.bridgeStateKey": [SettingsLink.bridgeStateKey],
            "SettingsLink.bridgeClaimKey": [SettingsLink.bridgeClaimKey],
            "SettingsLink.transportsKey": [SettingsLink.transportsKey],
            "SettingsLink.accessibilityKey": [SettingsLink.accessibilityKey],
            "SettingsLink.smartScrollingKey": [SettingsLink.smartScrollingKey],
            "SettingsLink.driverInstalledKey": [SettingsLink.driverInstalledKey],
            "SettingsLink.profileAddedKey": [SettingsLink.profileAddedKey],
            "SettingsLink.solidCraftRunningKey": [SettingsLink.solidCraftRunningKey],
            "SettingsLink.solidCraftInstalledKey": [SettingsLink.solidCraftInstalledKey],
            "SettingsLink.batteryKey": [SettingsLink.batteryKey],
            "SettingsLink.batteryDateKey": [SettingsLink.batteryDateKey],
            "SettingsLink.addedDevicesKey": [SettingsLink.addedDevicesKey],
            "SettingsLink.addedBatteriesKey": [SettingsLink.addedBatteriesKey],
            "SettingsLink.addedBatteryDatesKey": [SettingsLink.addedBatteryDatesKey],
            "DeviceSettingsView.deviceKey": [DeviceSettingsView.deviceKey],
        ],
        "OpenOrbitalSettingsUI/DeviceSettingsView.swift": [
            "Self.deviceKey": [DeviceSettingsView.deviceKey],
            "Self.tabKey(device.rawValue)": ["ui.cadMouseTab", "ui.enterpriseTab", "ui.wirelessTab", "ui.tab.exampleSixKeys"],
            "Self.configureKey": [DeviceSettingsView.configureKey],
            "RememberedPlace.appTabKey(device.rawValue)": ["ui.appTab.spaceMouseEnterprise", "ui.appTab.exampleSixKeys"],
            "RememberedPlace.appsPageKey": [RememberedPlace.appsPageKey],
        ],
        // The remembered tab of a device moves to its app bar (`RememberedPlace.migrate`).
        "OpenOrbitalSettingsUI/DevicePage.swift": [
            "tabKey": ["ui.enterpriseTab", "ui.tab.exampleSixKeys"], "appTabKey(device)": ["ui.appTab.spaceMouseEnterprise"],
            "appsPageKey": [RememberedPlace.appsPageKey],
        ],
        "OpenOrbitalSettingsUI/SettingsStore.swift": [
            "Self.recentIconsKey": [SettingsStore.recentIconsKey],
            "Self.sectionKey": [SettingsStore.sectionKey],
            // `importCadMouse` writes a file's `device.cadMouseProWireless.*` values into a scratch suite, not the app's domain.
            "key": ["device.cadMouseProWireless.speed"],
        ],
        // The settings screenshots (`--snapshot-settings`) write into their own suite.
        "OpenOrbital/Snapshot.swift": [
            "\"ui.device\"": ["ui.device"], "\"ui.configure\"": ["ui.configure"],
            "[\"cadMouse\": \"ui.cadMouseTab\", \"wireless\": \"ui.wirelessTab\", \"enterprise\": \"ui.enterpriseTab\"][arguments[1]] ?? \"ui.tab.\" + deviceKey":
                ["ui.cadMouseTab", "ui.wirelessTab", "ui.enterpriseTab", "ui.tab.exampleSixKeys"],
            // The sample programs of the "Programs that receive the cap" picture.
            "\"stream.approved\"": ["stream.approved"],
            "\"ui.appTab.\" + settingsKey": ["ui.appTab.spaceMouseEnterprise"],
            // SNAP_STATUS: only keys that start with `status.` (`SnapshotStatus`).
            "key": [SettingsLink.lastErrorKey],
        ],
        "OpenOrbitalKit/StandaloneController.swift": ["Self.invertKey": [StandaloneController.invertKey]],
    ]

    @Test func everyDefaultsWriteInTheSourcesIsKnown() throws {
        let writes = try SourceScan.defaultsWrites()
        #expect(!writes.isEmpty)
        for (file, expressions) in writes.sorted(by: { $0.key < $1.key }) {
            if Self.exercisedFiles.contains(file) { continue }
            guard let known = Self.writesByExpression[file] else {
                Issue.record("\(file) writes to UserDefaults (\(expressions.sorted())): add its keys to StoredKeys and to this test")
                continue
            }
            for expression in expressions {
                guard let keys = known[expression] else { Issue.record("\(file) writes the key \(expression), not listed here"); continue }
                for key in keys {
                    if case .unknown = StoredKeys.kind(of: key) { Issue.record("\(file): \(key) is not in StoredKeys") }
                }
            }
        }
        // The lists name only files that still write.
        for file in Self.exercisedFiles.union(Self.writesByExpression.keys) { #expect(writes[file] != nil, "\(file) no longer writes") }
    }
}

/// Finds the calls in `Sources/` that write to UserDefaults: `set(…, forKey: <expr>)` and `removeObject(forKey: <expr>)`.
enum SourceScan {
    static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
    }

    /// File (relative to `Sources/`) → the key expressions it writes.
    static func defaultsWrites() throws -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = Array(try String(contentsOf: url, encoding: .utf8))
            let relative = url.path.components(separatedBy: "/Sources/").last!
            for expression in writes(in: text) { out[relative, default: []].insert(expression) }
        }
        return out
    }

    static func writes(in text: [Character]) -> [String] {
        let marker = Array("forKey:")
        var found: [String] = []
        var index = 0
        while index + marker.count <= text.count {
            defer { index += 1 }
            guard Array(text[index..<index + marker.count]) == marker else { continue }
            guard let call = callName(before: index, in: text), call == "set" || call == "removeObject" else { continue }
            found.append(argument(after: index + marker.count, in: text))
        }
        return found
    }

    /// The name of the call whose argument list holds `position`.
    static func callName(before position: Int, in text: [Character]) -> String? {
        var depth = 0, index = position - 1
        while index >= 0 {
            let c = text[index]
            if ")]}".contains(c) { depth += 1 }
            else if "([{".contains(c) {
                if depth == 0 {
                    guard c == "(" else { return nil }
                    var start = index
                    while start > 0, text[start - 1].isLetter || text[start - 1].isNumber || text[start - 1] == "_" { start -= 1 }
                    return String(text[start..<index])
                }
                depth -= 1
            }
            index -= 1
        }
        return nil
    }

    /// The argument expression that starts at `position`, up to the `,` or `)` that ends it.
    static func argument(after position: Int, in text: [Character]) -> String {
        var depth = 0, index = position, inString = false
        var out: [Character] = []
        while index < text.count {
            let c = text[index]
            if c == "\"" { inString.toggle() }
            else if !inString {
                if "([{".contains(c) { depth += 1 }
                else if ")]}".contains(c) { if depth == 0 { break }; depth -= 1 }
                else if c == ",", depth == 0 { break }
            }
            out.append(c); index += 1
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// `scripts/dev/capture-upgrade-fixture.py` keeps its own copy of the table (it runs without the app); it must not drift.
struct CaptureScriptTests {
    @Test func captureScriptKnowsTheStoredKeys() throws {
        let url = SourceScan.sources.deletingLastPathComponent().appendingPathComponent("scripts/dev/capture-upgrade-fixture.py")
        let script = try String(contentsOf: url, encoding: .utf8)
        let lines = script.split(separator: "\n").map(String.init)
        let patterns = lines.compactMap { line -> String? in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("(\""), text.hasSuffix("\"),") else { return nil }
            return text.dropFirst(2).dropLast(3).replacingOccurrences(of: "\", \"", with: " ")
        }
        #expect(patterns == StoredKeys.all.map { "\($0.pattern) \($0.type.rawValue)" })

        /// The quoted names of a list `NAME = [ … ]` in the script.
        func list(_ name: String) -> [String] {
            guard let start = script.range(of: "\n\(name) = ["), let end = script[start.upperBound...].firstIndex(of: "]") else { return [] }
            return script[start.upperBound..<end].split(separator: "\"", omittingEmptySubsequences: false).enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
        }
        #expect(list("PARTS") == FocusPart.allCases.map(\.rawValue))
        #expect(list("CAD_BUTTONS") == CadMouseButton.allCases.map(\.rawValue))
        #expect(list("WIRELESS_BUTTONS") == WirelessButton.allCases.map(\.rawValue))
        #expect(list("SIDE_KEYS") == EnterpriseKeyID.allCases.filter(\.isAssignable).map(\.rawValue))
        #expect(list("ALL_KEYS") == EnterpriseKeyID.allCases.map(\.rawValue))
        // It leaves out what the app never stores.
        for pattern in StoredKeys.notStored.map(\.pattern) { #expect(script.contains("\"\(pattern.replacingOccurrences(of: "*", with: ""))\""), "\(pattern)") }
    }
}
