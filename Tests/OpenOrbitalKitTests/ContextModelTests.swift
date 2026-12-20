import Testing
import Foundation
import OpenOrbitalProviders
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Contexts, the model (docs/history/PLAN-open-platform.md, "Contexts" and ruling 8): a screen and side keys per mode of an app.
struct ContextModelTests {
    static let device = "spaceMouseEnterprise", cad = "com.example.cad"

    @Test func contextIdsAreCheckedAndCleaned() {
        for id in ["sketch", "sheetmetal", "a", "drawing.layout-2", String(repeating: "a", count: 40)] { #expect(LayoutContext.isValid(id), "\(id)") }
        for id in ["", "Sketch", "1sketch", "-a", ".a", "a@b", "a b", "a_b", "skétch", String(repeating: "a", count: 41)] {
            #expect(!LayoutContext.isValid(id), "\(id)")
        }
        #expect(LayoutContext.clean(["sketch", "sheetmetal", "sketch", "design"]) == ["sketch", "sheetmetal", "design"])
        #expect(LayoutContext.clean([]) == [])
        #expect(LayoutContext.clean(["sketch", "Bad"]) == nil)                         // one bad id refuses the list
        let eight = (1...8).map { "m\($0)" }
        #expect(LayoutContext.clean(eight) == eight && LayoutContext.clean(eight + ["m9"]) == nil)
        #expect(LayoutContext.clean(eight + ["m1"]) == nil)                             // more than 8 given: refused before any work
        #expect(LayoutContext.pattern == LayoutValidator.contextPattern)
    }

    @Test func aLayoutWithoutAContextIsStoredAndExportedAsBefore() throws {
        // Stored: JSONEncoder's key order is not fixed between runs, so the stored value is compared as JSON; the field
        // list is what it was before contexts (no `context` key).
        let layout = Layout(id: Self.cad, name: "CAD", device: Self.device, app: Self.cad,
                            blocks: [.action(.keystroke("cmd+b", .frontApp), key: 1)], keys: ["esc": .nothing])
        let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layout)) as? NSDictionary
        let expected: NSDictionary = ["version": 1, "id": Self.cad, "name": "CAD", "device": Self.device, "app": Self.cad,
                                      "blocks": [["kind": "action", "keys": [1], "actions": ["1": "key:cmd+b@front"]]],
                                      "keys": ["esc": "none"]]
        #expect(stored == expected)
        let layer = String(decoding: try JSONEncoder().encode(Layout(id: "music", name: "Music", device: Self.device, isLayer: true)), as: UTF8.self)
        #expect(!layer.contains("context"))

        // Exported: sorted keys, so byte for byte.
        let file = LayoutFile(name: "CAD", app: Self.cad, device: Self.device, blocks: layout.blocks, keys: layout.keys, builtBlocks: [])
        let text = String(decoding: try file.encoded(), as: UTF8.self)
        #expect(text == """
        {
          "app" : "com.example.cad",
          "blocks" : [
            {
              "actions" : {
                "1" : "key:cmd+b@front"
              },
              "keys" : [
                1
              ],
              "kind" : "action"
            }
          ],
          "builtBlocks" : [

          ],
          "device" : "spaceMouseEnterprise",
          "format" : "openorbital.layout",
          "keys" : {
            "esc" : "none"
          },
          "name" : "CAD",
          "version" : 1
        }
        """)
    }

    @Test func aContextLayoutRoundTripsAndOnlyAnAppsHasOne() throws {
        let layout = Layout(id: "com.example.cad@sketch", name: "CAD", device: Self.device, app: Self.cad, context: "sketch",
                            blocks: [.action(.nothing, key: 2)])
        let data = try JSONEncoder().encode(layout)
        // Stored without an id: its stored name gives it. A decoder that requires an id (every version before contexts,
        // and this one without the stored name) refuses the value, so an older version skips it.
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["id"] == nil && object["context"] as? String == "sketch" && object["app"] as? String == Self.cad)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Layout.self, from: data) }
        let decoder = JSONDecoder()
        decoder.userInfo[Layout.storedIDKey] = "com.example.cad@sketch"
        #expect(try decoder.decode(Layout.self, from: data) == layout)
        // Another layout keeps its id, also with a stored name at hand.
        let own = Layout(id: Self.cad, name: "CAD", device: Self.device, app: Self.cad)
        #expect(try decoder.decode(Layout.self, from: JSONEncoder().encode(own)) == own)
        #expect(LayoutContext.isContextLayout(layout))
        var noApp = layout; noApp.app = nil
        var layer = layout; layer.isLayer = true
        var wrongID = layout; wrongID.id = "com.example.cad@other"
        var badContext = layout; badContext.context = "Sketch"; badContext.id = "com.example.cad@Sketch"
        for other in [noApp, layer, wrongID, badContext] { #expect(!LayoutContext.isContextLayout(other)) }
        // A file: a context only with an app.
        #expect(LayoutFile(name: "", app: nil, context: "sketch", device: Self.device, blocks: [], keys: [:], builtBlocks: []).context == nil)
    }

    @Test func aLayoutFileWithAContextPassesTheValidatorAndKeepsIt() throws {
        let object: [String: Any] = ["format": "openorbital.layout", "version": 1, "device": Self.device, "app": Self.cad,
                                     "context": "sheetmetal", "blocks": [["kind": "action", "keys": [3], "actions": ["3": "none"]]]]
        let read = try LayoutValidator.read(try JSONSerialization.data(withJSONObject: object), device: Self.device)
        #expect(read.file.context == "sheetmetal" && read.file.app == Self.cad)
        // Written again and read again: the same file.
        let again = try LayoutValidator.read(try read.file.encoded(), device: Self.device)
        #expect(again.file == read.file)
        #expect(String(decoding: try read.file.encoded(), as: UTF8.self).contains("\"context\" : \"sheetmetal\""))
        // Refused: a context without an app, or one that breaks the pattern.
        func refusal(_ change: (inout [String: Any]) -> Void) -> String? {
            var copy = object; change(&copy)
            do { _ = try LayoutValidator.read(try JSONSerialization.data(withJSONObject: copy), device: Self.device); return nil }
            catch let error as LayoutFile.ReadError { return error.code + " " + (error.path ?? "") }
            catch { return "other" }
        }
        let noApp = refusal { $0["app"] = nil }
        let spaced = refusal { $0["context"] = "Sheet Metal" }, at = refusal { $0["context"] = "a@b" }
        let number = refusal { $0["context"] = 3 }
        #expect(noApp == "missing app")
        #expect(spaced?.hasSuffix(" context") == true && at?.hasSuffix(" context") == true && number != nil)

        // The settings' export of a context carries it; of the app, not.
        var layouts = DeviceLayouts(device: Self.device)
        let added = layouts.addApp(Self.cad, name: "CAD"), made = layouts.addContext("sketch", forApp: Self.cad)
        #expect(added && made)
        #expect(layouts.exportFile(.appContext(Self.cad, context: "sketch"), name: "CAD").context == "sketch")
        #expect(layouts.exportFile(.app(Self.cad), name: "CAD").context == nil)
    }

    @Test func storedKeysKnowTheContextPatternAndNoNameIsMistakenForAnother() {
        let entry = StoredKeys.all.first { $0.pattern.contains("<context>") }!
        #expect(entry.pattern == "layout.<device>.<layout>@<context>" && entry.type == .json)
        for key in ["layout.spaceMouseEnterprise.com.example.cad@sketch", "layout.spaceMouseEnterprise.claude@sheetmetal",
                    "layout.spaceMouseWireless.io.tangencylabs.solidcraft@drawing.layout-2"] {
            #expect(StoredKeys.all.filter { $0.matches(key) }.map(\.pattern) == [entry.pattern], "\(key)")
            if case .setting(_, let group) = StoredKeys.kind(of: key) { #expect(group == .device(String(key.split(separator: ".")[1]))) }
            else { Issue.record("\(key) is not a stored key") }
        }
        // Never a context layout: another layout, the pinned blocks, the V keys, and malformed names.
        for key in StoredKeysTests.promisedNames where !key.contains("@") { #expect(!entry.matches(key), "\(key)") }
        for key in ["layout.spaceMouseEnterprise.any", "layout.spaceMouseEnterprise._pinned", "layout.spaceMouseEnterprise._screenKeys",
                    "layout.spaceMouseEnterprise.x@Sketch", "layout.spaceMouseEnterprise.x@", "layout.spaceMouseEnterprise.@sketch",
                    "layout.spaceMouseEnterprise._pinned@sketch", "layout.spaceMouseEnterprise.x@a@b", "layout.spaceMouseEnterprise.x@1a",
                    "focus.spaceMouseEnterprise.app.x@sketch.snap"] {
            #expect(!entry.matches(key), "\(key)")
        }
        // And the other way: a context layout's name is no other entry's.
        let old = StoredKeys.all.first { $0.pattern == "layout.<device>.<layout>" }!
        #expect(!old.matches("layout.spaceMouseEnterprise.com.example.cad@sketch"))
        // No layer id, bundle id or `layer:` action can hold the "@".
        #expect(!StoredKeys.isDotted("cad@sketch", maxLength: 255) && !LayoutValidator.isAllowedBundleID("com.example.cad@sketch"))
        #expect(!LayoutValidator.isRunnable(.showLayer("claude@sketch")) && LayoutValidator.isRunnable(.showLayer("claude")))
        #expect(LayoutScope(text: "com.example.cad@sketch") == .appContext(Self.cad, context: "sketch"))
        #expect(LayoutScope(text: "com.example.cad") == .app(Self.cad) && LayoutScope(text: "any") == .anyApp)
        #expect(LayoutScope(text: "com.example.cad@Bad") == .app("com.example.cad@Bad"))   // not a context: as it always read
        #expect(LayoutScope.appContext(Self.cad, context: "sketch").text == "com.example.cad@sketch")
    }

    func fresh() -> (UserDefaults, String) {
        let name = "test.contexts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func theStoreKeepsContextLayoutsApartFromTheOthers() throws {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        var layouts = DeviceLayouts(device: Self.device)
        layouts.addApp(Self.cad, name: "CAD")
        layouts.setDisplayKey(1, to: .keystroke("cmd+b", .frontApp), in: .app(Self.cad))
        let made = layouts.addContext("sketch", forApp: Self.cad); #expect(made)
        layouts.setDisplayKey(2, to: .keystroke("cmd+k", .frontApp), in: .appContext(Self.cad, context: "sketch"))
        layouts.save(to: defaults)

        let keys = Set(defaults.persistentDomain(forName: name)?.keys.map { $0 } ?? [])
        #expect(keys.contains("layout.spaceMouseEnterprise.com.example.cad") && keys.contains("layout.spaceMouseEnterprise.com.example.cad@sketch"))
        #expect(LayoutStore.layouts(in: defaults, device: Self.device).map(\.id) == [Self.cad])
        let contexts = LayoutStore.contextLayouts(in: defaults, device: Self.device)
        #expect(contexts.map(\.id) == ["com.example.cad@sketch"] && contexts[0].context == "sketch" && contexts[0].app == Self.cad)
        #expect(DeviceLayouts.load(from: defaults, device: Self.device) == layouts)

        // Values under "@" names that aren't context layouts are orphans: skipped, and left alone by a save.
        defaults.set(try JSONEncoder().encode(Layout(id: "x@y", name: "", device: Self.device)), forKey: "layout.spaceMouseEnterprise.x@y")
        defaults.set(try JSONEncoder().encode(contexts[0]), forKey: "layout.spaceMouseEnterprise.com.example.cad@other")   // context ≠ name
        var withID = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(contexts[0])) as? [String: Any])
        withID["id"] = "com.example.cad@sketch"
        defaults.set(try JSONSerialization.data(withJSONObject: withID), forKey: "layout.spaceMouseEnterprise.b@sketch")   // id ≠ name
        defaults.set(Data("not json".utf8), forKey: "layout.spaceMouseEnterprise.c@sketch")
        let orphans = ["layout.spaceMouseEnterprise.b@sketch", "layout.spaceMouseEnterprise.c@sketch",
                       "layout.spaceMouseEnterprise.com.example.cad@other", "layout.spaceMouseEnterprise.x@y"]
        #expect(LayoutStore.orphanContextNames(in: defaults, device: Self.device) == orphans)
        #expect(LayoutStore.contextLayouts(in: defaults, device: Self.device).map(\.id) == ["com.example.cad@sketch"])
        #expect(LayoutStore.layouts(in: defaults, device: Self.device).map(\.id) == [Self.cad])
        var all = DeviceLayouts.load(from: defaults, device: Self.device)
        all.contextLayouts.removeAll()
        all.save(to: defaults)
        for name in orphans { #expect(defaults.object(forKey: name) != nil, "\(name)") }
        all.contextLayouts = contexts
        all.save(to: defaults)

        // Removing one in the settings removes its stored name, and only that.
        var loaded = DeviceLayouts.load(from: defaults, device: Self.device)
        let removed = loaded.removeContext("sketch", forApp: Self.cad), again = loaded.removeContext("sketch", forApp: Self.cad); #expect(removed && !again)
        loaded.save(to: defaults)
        #expect(defaults.object(forKey: "layout.spaceMouseEnterprise.com.example.cad@sketch") == nil)
        #expect(defaults.object(forKey: "layout.spaceMouseEnterprise.com.example.cad") != nil)
    }

    @Test func theSettingsOfTodayIgnoreContextLayouts() {
        var layouts = DeviceLayouts(device: Self.device)
        layouts.addApp(Self.cad, name: "CAD")
        layouts.setDisplayKey(1, to: .keystroke("cmd+b", .frontApp), in: .app(Self.cad))
        layouts.setSideKey("esc", to: .keystroke("cmd+z", .frontApp), in: .anyApp)
        layouts.setSideKey("tab", to: .keystroke("cmd+t", .frontApp), in: .app(Self.cad))
        let before = layouts

        // Made as a copy of the app's screen, with no side keys of its own.
        let made = layouts.addContext("sketch", forApp: Self.cad); #expect(made)
        let twice = layouts.addContext("sketch", forApp: Self.cad), bad = layouts.addContext("Sketch", forApp: Self.cad), empty = layouts.addContext("a", forApp: ""); #expect(!twice && !bad && !empty)
        let sketch = layouts.screen(.appContext(Self.cad, context: "sketch"))
        #expect(sketch.blocks == layouts.screen(.app(Self.cad)).blocks && sketch.keys.isEmpty && sketch.context == "sketch")
        #expect(layouts.contextLayouts(forApp: Self.cad).map(\.context) == ["sketch"])

        // Everything the settings show today is what it was.
        #expect(layouts.layouts == before.layouts && layouts.apps == before.apps && layouts.screen(.app(Self.cad)) == before.screen(.app(Self.cad)))

        // Editing the context changes only the context; its side keys fall back to the app's, then Any Application's.
        layouts.setDisplayKey(1, to: .keystroke("cmd+k", .frontApp), in: .appContext(Self.cad, context: "sketch"))
        #expect(layouts.layouts == before.layouts)
        #expect(layouts.effectiveSideKey("tab", in: .appContext(Self.cad, context: "sketch")) == (.keystroke("cmd+t", .frontApp), .app(Self.cad)))
        #expect(layouts.effectiveSideKey("esc", in: .appContext(Self.cad, context: "sketch")) == (.keystroke("cmd+z", .frontApp), .anyApp))
        layouts.setSideKey("tab", to: .nothing, in: .appContext(Self.cad, context: "sketch"))
        #expect(layouts.effectiveSideKey("tab", in: .appContext(Self.cad, context: "sketch")).action == .nothing)
        #expect(layouts.sideKey("tab", in: .app(Self.cad)) == .keystroke("cmd+t", .frontApp))

        // One context can go by itself; removing the app takes its context layouts too, and the confirmation says so.
        let other = layouts.addContext("sheetmetal", forApp: Self.cad); #expect(other)
        #expect(layouts.contextRemovalNote(Self.cad) == " Its screens for 2 modes go with it.")
        let removedContext = layouts.removeContext("sheetmetal", forApp: Self.cad); #expect(removedContext)
        #expect(layouts.contextRemovalNote(Self.cad) == " Its screen for one mode goes with it.")
        let removedApp = layouts.removeApp(Self.cad); #expect(removedApp)
        #expect(layouts.contextLayouts.isEmpty && !layouts.apps.contains(Self.cad) && layouts.contextRemovalNote(Self.cad) == "")
        // An app with only context layouts is listed, has something stored, and leaves the list when removed.
        let only = layouts.addContext("sketch", forApp: "com.example.other"); #expect(only)
        #expect(layouts.apps.contains("com.example.other") && layouts.hasStoredLayout("com.example.other"))
        let gone = layouts.removeApp("com.example.other"); #expect(gone && !layouts.apps.contains("com.example.other"))
    }

    @Test func aHugeOrMalformedContextIsRefusedAtOnce() {
        let many = (0..<50_000).map { "m\($0)" }
        let start = Date()
        #expect(LayoutContext.clean(many) == nil)
        #expect(Date().timeIntervalSince(start) < 0.05)
        #expect(LayoutContext.isValidApp("io.tangencylabs.solidcraft") && !LayoutContext.isValidApp(""))
        #expect(!LayoutContext.isValidApp(String(repeating: "a", count: 156)) && LayoutContext.isValidApp(String(repeating: "a", count: 155)))
        #expect(!LayoutContext.isValidApp("a b") && !LayoutContext.isValidApp("a@b") && !LayoutContext.isValidApp("app_1"))
        #expect(!LayoutContext.isValid(String(repeating: "a", count: 100_000)))
    }

    @Test func aRecipeAppsContextIsStoredUnderItsScreenLayer() {
        RecipeRegistry.$override.withValue(Recipes.registry()) {
            let claude = HelperConfiguration.default.targetBundleID
            var layouts = DeviceLayouts(device: Self.device, defaultScreens: ProviderScreens.all(device: Self.device, showSessions: true))
            let made = layouts.addContext("compose", forApp: claude); #expect(made)
            let context = layouts.contextLayouts(forApp: claude)[0]
            #expect(context.id == "claude@compose" && context.app == claude && !context.isLayer)
            #expect(context.blocks == layouts.screen(.app(claude)).blocks && !context.blocks.isEmpty)
            #expect(layouts.layouts.isEmpty)                                       // the Claude screen itself is untouched
        }
    }
}
