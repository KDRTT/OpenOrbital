import Testing
import Foundation
@testable import OpenOrbitalCore

/// A device recipe for tests: the six-key fixture (`Tests/Fixtures/recipes/device-1-sixkeys.openorbital-recipe`), changed
/// one field at a time.
enum DeviceFixture {
    nonisolated(unsafe) static let fixture: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes/device-1-sixkeys.openorbital-recipe")
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    static var base: [String: Any] { fixture }

    /// A minimal recipe that uses a known driver: the SpaceMouse Enterprise's ids and screen.
    static var screen: [String: Any] { [
        "format": "openorbital.recipe", "kind": "device", "formatVersion": 1, "id": "com.example.screen", "name": "Test",
        "brand": "Test", "settingsKey": "testScreen", "match": ["vendorId": "0x256F", "productId": "0xC633"], "driver": "tdx-enterprise",
        "has": ["screen": ["width": 640, "height": 150, "cell": ["width": 100, "height": 68, "gapX": 4, "gapY": 6],
                           "groups": [["x": 6, "y": 4, "rows": [[1, 2, 3], [7, 8, 9]]], ["x": 326, "y": 4, "rows": [[4, 5, 6], [10, 11, 12]]]]]],
        "keys": (1...12).map { ["id": "display\($0)", "label": "Key \($0)", "job": "screenKey", "cell": $0] }
            + [["id": "v1", "label": "V1", "job": "showScreen", "shows": "V1"], ["id": "lock", "label": "Lock", "job": "lock"]],
    ] }

    static func read(_ object: [String: Any], source: RecipeSource = .user) throws -> ValidatedRecipe {
        try RecipeValidator.read(RecipeFixture.data(object), source: source)
    }

    /// The error a changed copy of `start` gives; nil when it is accepted.
    static func error(in start: [String: Any] = base, source: RecipeSource = .user, _ change: (inout [String: Any]) -> Void) -> RecipeError? {
        var recipe = start
        change(&recipe)
        do { _ = try read(recipe, source: source); return nil } catch { return error as? RecipeError }
    }

    /// Changes the first item of a list (`keys`, `pairs`, …) with `fields`.
    static func first(_ list: String, _ fields: [String: Any]) -> (inout [String: Any]) -> Void {
        { recipe in
            var items = recipe[list] as! [[String: Any]]
            items[0].merge(fields) { $1 }
            recipe[list] = items
        }
    }

    /// Changes report `index` of `input`.
    static func report(_ index: Int, _ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
        { recipe in
            var input = recipe["input"] as! [String: Any]
            var reports = input["reports"] as! [[String: Any]]
            change(&reports[index])
            input["reports"] = reports
            recipe["input"] = input
        }
    }

    /// Changes the first drawing.
    static func drawing(_ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
        { recipe in
            var drawings = recipe["drawings"] as! [[String: Any]]
            change(&drawings[0])
            recipe["drawings"] = drawings
        }
    }
}

/// Stage A task A2, step 2: one refusal per rule of the device format and its rulings.
struct DeviceRecipeValidatorTests {
    typealias D = DeviceFixture

    @Test func theFixtureIsAcceptedWithWhatItHas() throws {
        let recipe = try D.read(D.base)
        let device = try #require(recipe.device)
        #expect(recipe.app == nil && device.brand == "Example" && device.settingsKey == "exampleSixKeys")
        #expect(device.match == .init(vendorID: 0x1209, productID: 0x0001, usagePage: 0xFF00) && device.driver == nil)
        #expect(device.has.cap == CapAxis.allCases && device.has.screen == nil && !device.has.battery)
        #expect(device.keys.map(\.id) == ["key1", "key2", "key3", "key4", "key5", "key6"])
        #expect(device.keys[0].defaultAction == .keystroke("escape", .frontApp) && device.keys[0].canHold && device.keys[0].assignable)
        #expect(device.keys[1].defaultAction == .builtIn && device.keys[1].does == "Does nothing yet." && device.keys[1].job == .key)
        #expect(device.pairs == [.init(first: "key1", second: "key2", run: .media(.mute))])
        #expect(device.input?.reports.map(\.id) == [1, 2] && device.input?.reports[0].axes.count == 6)
        #expect(device.input?.reports[0].axes[0] == .init(axis: .x, byte: 1, size: 2, signed: true, order: .little, full: 350, invert: false))
        #expect(device.drawings.map(\.id) == ["top"] && device.drawings[0].keys[5].name == "Key six")
        #expect(device.drawings[0].outline == .rect(x: 10, y: 10, width: 280, height: 220, radius: 24))
        #expect(device.translations["nl"]?["name"] == "Zes toetsen")
        // A keystroke to the app in front and a media key are not sensitive; reading the device is.
        #expect(recipe.sensitivePoints == [.readsDevice(match: "0x1209:0x0001 page 0xFF00")])
        #expect(device.tabs == ["Device", "Special", "Cap", "Buttons"])
    }

    @Test func onlyTheHeaderBrandSettingsKeyAndMatchAreRequired() throws {
        let minimal: [String: Any] = ["format": "openorbital.recipe", "kind": "device", "formatVersion": 1, "id": "com.example.min",
                                      "name": "Min", "brand": "Ex", "settingsKey": "exMin", "match": ["vendorId": "0x1209", "productId": "0x0002"]]
        let device = try #require(try D.read(minimal).device)
        #expect(device.keys.isEmpty && device.pairs.isEmpty && device.input == nil && device.drawings.isEmpty && device.has == .init())
        #expect(try D.read(minimal).sensitivePoints.isEmpty)
        for field in ["brand", "settingsKey", "match"] { #expect(D.error(in: minimal) { $0.removeValue(forKey: field) } == .missing(field)) }
        #expect(D.error { $0["brand"] = String(repeating: "b", count: 41) } == .textLength("brand", min: 1, max: 40))
        #expect(D.error { $0["colour"] = "red" } == nil)                                   // unknown fields are ignored
    }

    @Test func exactIdsOnly() {
        func match(_ fields: [String: Any]) -> RecipeError? { D.error { $0["match"] = fields } }
        #expect(match(["vendorId": "0x1209", "productId": "*"]) == .badValue("match.productId", "*"))
        #expect(match(["vendorId": "0x1209", "productId": "0x00*"]) == .badValue("match.productId", "0x00*"))
        #expect(match(["vendorId": "0x1209", "productId": ["0x0001", "0x0002"]]) == .wrongType("match.productId"))
        #expect(match(["vendorId": "0x1209", "productId": "0x0001-0x0009"]) == .badValue("match.productId", "0x0001-0x0009"))
        #expect(match(["vendorId": "0x1209", "productId": 1]) == .wrongType("match.productId"))
        #expect(match(["vendorId": "0x1209", "productId": "0x000a"]) == .badValue("match.productId", "0x000a"))   // capitals
        #expect(match(["vendorId": "0x0000", "productId": "0x0001"]) == .badValue("match.vendorId", "0x0000"))
        #expect(match(["vendorId": "0x1209", "productId": "0xFFFF"]) == .badValue("match.productId", "0xFFFF"))
        #expect(match(["vendorId": "0x1209"]) == .missing("match.productId"))
        #expect(D.error { $0["match"] = "0x1209:0x0001" } == .wrongType("match"))
        #expect(match(["vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF00", "usage": "0x0001"]) == nil)
    }

    @Test func neverAKeyboardKeypadOrMouse() {
        func match(_ page: String, _ usage: String?) -> RecipeError? {
            D.error { $0["match"] = ["vendorId": "0x1209", "productId": "0x0001", "usagePage": page].merging(usage.map { ["usage": $0] } ?? [:]) { $1 } }
        }
        for usage in ["0x0001", "0x0002", "0x0006", "0x0007"] {
            #expect(match("0x0001", usage) == .readsKeyboardOrMouse("0x1209:0x0001 page 0x0001 usage \(usage)"))
        }
        #expect(match("0x0007", nil) == .readsKeyboardOrMouse("0x1209:0x0001 page 0x0007"))
        #expect(match("0x0007", "0x0000") == .readsKeyboardOrMouse("0x1209:0x0001 page 0x0007 usage 0x0000"))
        #expect(match("0x0001", "0x0008") == nil)                                   // a multi-axis controller
        // A2 review V2: the generic desktop page needs a usage; a usage needs its page.
        #expect(match("0x0001", nil) == .readsKeyboardOrMouse("0x1209:0x0001 page 0x0001"))
        #expect(D.error { $0["match"] = ["vendorId": "0x1209", "productId": "0x0001", "usage": "0x0008"] }
                == .badDevice("match.usage", "a usage needs its usagePage"))
        #expect(match("0xFF00", nil) == nil)
        // A6 review V2: the digitizer page (pens, touch) is refused; input needs a usage page unless a known driver reads
        // the device itself.
        #expect(match("0x000D", nil) == .readsKeyboardOrMouse("0x1209:0x0001 page 0x000D"))
        #expect(match("0x000D", "0x0002") == .readsKeyboardOrMouse("0x1209:0x0001 page 0x000D usage 0x0002"))
        let noPage: (inout [String: Any]) -> Void = { $0["match"] = ["vendorId": "0x1209", "productId": "0x0001"] }
        #expect(D.error(noPage) == .badDevice("match.usagePage", "a recipe with input names the interface it reads"))
        #expect(D.error { noPage(&$0); $0["driver"] = "acme" } == .badDevice("match.usagePage", "a recipe with input names the interface it reads"))
        #expect(D.error { noPage(&$0); $0.removeValue(forKey: "input"); $0["pairs"] = []; D.first("keys", ["canHold": false])(&$0) } == nil)
        // A pointer or a wheel is a core driver's: such a recipe has no input.
        let pointer: (inout [String: Any]) -> Void = {
            $0["match"] = ["vendorId": "0x256F", "productId": "0xC654"]; $0["driver"] = "tdx-cadmouse"
            $0["has"] = ["pointer": true, "wheel": true]; $0["pairs"] = []; D.first("keys", ["canHold": false])(&$0)
        }
        let byDriver = RecipeError.badDevice("input", "a device with a pointer or a wheel is read by its driver, so the recipe can't say how to read it")
        #expect(D.error(pointer) == byDriver)
        #expect(D.error { pointer(&$0); $0.removeValue(forKey: "input") } == nil)
        // A2 review V3: `has` can't claim less than a known driver provides, and `input` is refused for a pointer driver
        // whatever `has` says.
        #expect(D.error { pointer(&$0); $0["has"] = ["wheel": true] } == .badDevice("has.pointer", "the driver tdx-cadmouse provides a pointer"))
        #expect(D.error { pointer(&$0); $0["has"] = ["pointer": true] } == .badDevice("has.wheel", "the driver tdx-cadmouse provides a wheel"))
        #expect(D.error { pointer(&$0); $0.removeValue(forKey: "has") } == .badDevice("has.pointer", "the driver tdx-cadmouse provides a pointer"))
        // Without a pointer driver, `has.wheel` alone still keeps `input` out (the driver check comes first, so name none).
        #expect(D.error { pointer(&$0); $0.removeValue(forKey: "driver"); $0["has"] = ["wheel": true] } == .needsDriver("wheel", at: "has.wheel"))
    }

    @Test func driversAcceptOnlyTheirOwnDevice() throws {
        #expect(D.error { $0["driver"] = "tdx-enterprise" } == .wrongDevice(driver: "tdx-enterprise", match: "0x1209:0x0001 page 0xFF00"))
        #expect(D.error(in: D.screen) { $0["driver"] = "tdx-cadmouse" } == .wrongDevice(driver: "tdx-cadmouse", match: "0x256F:0xC633"))
        // The receiver's driver opens only the vendor page.
        let receiver: (inout [String: Any]) -> Void = { $0["driver"] = "tdx-receiver"; $0.removeValue(forKey: "has"); $0["keys"] = [] }
        #expect(D.error(in: D.screen) { receiver(&$0); $0["match"] = ["vendorId": "0x256F", "productId": "0xC652"] }
                == .wrongDevice(driver: "tdx-receiver", match: "0x256F:0xC652"))
        #expect(D.error(in: D.screen) { receiver(&$0); $0["match"] = ["vendorId": "0x256F", "productId": "0xC652", "usagePage": "0xFF00"] } == nil)
        #expect(D.error { $0["driver"] = "Tdx" } == .badValue("driver", "Tdx"))
        // An unknown driver loads; the review sheet says so.
        #expect(try D.read(D.base.merging(["driver": "acme-screen"]) { $1 }).sensitivePoints.contains(.unknownDriver("acme-screen")))
    }

    @Test func partsThatNeedADriver() {
        #expect(D.error(in: D.screen) { $0.removeValue(forKey: "driver") } == .needsDriver("screen of 640×150", at: "has.screen"))
        #expect(D.error(in: D.screen) { var has = $0["has"] as! [String: Any]; var screen = has["screen"] as! [String: Any]
            screen["width"] = 641; has["screen"] = screen; $0["has"] = has } == .needsDriver("screen of 641×150", at: "has.screen"))
        #expect(D.error(in: D.screen) { $0["has"] = ($0["has"] as! [String: Any]).merging(["lights": ["ring", "lockKey"]]) { $1 } } == nil)
        #expect(D.error(in: D.screen) { $0["has"] = ($0["has"] as! [String: Any]).merging(["lights": ["ring", "disco"]]) { $1 } }
                == .needsDriver("light disco", at: "has.lights[1]"))
        #expect(D.error { $0["has"] = ["lights": ["ring"]] } == .needsDriver("light ring", at: "has.lights[0]"))
        #expect(D.error { $0["has"] = ["lights": ["ring", "ring"]]; $0["driver"] = "x" } == .duplicate("ring", at: "has.lights[1]"))
        #expect(D.error { $0["has"] = ["lights": ["Ring"]]; $0["driver"] = "x" } == .badValue("has.lights[0]", "Ring"))
        #expect(D.error(in: D.screen) { $0["has"] = ["pointer": true] } == .needsDriver("pointer", at: "has.pointer"))
        #expect(D.error(in: D.screen) { $0["has"] = ["wheel": true] } == .needsDriver("wheel", at: "has.wheel"))
        // A battery: from the driver, or from a battery part of input.
        #expect(D.error { $0["has"] = ["battery": true, "cap": ["axes": ["x", "y", "z", "pitch", "roll", "yaw"]]] } == .needsDriver("battery", at: "has.battery"))
        #expect(D.error { $0["has"] = ["battery": true, "cap": ["axes": ["x", "y", "z", "pitch", "roll", "yaw"]]]
            D.report(1) { $0["battery"] = ["byte": 3]; $0["minLength"] = 4 }(&$0) } == nil)
        // With an unknown driver everything that needs one counts as absent, and the recipe loads.
        #expect(D.error(in: D.screen) { $0["driver"] = "acme"; $0["has"] = ["battery": true, "lights": ["x"]]
            $0["keys"] = [] } == nil)
    }

    @Test func screenRules() {
        func screen(_ change: @escaping (inout [String: Any]) -> Void) -> RecipeError? {
            D.error(in: D.screen) { var has = $0["has"] as! [String: Any]; var s = has["screen"] as! [String: Any]
                change(&s); has["screen"] = s; $0["has"] = has }
        }
        func groups(_ value: [[String: Any]]) -> RecipeError? { screen { $0["groups"] = value } }
        #expect(groups([["x": 6, "y": 4, "rows": [[1, 2, 3], [7, 8, 9]]], ["x": 326, "y": 4, "rows": [[4, 5, 6], [10, 11, 13]]]])
                == .badDevice("has.screen.groups", "the cells must be numbered 1 to n (at most 64), each once"))
        #expect(groups([["x": 6, "y": 4, "rows": [[1, 2, 3], [7, 8, 9]]], ["x": 326, "y": 4, "rows": [[4, 5, 6], [10, 11, 11]]]])
                == .badDevice("has.screen.groups", "the cells must be numbered 1 to n (at most 64), each once"))
        #expect(groups([["x": 6, "y": 4, "rows": [[1, 2, 3], [7, 8, 9]]], ["x": 500, "y": 4, "rows": [[4, 5, 6], [10, 11, 12]]]])
                == .badDevice("has.screen.groups", "cell 5 lies outside the screen"))
        #expect(groups([["x": 6, "y": 4, "rows": [[1, 2, 3], [7, 8, 9]]], ["x": 280, "y": 4, "rows": [[4, 5, 6], [10, 11, 12]]]])
                == .badDevice("has.screen.groups", "cells 3 and 4 overlap"))
        #expect(groups([["x": 0, "y": 0, "rows": [[1, 2, 3, 4, 5, 6, 7]]]]) == .badDevice("has.screen.groups[0].rows[0]", "a row has 1 to 6 cells"))
        #expect(groups([]) == .badDevice("has.screen.groups", "a screen has 1 to 8 groups"))
        #expect(screen { $0["width"] = 0 } == .badValue("has.screen.width", "0"))
        #expect(screen { $0["cell"] = ["width": 100, "height": 68, "gapX": 257, "gapY": 6] } == .badValue("has.screen.cell.gapX", "257"))
        #expect(screen { $0.removeValue(forKey: "cell") } == .missing("has.screen.cell"))
    }

    @Test func keyRules() {
        func key(_ fields: [String: Any]) -> RecipeError? { D.error(D.first("keys", fields)) }
        #expect(key(["id": "key.1"]) == .badValue("keys[0].id", "key.1"))                 // no dots: it goes into a pair's name
        #expect(key(["id": "Key1"]) == .badValue("keys[0].id", "Key1"))
        #expect(key(["id": "key2"]) == .duplicate("key2", at: "keys[1].id"))
        #expect(key(["label": ""]) == .textLength("keys[0].label", min: 1, max: 24))
        #expect(key(["label": String(repeating: "x", count: 25)]) == .textLength("keys[0].label", min: 1, max: 24))
        #expect(key(["job": "macro"]) == .badValue("keys[0].job", "macro"))
        #expect(key(["does": String(repeating: "x", count: 121)]) == .textLength("keys[0].does", min: 1, max: 120))
        #expect(D.error { $0["keys"] = Array(repeating: ["id": "k", "label": "K"], count: 129) } == .tooMany("keys", max: 128))
        // Fields that belong to one job only.
        #expect(key(["job": "lock", "default": "builtin"]) == .badDevice("keys[0].default", "only a key with job “key” has one"))
        #expect(key(["job": "showScreen", "shows": "V1", "default": "none"]) == .badDevice("keys[0].default", "only a key with job “key” has one"))
        #expect(D.error(D.first("keys", ["job": "lock", "canHold": false])) == .badDevice("keys[0].default", "only a key with job “key” has one"))
        #expect(D.error(in: D.screen) { D.first("keys", ["does": "x"])(&$0) } == .badDevice("keys[0].does", "only a key with job “key” has one"))
        #expect(D.error(in: D.screen) { D.first("keys", ["modifier": true])(&$0) } == .badDevice("keys[0].modifier", "only a key with job “key” has one"))
        #expect(D.error(in: D.screen) { D.first("keys", ["assignable": true])(&$0) } == .badDevice("keys[0].assignable", "only a key with job “key” can be assigned"))
        #expect(D.error(in: D.screen) { D.first("keys", ["assignable": false])(&$0) } == nil)
        #expect(key(["assignable": false]) == nil)
        // A screen key needs a cell of the screen; each cell has one key; `shows` is unique.
        #expect(D.error(in: D.screen) { D.first("keys", ["cell": 13])(&$0) } == .badDevice("keys[0].cell", "the screen has no cell 13"))
        #expect(D.error(in: D.screen) { D.first("keys", ["cell": 2])(&$0) } == .badDevice("keys[1].cell", "another key is under cell 2"))
        #expect(D.error(in: D.screen) { $0["keys"] = [["id": "a", "label": "A", "job": "screenKey"]] } == .missing("keys[0].cell"))
        #expect(D.error(in: D.screen) { D.first("keys", ["job": "key"])(&$0) } == .badDevice("keys[0].cell", "only a key with job “screenKey” has one"))
        #expect(D.error(in: D.screen) { $0["keys"] = ($0["keys"] as! [[String: Any]]) + [["id": "v1b", "label": "V1", "job": "showScreen", "shows": "V1"]] }
                == .badDevice("keys[14].shows", "another key shows “V1”"))
        #expect(D.error(in: D.screen) { $0["keys"] = [["id": "v4", "label": "V4", "job": "showScreen", "shows": "V4"]] } == .badValue("keys[0].shows", "V4"))
        #expect(D.error(in: D.screen) { $0["keys"] = [["id": "v1", "label": "V1", "job": "showScreen"]] } == .missing("keys[0].shows"))
        #expect(key(["shows": "V1"]) == .badDevice("keys[0].shows", "only a key with job “showScreen” has one"))
        #expect(D.error { $0["keys"] = [["id": "a", "label": "A", "job": "screenKey", "cell": 1]]; $0["pairs"] = []; $0.removeValue(forKey: "input")
            $0.removeValue(forKey: "drawings"); $0["has"] = [:] } == .badDevice("keys[0].cell", "the device has no screen"))
    }

    @Test func canHoldNeedsABit() {
        #expect(D.error(D.first("keys", ["id": "key1", "canHold": true]))  == nil)
        #expect(D.error { D.first("keys", ["canHold": false])(&$0) } == .badDevice("pairs[0].first", "the key “key1” can't be held (it has no canHold)"))
        #expect(D.error { var keys = $0["keys"] as! [[String: Any]]; keys[2]["canHold"] = true; $0["keys"] = keys
            D.report(1) { $0["bits"] = [["key": "key1", "byte": 1, "bit": 0]] }(&$0) }
                == .badDevice("keys[2].canHold", "the key “key3” can only be held when a bits list of input reads it"))
        // A code alone is no bit: the device must report the release while another key is down.
        #expect(D.error { D.report(1) { $0["bits"] = nil; $0["code"] = ["byte": 1, "codes": [["key": "key1", "code": 1]]] }(&$0) }
                == .badDevice("keys[0].canHold", "the key “key1” can only be held when a bits list of input reads it"))
        #expect(D.error { $0.removeValue(forKey: "input"); $0["has"] = [:] }
                == .badDevice("keys[0].canHold", "the key “key1” can only be held when a bits list of input reads it"))
    }

    @Test func defaultsAndPairs() throws {
        func value(_ text: String) -> RecipeError? { D.error(D.first("keys", ["default": text])) }
        #expect(value("builtin") == nil && value("none") == nil && value("command:solidcraft.view.iso") == nil)
        #expect(value("command:") == .badDevice("keys[0].default", "“command:” is not allowed there"))
        #expect(value("layer:claude") == .badDevice("keys[0].default", "“layer:claude” is not allowed there"))
        #expect(value("provider") == .badDevice("keys[0].default", "“provider” is not allowed there"))
        #expect(value("provider:view.top") == .badDevice("keys[0].default", "“provider:view.top” is not allowed there"))
        #expect(value("key:CMD+K") == .badDevice("keys[0].default", "“key:CMD+K” is not allowed there"))
        #expect(value("shell:ls") == .badDevice("keys[0].default", "“shell:ls” is not allowed there"))
        #expect(value("open:file:///etc") == .badDevice("keys[0].default", "only an https link or an app's bundle id may be opened"))
        #expect(value("open:https://example.com/" + String(repeating: "a", count: 200)) == .textLength("keys[0].default", min: 1, max: 200))
        #expect(value("media:mute\u{202E}") == .badCharacter("keys[0].default"))
        func pair(_ fields: [String: Any]) -> RecipeError? { D.error(D.first("pairs", fields)) }
        #expect(pair(["run": "builtin"]) == .badDevice("pairs[0].run", "“builtin” is not allowed there"))
        #expect(pair(["run": "none"]) == .badDevice("pairs[0].run", "“none” is not allowed there"))
        #expect(pair(["run": "command:solidcraft.view.iso"]) == .badDevice("pairs[0].run", "“command:solidcraft.view.iso” is not allowed there"))
        #expect(pair(["run": "provider"]) == .badDevice("pairs[0].run", "“provider” is not allowed there"))
        #expect(pair(["second": "key1"]) == .badDevice("pairs[0].second", "a pair has two different keys"))
        #expect(pair(["second": "key9"]) == .badDevice("pairs[0].second", "the recipe has no key “key9”"))
        #expect(pair(["first": "nope"]) == .badDevice("pairs[0].first", "the recipe has no key “nope”"))
        #expect(D.error { $0["pairs"] = ($0["pairs"] as! [Any]) + ($0["pairs"] as! [Any]) } == .duplicate("key1+key2", at: "pairs[1]"))
        #expect(D.error { $0["pairs"] = Array(repeating: ["first": "key1", "second": "key2", "run": "media:mute"], count: 17) } == .tooMany("pairs", max: 16))
        // Sensitive: a keystroke to any named app (a device recipe has no app of its own), an open, a system action.
        var recipe = D.base
        D.first("keys", ["default": "key:cmd+q@com.apple.finder"])(&recipe)
        D.first("pairs", ["run": "system:lockMac"])(&recipe)
        var keys = recipe["keys"] as! [[String: Any]]; keys[1]["default"] = "open:https://example.com"; recipe["keys"] = keys
        #expect(try D.read(recipe).sensitivePoints == [
            .keystrokeToOtherApp(command: "key key1", keys: "cmd+q", target: "com.apple.finder"), .opensLink(command: "key key2", link: "https://example.com", host: "example.com", encrypted: true),
            .readsDevice(match: "0x1209:0x0001 page 0xFF00"), .systemAction(command: "pair key1+key2", action: .lockMac)])
    }

    @Test func inputRules() {
        func axis(_ fields: [String: Any]) -> RecipeError? {
            D.error(D.report(0) { var axes = $0["axes"] as! [[String: Any]]; axes[0].merge(fields) { $1 }; $0["axes"] = axes })
        }
        #expect(axis(["axis": "spin"]) == .badValue("input.reports[0].axes[0].axis", "spin"))
        #expect(axis(["axis": "y"]) == .duplicate("y", at: "input.reports[0].axes[1].axis"))
        #expect(axis(["size": 3]) == .badValue("input.reports[0].axes[0].size", "3"))
        #expect(axis(["byte": 64]) == .badValue("input.reports[0].axes[0].byte", "64"))
        #expect(axis(["byte": 62, "size": 4]) == .badDevice("input.reports[0].axes[0].byte", "the value runs past byte 63"))
        #expect(axis(["order": "middle"]) == .badValue("input.reports[0].axes[0].order", "middle"))
        #expect(axis(["full": 0]) == .badValue("input.reports[0].axes[0].full", "0"))
        #expect(axis(["size": 1, "full": 128]) == .badDevice("input.reports[0].axes[0].full", "128 does not fit 1 byte with a sign"))
        #expect(axis(["size": 1, "signed": false, "full": 255]) == nil)
        #expect(axis(["size": 2, "full": 32768]) == .badDevice("input.reports[0].axes[0].full", "32768 does not fit 2 bytes with a sign"))
        #expect(axis(["signed": "yes"]) == .wrongType("input.reports[0].axes[0].signed"))
        // Each cap axis exactly once, and no other.
        #expect(D.error { $0["has"] = ["cap": ["axes": ["x", "y", "z", "pitch", "roll"]]] } == .badDevice("input.reports[0].axes[5].axis", "the cap has no axis yaw"))
        #expect(D.error { $0["has"] = ["cap": ["axes": ["x", "y", "z", "pitch", "roll", "yaw"]]]
            D.report(0) { $0["axes"] = Array(($0["axes"] as! [[String: Any]]).prefix(5)) }(&$0) } == .badDevice("input", "no report reads the cap's axis yaw"))
        #expect(D.error { $0["has"] = ["cap": ["axes": ["x", "x"]]] } == .duplicate("x", at: "has.cap.axes[1]"))
        // Bits, codes, battery.
        #expect(D.error(D.report(1) { $0["bits"] = [["key": "key1", "byte": 1, "bit": 0], ["key": "key2", "byte": 1, "bit": 0]] }) == .duplicate("byte 1 bit 0", at: "input.reports[1].bits[1]"))
        #expect(D.error(D.report(1) { $0["bits"] = [["key": "key1", "byte": 1, "bit": 0], ["key": "key1", "byte": 1, "bit": 1]] }) == .duplicate("key1", at: "input.reports[1].bits[1].key"))
        #expect(D.error(D.report(1) { $0["bits"] = [["key": "key1", "byte": 1, "bit": 8]] }) == .badValue("input.reports[1].bits[0].bit", "8"))
        #expect(D.error(D.report(1) { $0["bits"] = [["key": "key1", "byte": 1, "bit": 0], ["key": "key9", "byte": 1, "bit": 1]] })
                == .badDevice("input.reports[1].bits[1].key", "the recipe has no key “key9”"))
        func code(_ value: [String: Any]) -> RecipeError? { D.error(D.report(1) { $0["code"] = value }) }
        #expect(code(["byte": 2, "codes": [["key": "key1", "code": 0]]]) == .badDevice("input.reports[1].code.codes[0].code", "0 is the release code"))
        #expect(code(["byte": 1, "release": 9, "codes": [["key": "key1", "code": 0]]]) == nil)
        #expect(code(["byte": 2, "codes": [["key": "key1", "code": 3], ["key": "key2", "code": 3]]]) == .duplicate("3", at: "input.reports[1].code.codes[1].code"))
        #expect(code(["byte": 2, "codes": [["key": "key1", "code": 3], ["key": "key1", "code": 4]]]) == .duplicate("key1", at: "input.reports[1].code.codes[1].key"))
        #expect(code(["byte": 2, "codes": []]) == .badDevice("input.reports[1].code.codes", "a code part has 1 to 256 codes"))
        #expect(D.error(D.report(1) { $0["battery"] = ["byte": 2, "max": 0] }) == .badValue("input.reports[1].battery.max", "0"))
        // Reports.
        #expect(D.error(D.report(1) { $0["id"] = 1 }) == .duplicate("1", at: "input.reports[1].id"))
        #expect(D.error(D.report(1) { $0["id"] = 256 }) == .badValue("input.reports[1].id", "256"))
        #expect(D.error(D.report(1) { $0["minLength"] = 65 }) == .badValue("input.reports[1].minLength", "65"))
        #expect(D.error { D.first("keys", ["canHold": false])(&$0); $0["pairs"] = []; D.report(1) { $0["bits"] = nil }(&$0) }
                == .badDevice("input.reports[1].id", "report 2 has no axes, bits, code or battery"))
        #expect(D.error { $0["input"] = ["reports": []] } == .badDevice("input.reports", "input has 1 to 16 reports"))
    }

    @Test func drawingRules() {
        func key(_ fields: [String: Any]) -> RecipeError? {
            D.error(D.drawing { var keys = $0["keys"] as! [[String: Any]]; keys[0] = ["key": "key1", "rect": [30, 150, 70, 30]].merging(fields) { $1 }; $0["keys"] = keys })
        }
        #expect(key(["key": "key9"]) == .badDevice("drawings[0].keys[0].key", "the recipe has no key “key9”"))
        #expect(key(["key": "key2"]) == .duplicate("key2", at: "drawings[0].keys[1].key"))
        #expect(key(["ellipse": [0, 0, 1, 1]]) == .badDevice("drawings[0].keys[0]", "a shape is exactly one of rect, ellipse or path"))
        #expect(key(["rect": [0, 0, 1]]) == .badDevice("drawings[0].keys[0].rect", "it is [x, y, width, height]"))
        #expect(key(["rect": [0, 0, 1, 9000]]) == .badValue("drawings[0].keys[0].rect[3]", "9000"))
        #expect(key(["rect": [0, 0, 1, 1.5]]) == .wrongType("drawings[0].keys[0].rect[3]"))
        #expect(key(["radius": 101]) == .badValue("drawings[0].keys[0].radius", "101"))
        #expect(key(["textSize": 3]) == .badValue("drawings[0].keys[0].textSize", "3"))
        #expect(key(["textRotation": 181]) == .badValue("drawings[0].keys[0].textRotation", "181"))
        #expect(key(["text": "1234567890123"]) == .textLength("drawings[0].keys[0].text", min: 1, max: 12))
        #expect(key(["name": String(repeating: "n", count: 41)]) == .textLength("drawings[0].keys[0].name", min: 1, max: 40))
        func detail(_ fields: [String: Any]) -> RecipeError? { D.error(D.drawing { $0["details"] = [fields] }) }
        #expect(detail(["ellipse": [0, 0, 4, 4], "radius": 2, "style": "line"]) == .badDevice("drawings[0].details[0].radius", "only a rect has a radius"))
        #expect(detail(["rect": [0, 0, 4, 4]]) == .missing("drawings[0].details[0].style"))
        #expect(detail(["rect": [0, 0, 4, 4], "style": "bold"]) == .badValue("drawings[0].details[0].style", "bold"))
        func path(_ text: String) -> RecipeError? { detail(["path": text, "style": "fine"]) }
        #expect(path("M 1 2 L 3 4 C 1 2 3 4 5 6 Z") == nil && path("M 1,2 L 3,4 Z") == nil && path("M 1 2 L -3 4") == nil)
        #expect(path("L 1 2") == .badDevice("drawings[0].details[0].path", "it does not start with M"))
        #expect(path("M 1 2 Q 3 4 5 6") == .badDevice("drawings[0].details[0].path", "“Q” is not M, L, C, Z or a whole number"))
        #expect(path("M 1 2 L 3.5 4") == .badDevice("drawings[0].details[0].path", "“3.5” is not M, L, C, Z or a whole number"))
        #expect(path("M 1 2 L 3 1e3") == .badDevice("drawings[0].details[0].path", "“1e3” is not M, L, C, Z or a whole number"))
        #expect(path("M 1 2 l 3 4") == .badDevice("drawings[0].details[0].path", "“l” is not M, L, C, Z or a whole number"))
        #expect(path("M 1 2 L 3") == .badDevice("drawings[0].details[0].path", "L has the wrong count of numbers"))
        #expect(path("M 1 2 C 1 2 3 4 5") == .badDevice("drawings[0].details[0].path", "C has the wrong count of numbers"))
        #expect(path("M 1 2 Z 3") == .badDevice("drawings[0].details[0].path", "Z has the wrong count of numbers"))
        #expect(path("M 1 2 L 9000 4") == .badDevice("drawings[0].details[0].path", "9000 is outside −4096…8192"))
        #expect(path("M 1 2 L -5000 4") == .badDevice("drawings[0].details[0].path", "-5000 is outside −4096…8192"))
        #expect(path("M 0 0" + String(repeating: " L 1 1", count: 1000)) == .badDevice("drawings[0].details[0].path", "a path has at most 2000 numbers"))
        #expect(path("M 0 0" + String(repeating: " L 1000 1000", count: 800)) == .textLength("drawings[0].details[0].path", min: 1, max: 8000))
        #expect(D.error(D.drawing { $0["details"] = Array(repeating: ["rect": [0, 0, 1, 1], "style": "fine"], count: 401) })
                == .tooMany("drawings[0].details", max: 400))
        // Every number in the drawings counts: at most 40,000 per recipe.
        let long = "M 0 0" + String(repeating: " L 1 1", count: 999)
        #expect(D.error(D.drawing { $0["details"] = Array(repeating: ["path": long, "style": "fine"], count: 21) })
                == .badDevice("drawings", "the drawings hold more than 40000 numbers"))
        #expect(D.error(D.drawing { $0["id"] = "Top" }) == .badValue("drawings[0].id", "Top"))
        #expect(D.error(D.drawing { $0["width"] = 4097 }) == .badValue("drawings[0].width", "4097"))
        #expect(D.error(D.drawing { $0.removeValue(forKey: "outline") }) == .missing("drawings[0].outline"))
        #expect(D.error { $0["drawings"] = ($0["drawings"] as! [Any]) + ($0["drawings"] as! [Any]) } == .duplicate("top", at: "drawings[1].id"))
        #expect(D.error { $0["drawings"] = Array(repeating: ($0["drawings"] as! [Any])[0], count: 5) } == .tooMany("drawings", max: 4))
    }

    @Test func settingsKeyRules() throws {
        #expect(D.error { $0["settingsKey"] = "other" } == .reservedSettingsKey("other"))
        #expect(D.error { $0["settingsKey"] = "3dconnexion-c633" } == .badValue("settingsKey", "3dconnexion-c633"))   // and reserved
        for key in ["spaceMouseEnterprise", "cadMouseProWireless", "spaceMouseWireless"] {
            #expect(D.error { $0["settingsKey"] = key } == .reservedSettingsKey(key))
            #expect(D.error(source: .builtIn) { $0["settingsKey"] = key; $0["id"] = "openorbital.example" } == nil)
        }
        #expect(D.error { $0["settingsKey"] = "Example" } == .badValue("settingsKey", "Example"))
        #expect(D.error { $0["settingsKey"] = "ex.ample" } == .badValue("settingsKey", "ex.ample"))
        #expect(D.error { $0["settingsKey"] = "e" + String(repeating: "x", count: 40) } == .badValue("settingsKey", "e" + String(repeating: "x", count: 40)))
    }

    @Test func translationRules() {
        func text(_ language: String, _ texts: [String: Any]) -> RecipeError? { D.error { $0["translations"] = [language: texts] } }
        #expect(text("nl", ["name": "Zes", "brand": "Voorbeeld", "key.key1.label": "T1", "key.key1.does": "Stuurt Escape.",
                            "drawing.top.key.key1.text": "een", "drawing.top.key.key6.name": "Toets zes"]) == nil)
        #expect(text("pt-BR", ["name": "Seis"]) == nil)
        #expect(text("NL", ["name": "x"]) == .badValue("translations", "NL"))
        // A language tag may carry a script (ruling of the language design, 2026-12-13).
        #expect(text("zh-Hant", ["name": "六鍵"]) == nil && text("zh-Hant-TW", ["name": "六鍵"]) == nil)
        #expect(text("ZH", ["name": "x"]) == .badValue("translations", "ZH"))
        #expect(text("zh-hant", ["name": "x"]) == .badValue("translations", "zh-hant") && text("zh-HANT", ["name": "x"]) == .badValue("translations", "zh-HANT"))
        #expect(text("nl", ["key.key9.label": "x"]) == .badDevice("translations.nl.key.key9.label", "the recipe has no such text to translate"))
        #expect(text("nl", ["drawing.top.key.key1.name": "x"])                 // key1 has no name of its own in the drawing
                == .badDevice("translations.nl.drawing.top.key.key1.name", "the recipe has no such text to translate"))
        #expect(text("nl", ["settingsKey": "x"]) == .badDevice("translations.nl.settingsKey", "the recipe has no such text to translate"))
        #expect(text("nl", ["key.key1.label": String(repeating: "x", count: 25)]) == .textLength("translations.nl.key.key1.label", min: 1, max: 24))
        #expect(text("nl", ["name": "a\u{0007}"]) == .badCharacter("translations.nl.name"))
        #expect(text("nl", ["name": 3]) == .wrongType("translations.nl.name"))
    }

    @Test func everyNewErrorHasASentence() {
        let errors: [RecipeError] = [.reservedSettingsKey("other"), .readsKeyboardOrMouse("0x1:0x2 page 0x0001"), .needsDriver("screen of 1×1", at: "has.screen"),
                                     .wrongDevice(driver: "tdx-enterprise", match: "0x1:0x2"), .badDevice("keys[0]", "it is wrong")]
        for error in errors { #expect(error.description.hasSuffix(".") && error.description.count > 20, "\(error)") }
        #expect(SensitivePoint.readsDevice(match: "0x1209:0x0001").description == "It reads the device 0x1209:0x0001.")
    }
}

/// Device recipes in the registry: unique `settingsKey` and match, and the lookups.
struct DeviceRecipeRegistryTests {
    typealias D = DeviceFixture

    static func other(_ change: (inout [String: Any]) -> Void) throws -> ValidatedRecipe {
        var recipe = D.base
        recipe["id"] = "com.example.other"; recipe["settingsKey"] = "exampleOther"
        recipe["match"] = ["vendorId": "0x1209", "productId": "0x0002"]
        change(&recipe)
        // A match without a usage page takes the whole device: such a recipe can't read input (A6 review, V2).
        if (recipe["match"] as? [String: Any])?["usagePage"] == nil {
            recipe.removeValue(forKey: "input"); recipe["pairs"] = []; D.first("keys", ["canHold": false])(&recipe)
        }
        return try D.read(recipe)
    }

    @Test func settingsKeyAndMatchAreUnique() throws {
        let registry = try RecipeRegistry([try D.read(D.base)])
        #expect(throws: RecipeError.alreadyLoaded("exampleSixKeys", at: "settingsKey")) { try registry.add(try Self.other { $0["settingsKey"] = "exampleSixKeys" }) }
        #expect(throws: RecipeError.alreadyLoaded("0x1209:0x0001", at: "match")) {
            try registry.add(try Self.other { $0["match"] = ["vendorId": "0x1209", "productId": "0x0001"] })
        }
        #expect(throws: RecipeError.alreadyLoaded("0x1209:0x0001 page 0xFF01", at: "match")) {   // the first names no page
            try RecipeRegistry([try Self.other { $0["match"] = ["vendorId": "0x1209", "productId": "0x0001"] }])
                .add(try Self.other { $0["id"] = "com.example.e"; $0["settingsKey"] = "e"
                    $0["match"] = ["vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF01"] })
        }
        // The same device twice only when both name their interface, and different ones.
        #expect(throws: RecipeError.alreadyLoaded("0x1209:0x0001 page 0xFF00", at: "match")) {
            try registry.add(try Self.other { $0["match"] = ["vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF00"] })
        }
        let paged = try RecipeRegistry([try Self.other { $0["match"] = ["vendorId": "0x1209", "productId": "0x0003", "usagePage": "0xFF00"] }])
        #expect(throws: RecipeError.alreadyLoaded("0x1209:0x0003 page 0xFF00", at: "match")) {
            try paged.add(try Self.other { $0["id"] = "com.example.b"; $0["settingsKey"] = "b"
                $0["match"] = ["vendorId": "0x1209", "productId": "0x0003", "usagePage": "0xFF00"] })
        }
        try paged.add(try Self.other { $0["id"] = "com.example.c"; $0["settingsKey"] = "c"
            $0["match"] = ["vendorId": "0x1209", "productId": "0x0003", "usagePage": "0xFF01"] })
        try paged.add(try Self.other { $0["id"] = "com.example.d"; $0["settingsKey"] = "d"
            $0["match"] = ["vendorId": "0x1209", "productId": "0x0003", "usagePage": "0xFF00", "usage": "0x0002"] })
        #expect(paged.devices.map(\.settingsKey) == ["exampleOther", "c", "d"])
        #expect(paged.device(vendorID: 0x1209, productID: 0x0003, usagePage: 0xFF01)?.settingsKey == "c")
        #expect(paged.device(vendorID: 0x1209, productID: 0x0003, usagePage: 0xFF00)?.settingsKey == "exampleOther")
        #expect(paged.device(vendorID: 0x1209, productID: 0x0003)?.settingsKey == "exampleOther")
        #expect(paged.device(vendorID: 0x1209, productID: 0x0003, usagePage: 0x0001) == nil)
    }

    @Test func lookupsSeeSwitchedOffDevicesButDriversDoNot() throws {
        let registry = try RecipeRegistry([try D.read(D.base), try Self.other { $0["driver"] = "acme" }], off: ["com.example.sixkeys"])
        #expect(registry.devices.map(\.settingsKey) == ["exampleOther"])
        #expect(registry.allDevices.map(\.settingsKey) == ["exampleSixKeys", "exampleOther"])
        #expect(registry.device(settingsKey: "exampleSixKeys")?.id == "com.example.sixkeys")
        #expect(registry.device(vendorID: 0x1209, productID: 0x0001)?.id == "com.example.sixkeys")
        #expect(registry.devices(driver: "acme").map(\.id) == ["com.example.other"])
        registry.setSwitchedOff(["com.example.other"])
        #expect(registry.devices(driver: "acme").isEmpty && registry.devices.map(\.id) == ["com.example.sixkeys"])
        // Device recipes are no modules.
        #expect(registry.modules.isEmpty && registry.apps.isEmpty)
    }
}
