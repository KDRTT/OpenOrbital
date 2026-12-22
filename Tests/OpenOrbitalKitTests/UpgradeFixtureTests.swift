import Testing
import Foundation
import OpenOrbitalProviders
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Updating the app keeps everything (docs/history/PLAN-open-platform.md; docs/history/DESIGN-stage-B.md, section 7): the new build
/// starts on the settings and files a released version stored (`Tests/Fixtures/upgrade/<version>/`, see its README).
@MainActor
struct UpgradeFixtureTests {
    static let upgrade = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/upgrade")

    static func json(_ url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    @Test func upgradeFrom010KeepsEverything() throws {
        let folder = Self.upgrade.appendingPathComponent("0.1.0")
        let stored = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: folder.appendingPathComponent("defaults.plist")),
                                                                         format: nil) as? [String: Any])
        let expected = try Self.json(folder.appendingPathComponent("expected.json"))

        // The fixture holds the six keys 0.1.0 could write (aa24a8f, AppSettings), each a key the table knows, of its type.
        #expect(Set(stored.keys) == ["mode", "scrollInverted", "usageWindow", "setupShown", "ledAttention", "showSessions"])
        for (key, value) in stored {
            switch StoredKeys.check(key, value) {
            case .ok: break
            case .notStored(let entry): #expect(entry.pattern == "setupShown", "\(key)")
            default: Issue.record("\(key) = \(value) is not a stored key of its type")
            }
        }

        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        for (key, value) in stored { defaults.set(value, forKey: key) }

        // The start path, as `AppController.init` runs it, then what the settings screens and own mode read.
        #expect(LayoutStore.migrateIfNeeded(defaults))
        #expect(!LayoutStore.migrateIfNeeded(defaults))                         // once only
        let settings = AppSettings(defaults: defaults)
        let registry = Recipes.registry(off: settings.recipesOff)
        let store = SettingsStore(defaults: defaults, registry: registry, linked: false)
        try RecipeRegistry.$override.withValue(registry) {
            // Every setting is still there, with its meaning.
            let shown: [String: Any] = [
                "mode": store.mode.rawValue, "scrollInverted": store.scrollInverted, "usageWindow": store.usageWindow.rawValue,
                "setupShown": settings.setupShown, "ledAttention": store.ledAttention, "showSessions": store.showSessions,
            ]
            #expect(NSDictionary(dictionary: shown).isEqual(to: try #require(expected["settings"] as? [String: Any])))
            #expect(settings.mode == .own && settings.usageWindow == .weekly && !settings.showSessions)

            // Layouts come out as the code intends: 0.1.0 had no side keys, so nothing is stored; the screens are the
            // providers' defaults, and the Claude screen shows no chats (from `showSessions`).
            #expect(store.layouts.layouts.map(\.id) == (expected["storedLayouts"] as? [String]))
            let claude = try #require(store.layouts.screen(.app(HelperConfiguration.default.targetBundleID)))
            #expect(claude == ProviderScreens.claude(showSessions: false))
            #expect(claude.blocks.contains { $0.kind == "claude.chats" } == (expected["claudeScreenShowsChats"] as? Bool))
            #expect(store.screenKeys == ScreenKeys() && store.focus == FocusSettings() && store.special == SpecialActions())
            #expect(store.builtBlocks.isEmpty && store.enterpriseKeys == EnterpriseKeyActions())

            // Settings that came after 0.1.0 read as their defaults; no recipe is switched off or added; no problems.
            #expect(store.navBridge && store.bridgeSpeed == 1 && store.recipesOff.isEmpty && store.cadMouse == CadMouseSettings())
            #expect(settings.settingsFormatVersion == 1 && settings.recipesApproved.isEmpty && settings.recipesRemoved.isEmpty)
            #expect(registry.allRecipes.filter { $0.source != .builtIn }.map(\.id) == (expected["addedRecipes"] as? [String]))
            #expect(RecipeRegistry.builtInRecipes().problems == (expected["problems"] as? [String]))
        }

        // Nothing was deleted or changed; the start added only what `expected.json` names.
        let after = defaults.persistentDomain(forName: name) ?? [:]
        for (key, value) in stored { #expect((after[key] as AnyObject?)?.isEqual(value) == true, "\(key) changed or went") }
        #expect(Set(after.keys).subtracting(stored.keys) == Set(try #require(expected["keysAddedByStart"] as? [String])))
        #expect(after[LayoutStore.migratedKey] as? Int == 1)
        for key in after.keys {
            if case .unknown = StoredKeys.kind(of: key) { Issue.record("the start wrote \(key), which StoredKeys does not know") }
        }

        // shortcuts.json, which 0.1.0 read (`ShortcutMap.overridesURL`), still overrides Claude's shortcuts.
        let shortcuts = ShortcutMap.load(overridesAt: folder.appendingPathComponent("Application Support/OpenOrbital/shortcuts.json"))
        let overrides = try #require(expected["shortcuts"] as? [String: String])
        for (id, text) in overrides { #expect(shortcuts.shortcut(for: id)?.description == text, "\(id)") }
        for (id, text) in ShortcutMap.defaultText where overrides[id] == nil { #expect(shortcuts.shortcut(for: id)?.description == text, "\(id)") }

        // 0.1.0 had no Recipes folder; the fixture has none either.
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Application Support/OpenOrbital/Recipes").path))
    }

    /// 0.9.0, the first public release: a fixture written by hand from the code (its README). What it stores must read back
    /// as `expected.json` says, nothing is rewritten, and the added recipes load from their approved copies.
    @Test(arguments: ["0.9.0", "0.9.1", "0.9.3"]) func upgradeFrom09KeepsEverything(version: String) throws {
        let folder = Self.upgrade.appendingPathComponent(version)
        let stored = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: folder.appendingPathComponent("defaults.plist")),
                                                                         format: nil) as? [String: Any])
        let expected = try Self.json(folder.appendingPathComponent("expected.json"))
        for (key, value) in stored {
            switch StoredKeys.check(key, value) {
            case .ok: break
            case .notStored(let entry): #expect(entry.pattern == "setupShown" || entry.pattern == "ui.*" || entry.pattern == "debugKeys", "\(key)")
            default: Issue.record("\(key) = \(value) is not a stored key of its type")
            }
        }
        let (defaults, name) = StoredKeysTests.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        for (key, value) in stored { defaults.set(value, forKey: key) }
        #expect(!LayoutStore.migrateIfNeeded(defaults))                         // 0.9.0 had migrated already

        // The Recipes and Approved folders, copied to a scratch place, loaded as the app does.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oo-upgrade-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let root = scratch.appendingPathComponent("OpenOrbital")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder.appendingPathComponent("Application Support/OpenOrbital"), to: root)
        let settings = AppSettings(defaults: defaults)
        let registry = Recipes.registry(off: settings.recipesOff)
        let approvals = RecipeApprovals(folders: try AppFolders(root: root), settings: settings, registry: registry)
        let (_, problems) = approvals.load()
        #expect(problems.isEmpty && (expected["problems"] as? [String]) == [])
        #expect(registry.allRecipes.filter { $0.source != .builtIn }.map(\.id).sorted() == (expected["addedRecipes"] as? [String]))

        // Plain settings.
        let want = try #require(expected["settings"] as? [String: Any])
        let shown: [String: Any] = [
            "mode": settings.mode.rawValue, "scrollInverted": settings.scrollInverted, "usageWindow": settings.usageWindow.rawValue,
            "ledAttention": settings.ledAttention, "showSessions": settings.showSessions, "navBridge": settings.navBridge,
            "navBridgePort": settings.navBridgePort, "bridgeSpeed": settings.bridgeSpeed, "language": settings.language ?? "",
            "assistantsEnabled": settings.assistantsEnabled, "settingsFormatVersion": settings.settingsFormatVersion,
        ]
        #expect(NSDictionary(dictionary: shown).isEqual(to: want))

        // Per-app caps on both devices.
        let enterprise = DeviceKind.spaceMouseEnterprise
        let caps = try #require(expected["appCaps"] as? [String: [String: [String: Any]]])
        for (device, apps) in caps {
            let kind = DeviceKind(settingsKey: device)
            #expect(Set(settings.appCaps(of: kind).keys) == Set(apps.keys), Comment(rawValue: device))
            for (app, own) in apps {
                let cap = settings.appCap(of: kind, app: app)
                #expect(cap.speed == own["speed"] as? Double && cap.reverseScroll == own["reverseScroll"] as? Bool, "\(device) \(app)")
            }
        }

        // Special actions of the Enterprise, in general and in an app; an added device's pairs.
        let pairs = DevicePairs.load(from: defaults, recipe: BuiltInDevices.enterprise)
        let sixRecipe = try #require(registry.allRecipes.first { $0.id == "com.example.sixkeys" }?.device)
        let sixPairs = DevicePairs.load(from: defaults, recipe: sixRecipe)
        func text(_ action: Action?) -> String { action?.text ?? "off" }
        let special = try #require(expected["special"] as? [String: String])
        #expect(text(pairs.actions[KeyPair("fit", "lock")]) == special["fit.lock"] && text(pairs.actions[KeyPair("ctrl", "esc")]) == special["ctrl.esc"])
        #expect(pairs.appActions("io.tangencylabs.solidcraft")[KeyPair("fit", "lock")] == .nothing
                && special["fit.lock@io.tangencylabs.solidcraft"] == "off")
        let added = try #require(expected["addedPairs"] as? [String: String])
        #expect(text(sixPairs.actions[KeyPair("key1", "key2")]) == added["key1.key2"] && text(sixPairs.actions[KeyPair("key1", "key3")]) == added["key1.key3"])
        #expect(sixPairs.appActions("com.example.robotarm")[KeyPair("key1", "key3")]?.text == added["key1.key3@com.example.robotarm"])

        // Axis tables: SolidCraft's, and an app's for the motion stream.
        #expect(BridgeAxes.load(from: defaults, kind: enterprise, app: "io.tangencylabs.solidcraft").settings[.zoom]?.source.rawValue == expected["solidCraftZoomSource"] as? String)
        let stream = StreamAxes.load(from: defaults, kind: enterprise, app: "com.example.robotarm")
        let robot = try #require(expected["robotArmStream"] as? [String: [String: Any]])
        for (axis, value) in robot {
            let axisID = try #require(StreamAxis(rawValue: axis))
            let setting = try #require(stream.settings[axisID])
            #expect(setting.source.rawValue == value["source"] as? String && setting.invert == value["invert"] as? Bool && setting.speed == value["speed"] as? Double)
        }

        // Stream approvals and the background setting.
        #expect(settings.streamApproved.map(\.path) == (expected["streamApprovals"] as? [String]))
        for (app, on) in try #require(expected["streamBackground"] as? [String: Bool]) { #expect(settings.streamBackground(app: app) == on) }

        // Layouts: the stored screen for an app's mode, and the focus settings.
        let layouts = DeviceLayouts.load(from: defaults, device: enterprise.settingsKey)
        #expect(layouts.contextLayouts.map { "\($0.app ?? "")@\($0.context ?? "")" } == (expected["storedContextLayouts"] as? [String]))
        let focus = FocusSettings.load(from: defaults, device: enterprise.settingsKey)
        let wantFocus = try #require(expected["focus"] as? [String: Any])
        let wantCap = try #require(wantFocus["cap"] as? String), wantLock = try #require(wantFocus["lockParts"] as? [String])
        #expect(focus.parts[.cap] == .app(wantCap) && Set(focus.lockParts.map(\.rawValue)) == Set(wantLock))

        // Nothing was changed or deleted by reading; remembered places stay for the settings screens.
        let places = try #require(expected["uiPlaces"] as? [String: Any])
        for (key, value) in places { #expect((defaults.object(forKey: key) as AnyObject?)?.isEqual(value) == true, Comment(rawValue: key)) }
        let after = defaults.persistentDomain(forName: name) ?? [:]
        for (key, value) in stored { #expect((after[key] as AnyObject?)?.isEqual(value) == true, "\(key) changed or went") }
        let addedKeys = try #require(expected["keysAddedByStart"] as? [String])
        #expect(Set(after.keys).subtracting(stored.keys) == Set(addedKeys))
    }

    @Test func everyReleasedVersionHasAFixture() throws {
        // A release is a "## <version> — <date>" heading in CHANGELOG.md; each has its folder (docs/RELEASE.md).
        let changelog = try String(contentsOf: Self.upgrade.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        let released = changelog.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("## "), line.contains(" — ") else { return nil }
            let version = line.dropFirst(3).prefix { $0 != " " }
            return version.allSatisfy { $0.isNumber || $0 == "." } ? String(version) : nil
        }
        #expect(released.contains("0.1.0") && released.contains("0.9.0") && released.contains("0.9.1") && released.contains("0.9.3"))
        let folders = try FileManager.default.contentsOfDirectory(atPath: Self.upgrade.path).filter { !$0.hasPrefix(".") }
        #expect(Set(folders) == Set(released))
        for version in released {
            for file in ["README.md", "defaults.plist", "expected.json"] {
                #expect(FileManager.default.fileExists(atPath: Self.upgrade.appendingPathComponent("\(version)/\(file)").path), "\(version)/\(file)")
            }
        }
    }
}
