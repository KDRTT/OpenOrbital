import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing

/// An icon set for tests (step B9), changed one field at a time.
enum IconFixture {
    static var base: [String: Any] { [
        "format": "openorbital.recipe", "kind": "icons", "formatVersion": 1, "id": "com.example.cad-icons", "name": "CAD Icons",
        "license": "ISC", "author": "Example Author", "source": "https://example.com/cad-icons", "prefix": "cad", "grid": 24,
        "icons": [
            ["name": "fillet", "paths": ["M4 20V10a6 6 0 0 1 6-6h10", "M4 20h16"], "tags": ["round", "edge"]],
            ["name": "hole", "paths": ["M12 12m-3 0a3 3 0 1 0 6 0a3 3 0 1 0-6 0"], "filled": [0]],
        ],
        "translations": ["nl": ["icon.fillet.tags": ["afronding", "rand"]]],
    ] }

    static func read(_ object: [String: Any], source: RecipeSource = .user) throws -> ValidatedRecipe {
        try RecipeValidator.read(RecipeFixture.data(object), source: source)
    }

    static func set(_ object: [String: Any] = base) throws -> IconSetRecipe { try #require(try read(object).iconSet) }

    /// The error a changed copy of `base` gives; nil when it is accepted.
    static func error(_ change: (inout [String: Any]) -> Void) -> RecipeError? {
        var recipe = base
        change(&recipe)
        do { _ = try read(recipe); return nil } catch { return error as? RecipeError }
    }

    /// The first icon with these fields changed (the others as in `base`'s first icon), alone in the set.
    static func icon(_ fields: [String: Any?]) -> (inout [String: Any]) -> Void {
        var icon: [String: Any] = ["name": "x", "paths": ["M1 2h3"]]
        for (key, value) in fields { icon[key] = value }       // nil removes the field
        return { [icon] in $0["icons"] = [icon]; $0["translations"] = nil }
    }

    /// The refusal of one path in a set, or nil.
    static func path(_ text: String) -> RecipeError? { error(icon(["paths": [text]])) }
}

/// Kind `icons`, format version 1 (docs/history/PLAN-open-platform.md, "Kind `icons`"): one refusal per rule of the contract.
struct IconSetRecipeTests {
    typealias F = IconFixture

    @Test func theFixtureIsAcceptedWithWhatItHolds() throws {
        let recipe = try F.read(F.base)
        #expect(recipe.sensitivePoints.isEmpty && recipe.risky.isEmpty)   // an icon is a picture
        #expect(recipe.app == nil && recipe.device == nil)
        let set = try #require(recipe.iconSet)
        #expect(set.prefix == "cad" && set.grid == 24 && set.license == "ISC" && set.source == "https://example.com/cad-icons")
        #expect(set.icons.map(\.name) == ["fillet", "hole"])
        #expect(set.icon(named: "hole")?.filled == [0] && set.icon(named: "fillet")?.tags == ["round", "edge"])
        #expect(set.translations == ["nl": ["fillet": ["afronding", "rand"]]])
        #expect(!RecipeValidator.laterKinds.contains("icons"))
    }

    @Test func theExampleFileLoads() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes/icons-1-example.openorbital-recipe")
        let set = try #require(try RecipeValidator.read(Data(contentsOf: file), source: .user).iconSet)
        #expect(set.prefix == "cad" && set.icons.count == 4 && set.translations["nl"]?["chamfer"] == ["afschuining", "rand"])
    }

    /// The guide's example is the fixture, and the paths it shows pass.
    @Test func theGuidesExamplesPass() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let guide = try String(contentsOf: root.appendingPathComponent("docs/recipes/icons.md"), encoding: .utf8)
        let start = try #require(guide.range(of: "```json\n"))
        let end = try #require(guide.range(of: "\n```", range: start.upperBound..<guide.endIndex))
        let example = try JSONSerialization.jsonObject(with: Data(guide[start.upperBound..<end.lowerBound].utf8)) as? NSDictionary
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(
            "Tests/Fixtures/recipes/icons-1-example.openorbital-recipe"))) as? NSDictionary
        #expect(example != nil && example == fixture)
        // The shapes turned into paths by hand.
        for path in ["M4 20L20 20", "M8 10L12 6L16 10", "M3 3h18v18h-18Z", "M9 12a3 3 0 1 0 6 0a3 3 0 1 0-6 0"] {
            #expect(guide.contains("`" + path + "`"), "\(path)")
            #expect(throws: Never.self, "\(path)") { _ = try IconPath.check(path) }
        }
    }

    @Test func optionalFieldsMayBeLeftOutAndUnknownOnesAreIgnored() throws {
        var recipe = F.base
        for key in ["author", "source", "grid", "translations"] { recipe[key] = nil }
        recipe["icons"] = [["name": "a", "paths": ["M1 1h2"], "categories": ["cad"], "keywords": 3]]
        recipe["categories"] = ["anything"]
        let set = try F.set(recipe)
        #expect(set.grid == 24 && set.source == nil && set.icons[0].filled.isEmpty && set.icons[0].tags.isEmpty)
    }

    @Test func licenceIsRequiredAndTheHeaderKeepsItsLimits() {
        #expect(F.error { $0["license"] = nil } == .missing("license"))
        #expect(F.error { $0["license"] = "" } == .textLength("license", min: 1, max: 80))
        #expect(F.error { $0["license"] = String(repeating: "a", count: 81) } == .textLength("license", min: 0, max: 80))
        #expect(F.error { $0["license"] = "MIT\u{202E}" } == .badCharacter("license"))
        #expect(F.error { $0["author"] = String(repeating: "a", count: 81) } == .textLength("author", min: 0, max: 80))
        #expect(F.error { $0["version"] = 2 } == .wrongType("version"))
        #expect(F.error { $0["id"] = "openorbital.icons" } == .reservedID("openorbital.icons"))
    }

    @Test func sourceIsAnHTTPSLinkOfAtMost200Characters() {
        #expect(F.error { $0["source"] = "http://example.com" } == .badValue("source", "http://example.com"))
        #expect(F.error { $0["source"] = "https://" } == .badValue("source", "https://"))
        #expect(F.error { $0["source"] = "file:///etc/passwd" } == .badValue("source", "file:///etc/passwd"))
        #expect(F.error { $0["source"] = "https://example.com/a b" } == .badValue("source", "https://example.com/a b"))
        #expect(F.error { $0["source"] = "https://exämple.com" } == .badValue("source", "https://exämple.com"))
        #expect(F.error { $0["source"] = "" } == .textLength("source", min: 1, max: 200))
        let long = "https://example.com/" + String(repeating: "a", count: 181)
        #expect(F.error { $0["source"] = long } == .textLength("source", min: 1, max: 200))
        #expect(F.error { $0["source"] = String(long.dropLast()) } == nil)
        #expect(F.error { $0["source"] = 1 } == .wrongType("source"))
    }

    @Test func prefixFollowsItsPatternAndIsNotReserved() {
        #expect(F.error { $0["prefix"] = nil } == .missing("prefix"))
        for bad in ["Cad", "1cad", "cad-icons", "cad.x", "", String(repeating: "a", count: 25)] {
            #expect(F.error { $0["prefix"] = bad } == .badValue("prefix", bad), "\(bad)")
        }
        #expect(F.error { $0["prefix"] = String(repeating: "a", count: 24) } == nil)
        for reserved in ["lucide", "openorbital", "line", "letters", "none"] {
            let error = F.error { $0["prefix"] = reserved }
            #expect(error == .reservedPrefix(reserved) && error?.code == "reserved-prefix" && error?.path == "prefix")
        }
    }

    @Test func gridIsOnly24WrittenAsAnInteger() throws {
        #expect(F.error { $0["grid"] = 12 } == .badValue("grid", "12"))
        #expect(F.error { $0["grid"] = "24" } == .wrongType("grid"))
        let text = String(decoding: RecipeFixture.data(F.base), as: UTF8.self)
        #expect(text.contains(#""grid":24"#))
        for written in [#""grid":24.0"#, #""grid":2.4e1"#] {
            let data = Data(text.replacingOccurrences(of: #""grid":24"#, with: written).utf8)
            #expect(throws: RecipeError.wrongType("grid")) { try RecipeValidator.read(data, source: .user) }
        }
    }

    @Test func iconsAreOneTo2000Objects() {
        #expect(F.error { $0["icons"] = nil } == .missing("icons"))
        #expect(F.error { $0["icons"] = [] } == .missing("icons[0]"))
        #expect(F.error { $0["icons"] = ["fillet"] } == .wrongType("icons[0]"))
        let many = (0...2000).map { ["name": "i\($0)", "paths": ["M1 1h1"]] }
        #expect(F.error { $0["icons"] = many; $0["translations"] = nil } == .tooMany("icons", max: 2000))
        #expect(F.error { $0["icons"] = Array(many.dropLast()); $0["translations"] = nil } == nil)
    }

    @Test func namesFollowTheirPatternAndAreUnique() {
        #expect(F.error(F.icon(["name": nil])) == .missing("icons[0].name"))
        for bad in ["Fillet", "-x", "a.b", "a_b", "a b", "", String(repeating: "a", count: 61)] {
            #expect(F.error(F.icon(["name": bad])) == .badValue("icons[0].name", bad), "\(bad)")
        }
        #expect(F.error(F.icon(["name": "0-" + String(repeating: "a", count: 58)])) == nil)
        #expect(F.error { $0["icons"] = [["name": "x", "paths": ["M1 1h1"]], ["name": "x", "paths": ["M1 1h1"]]] }
                == .duplicate("x", at: "icons[1].name"))
    }

    @Test func pathsAreOneTo32TextsOfOneTo4000Characters() {
        #expect(F.error(F.icon(["paths": nil])) == .missing("icons[0].paths"))
        #expect(F.error(F.icon(["paths": []])) == .missing("icons[0].paths[0]"))
        #expect(F.error(F.icon(["paths": "M1 1h1"])) == .wrongType("icons[0].paths"))
        #expect(F.error(F.icon(["paths": [1]])) == .wrongType("icons[0].paths[0]"))
        #expect(F.error(F.icon(["paths": Array(repeating: "M1 1h1", count: 17)])) == .tooMany("icons[0].paths", max: 16))
        #expect(F.error(F.icon(["paths": Array(repeating: "M1 1h1", count: 16)])) == nil)
        #expect(F.path("") == .textLength("icons[0].paths[0]", min: 1, max: 4000))
        let long = "M1 1" + String(repeating: " ", count: 3996)
        #expect(F.path(long) == nil)
        #expect(F.path(long + " ") == .textLength("icons[0].paths[0]", min: 1, max: 4000))
        // A grammar problem names the path and says why.
        let error = F.path("M1 1e3")
        #expect(error?.code == "bad-path" && error?.path == "icons[0].paths[0]")
        #expect(error?.description.contains("“e” can't be used in a path") == true)
    }

    @Test func aSetHasAtMost400000PathValues() throws {
        // 333 icons of 4 paths of 300 values and one of 4 paths of 100 (400,000), then one more value pair.
        let full = "M0 0" + String(repeating: " 1 1", count: 149), part = "M0 0" + String(repeating: " 1 1", count: 49)
        #expect(try IconPath.check(full) == 300 && IconPath.check(part) == 100)
        var icons: [[String: Any]] = (0..<333).map { ["name": "i\($0)", "paths": Array(repeating: full, count: 4)] }
        icons.append(["name": "last", "paths": Array(repeating: part, count: 4)])
        #expect(F.error { $0["icons"] = icons; $0["translations"] = nil } == nil)
        icons.append(["name": "more", "paths": ["M0 0"]])
        let error = F.error { $0["icons"] = icons; $0["translations"] = nil }
        #expect(error == .badPath("icons[334].paths[0]", "an icon set has at most 400000 path values"))
    }

    @Test func anIconHasAtMost1200PathValues() throws {
        let full = "M0 0" + String(repeating: " 1 1", count: 149)                     // 300 values
        #expect(F.error(F.icon(["paths": Array(repeating: full, count: 4)])) == nil)
        #expect(F.error(F.icon(["paths": Array(repeating: full, count: 4) + ["M0 0"]]))
                == .badPath("icons[0].paths[4]", "an icon has at most 1200 path values"))
        // The largest built-in icon is far below the cap.
        let most = try IconSet.lucide.icons.map { icon in
            try icon.paths.reduce(0) { $0 + (try IconPath.check($1.hasPrefix("F") ? String($1.dropFirst()) : $1)) }
        }.max()
        #expect(most == 193)
    }

    @Test func anIconHasAtMost27SubpathsAnd3Dots() {
        let ten = String(repeating: "M0 0h1", count: 10)
        #expect(F.error(F.icon(["paths": [ten, ten, String(repeating: "M0 0h1", count: 7)]])) == nil)
        #expect(F.error(F.icon(["paths": [ten, ten, String(repeating: "M0 0h1", count: 8)]]))
                == .badPath("icons[0].paths[2]", "an icon has at most 27 sub-paths (M or m)"))
        #expect(F.error(F.icon(["paths": ["M1 1zM2 2z", "M3 3L3 3"]])) == nil)
        #expect(F.error(F.icon(["paths": ["M1 1zM2 2z", "M3 3L3 3M4 4z"]]))
                == .badPath("icons[0].paths[1]", "an icon has at most 3 sub-paths that draw only a point"))
        // The reviewer's dots: 16 paths of "M1 1z" 150 times.
        #expect(F.error(F.icon(["paths": Array(repeating: String(repeating: "M1 1z", count: 150), count: 16)]))?.code == "bad-path")
    }

    @Test func filledNamesPathsOnceEach() {
        let two = ["M1 1h1", "M2 2h2"]
        #expect(F.error(F.icon(["paths": two, "filled": [1, 0]])) == nil)
        #expect(F.error(F.icon(["paths": two, "filled": []])) == .missing("icons[0].filled[0]"))
        #expect(F.error(F.icon(["paths": two, "filled": [2]])) == .badValue("icons[0].filled[0]", "2"))
        #expect(F.error(F.icon(["paths": two, "filled": [0, -1]])) == .badValue("icons[0].filled[1]", "-1"))
        #expect(F.error(F.icon(["paths": two, "filled": [0, 0]])) == .duplicate("0", at: "icons[0].filled"))
        #expect(F.error(F.icon(["paths": two, "filled": ["0"]])) == .wrongType("icons[0].filled[0]"))
        #expect(F.error(F.icon(["paths": two, "filled": [true]])) == .wrongType("icons[0].filled[0]"))
        #expect(F.error(F.icon(["paths": two, "filled": 0])) == .wrongType("icons[0].filled"))
        #expect(F.error(F.icon(["paths": Array(repeating: "M1 1h1", count: 16), "filled": Array(0...16)]))
                == .tooMany("icons[0].filled", max: 16))
    }

    @Test func tagsAreAtMost32WordsUnderTheTextRule() {
        #expect(F.error(F.icon(["tags": Array(repeating: "a", count: 33)])) == .tooMany("icons[0].tags", max: 32))
        #expect(F.error(F.icon(["tags": Array(repeating: "a", count: 32)])) == nil)
        #expect(F.error(F.icon(["tags": [""]])) == .textLength("icons[0].tags[0]", min: 1, max: 40))
        #expect(F.error(F.icon(["tags": ["a", String(repeating: "b", count: 41)]])) == .textLength("icons[0].tags[1]", min: 1, max: 40))
        #expect(F.error(F.icon(["tags": ["edge\u{2028}"]])) == .badCharacter("icons[0].tags[0]"))
        #expect(F.error(F.icon(["tags": [1]])) == .wrongType("icons[0].tags[0]"))
        #expect(F.error(F.icon(["tags": "edge"])) == .wrongType("icons[0].tags"))
        #expect(F.error(F.icon(["tags": ["afronding\u{200C}"]])) == nil)          // the joiners stay
    }

    @Test func translationsAreTagsOfIconsOfTheSet() throws {
        func with(_ value: Any) -> RecipeError? { F.error { $0["translations"] = value } }
        #expect(with(["nl-BE": ["icon.hole.tags": ["gat"]], "sr-Latn-RS": ["icon.fillet.tags": ["a"]]]) == nil)
        #expect(with("nl") == .wrongType("translations"))
        #expect(with(["NL": ["icon.hole.tags": ["gat"]]]) == .badValue("translations", "NL"))
        #expect(with(["nl": "gat"]) == .wrongType("translations.nl"))
        #expect(with(["nl": ["icon.nope.tags": ["x"]]]) == .badValue("translations.nl.icon.nope.tags", "icon.nope.tags"))
        #expect(with(["nl": ["name": "x"]]) == .badValue("translations.nl.name", "name"))
        #expect(with(["nl": ["icon.hole.label": ["x"]]]) == .badValue("translations.nl.icon.hole.label", "icon.hole.label"))
        #expect(with(["nl": ["icon.hole.tags": "gat"]]) == .wrongType("translations.nl.icon.hole.tags"))
        #expect(with(["nl": ["icon.hole.tags": Array(repeating: "g", count: 33)]]) == .tooMany("translations.nl.icon.hole.tags", max: 32))
        #expect(with(["nl": ["icon.hole.tags": [""]]]) == .textLength("translations.nl.icon.hole.tags[0]", min: 1, max: 40))
        #expect(with(["nl": ["icon.hole.tags": ["g\u{202E}"]]]) == .badCharacter("translations.nl.icon.hole.tags[0]"))
        var languages: [String: Any] = [:]
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for n in 0...40 { languages["x" + String(letters[n / 26]) + String(letters[n % 26])] = [String: Any]() }
        #expect(with(languages) == .tooMany("translations", max: 40))
        let keys = Dictionary(uniqueKeysWithValues: (0...2000).map { ("icon.k\($0).tags", ["x"]) })
        #expect(with(["nl": keys]) == .tooMany("translations.nl", max: 2000))
        // A name the file chose is cut and cleaned in the path.
        let long = "icon." + String(repeating: "q", count: 100) + "\u{202E}.tags"
        let error = try #require(with(["nl": [long: ["x"]]]))
        #expect(error.path.map { !RecipeText.breaksRule($0) && $0.unicodeScalars.count <= "translations.".count + 41 } == true)
    }

    @Test func refusalsQuoteAtMost40CleanedCharacters() throws {
        let long = String(repeating: "\u{202E}x", count: 300)
        for change in [F.icon(["name": long]), F.icon(["paths": ["M1 1 " + long]]), F.icon(["paths": ["M1 1L" + String(repeating: "1", count: 300)]]),
                       { (r: inout [String: Any]) in r["prefix"] = long }, { (r: inout [String: Any]) in r["source"] = "https://" + long }] {
            let error = try #require(F.error(change))
            #expect(!RecipeText.breaksRule(error.description), "\(error.code)")
            #expect(!error.description.contains(String(repeating: "1", count: 41)) && !error.description.contains(String(repeating: "x", count: 41)))
        }
    }

    // MARK: The registry

    @Test func aSecondSetWithTheSamePrefixIsRefused() throws {
        var other = F.base
        other["id"] = "com.example.other"
        let registry = try RecipeRegistry([try F.read(F.base)])
        #expect(throws: RecipeError.alreadyLoaded("cad", at: "prefix")) { try registry.add(try F.read(other)) }
        other["prefix"] = "cad2"
        try registry.add(try F.read(other))
        #expect(registry.iconSets.map(\.prefix) == ["cad", "cad2"])
        registry.setSwitchedOff(["com.example.cad-icons"])
        #expect(registry.iconSets.map(\.prefix) == ["cad2"])
        #expect(registry.apps.isEmpty && registry.devices.isEmpty && registry.modules.isEmpty)
    }

    // MARK: The widened `icon` pattern of kind `app`

    @Test func anAppCommandMayNameAnIconOfASet() {
        let F = RecipeFixture.self
        for good in ["house", "cad.fillet", "a.b", String(repeating: "a", count: 24) + "." + String(repeating: "b", count: 60), "x-1"] {
            #expect(F.error(F.command(["icon": good])) == nil, "\(good)")
        }
        for bad in ["Cad.fillet", "cad.", ".fillet", "cad.fillet.x", "1cad.x", "cad-x.y", String(repeating: "a", count: 25) + ".b",
                    "cad.Fillet", String(repeating: "b", count: 61), "line:house"] {
            #expect(F.error(F.command(["icon": bad])) == .badValue("commands[0].icon", bad), "\(bad)")
        }
        // A built block's `line:` name follows the same pattern.
        #expect(LayoutValidator.iconNamePattern == RecipeValidator.iconPattern)
    }
}
