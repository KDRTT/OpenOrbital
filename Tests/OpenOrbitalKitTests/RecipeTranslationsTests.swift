import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit

/// Stage C, section 3 ("`translations` inside recipes"): an app recipe's own translations, as a device recipe has them. The
/// validator's rules, the lookup behind a language file, and the review sheet, which must mention every text.
@MainActor
struct RecipeTranslationsTests {
    typealias F = LanguageFixture
    nonisolated static let fixture = RecipeModuleFixture.file("Tests/Fixtures/recipes/app-1-translations.openorbital-recipe")
    static let id = "com.example.robotarm-nl-recipe"

    static func object() -> [String: Any] { try! JSONSerialization.jsonObject(with: fixture) as! [String: Any] }
    static func recipe(_ translations: Any? = nil, _ change: (inout [String: Any]) -> Void = { _ in }) throws -> ValidatedRecipe {
        var object = object()
        if let translations { object["translations"] = translations }
        change(&object)
        return try RecipeFixture.read(object)
    }
    static func error(_ translations: Any) -> RecipeError? {
        do { _ = try recipe(translations); return nil } catch { return error as? RecipeError }
    }

    // MARK: The validator

    @Test func theFixtureIsRead() throws {
        let app = try #require(try RecipeValidator.read(Self.fixture, source: .user).app)
        #expect(app.translations.keys.sorted() == ["de", "nl"])
        #expect(app.translations["nl"]?["command.robotarm.home.label"] == "Thuis" && app.translations["nl"]?.count == 6)
        #expect(app.name == "Robot Arm" && app.commands[0].label == "Home", "the recipe's own texts stay")
        #expect(try Self.recipe { $0["translations"] = nil }.app?.translations == [:])
        #expect(try Self.recipe { $0["translations"] = NSNull() }.app?.translations == [:])
    }

    /// Every check of the field has a refusal: the same as a device recipe's, and as a language file's for one key.
    @Test func everyRuleRefuses() throws {
        func nl(_ key: String, _ text: Any) -> RecipeError? { Self.error(["nl": [key: text]]) }
        #expect(Self.error("nl") == .wrongType("translations"))
        #expect(Self.error(["nl": "Thuis"]) == .wrongType("translations.nl"))
        for tag in ["NL", "nl_BE", "zh-hant", "n", "", "nl-be"] { #expect(Self.error([tag: ["name": "x"]]) == .badValue("translations", tag)) }
        #expect(Self.error(["zh-Hant": ["name": "x"], "pt-BR": ["name": "y"]]) == nil)
        // Only texts the recipe has: never an id, an action or a symbol, nor a field of another recipe or kind.
        for key in ["id", "command.robotarm.home.run", "command.robotarm.home.symbol", "command.robotarm.gone.label", "command.robotarm.grip.hint",
                    "block.robotarm.gone.label", "brand", "key.esc.label", "app", "", "recipe:openorbital.claude:name"] {
            #expect(nl(key, "x")?.code == "not-translatable", "\(key)")
        }
        #expect(throws: RecipeError.self) { try Self.recipe(["nl": ["detail": "x"]]) { $0["detail"] = nil } }
        // The text rules of the text it replaces.
        #expect(nl("name", 3) == .wrongType("translations.nl.name") && nl("name", ["one": "x"]) == .wrongType("translations.nl.name"))
        #expect(nl("name", "") == .textLength("translations.nl.name", min: 1, max: 80))
        for (key, limit) in [("name", 80), ("summary", 120), ("detail", 120), ("command.robotarm.home.label", 40), ("command.robotarm.home.hint", 6),
                             ("block.robotarm.grip.label", 40)] {
            #expect(nl(key, String(repeating: "x", count: limit)) == nil, "\(key)")
            guard case .textLength(_, 1, limit)? = nl(key, String(repeating: "x", count: limit + 1)) else { Issue.record("\(key) is not limited to \(limit)"); continue }
        }
        for bad in ["\u{202E}", "\u{2066}", "\u{200B}", "\u{0007}", "\n", "\u{2028}", "\u{AD}"] {
            #expect(nl("name", "Ro" + bad + "bot") == .badCharacter("translations.nl.name"))
        }
        // The counts.
        let letters = (97...122).map { String(UnicodeScalar($0)!) }
        let tags = letters.flatMap { a in letters.map { a + $0 } }
        func languages(_ n: Int) -> [String: Any] { Dictionary(uniqueKeysWithValues: tags.prefix(n).map { ($0, ["name": "x"]) }) }
        #expect(Self.error(languages(40)) == nil && Self.error(languages(41)) == .tooMany("translations", max: 40))
        #expect(Self.error(["nl": Dictionary(uniqueKeysWithValues: (0...1000).map { ("k\($0)", "x") })]) == .tooMany("translations.nl", max: 1000))
    }

    @Test func theFirstRefusalIsAlwaysTheSame() {
        let bad: [String: Any] = ["fr": ["nope": "x"], "de": ["nope": "x", "also": "y"], "nl": ["name": ""]]
        let first = Self.error(bad)
        #expect(first?.path == "translations.de.also")
        for _ in 0..<20 { #expect(Self.error(bad) == first) }
    }

    @Test func aRefusalNeverRepeatsHiddenText() throws {
        let error = try #require(Self.error(["nl": ["name\u{202E}" + String(repeating: "x", count: 200): "x"]]))
        #expect(error.path.map { !RecipeText.breaksRule($0) && $0.unicodeScalars.count <= "translations.".count + 41 } == true)
        #expect(!RecipeText.sentenceBreaksRule(error.description))
    }

    // MARK: The lookup

    static func registry(_ recipes: [ValidatedRecipe], system: [String] = ["nl-BE"]) -> (RecipeRegistry, Strings) {
        let strings = Strings(systemLanguages: system)
        let registry = RecipeRegistry(loader: { (Recipes.builtIn, []) }, strings: strings)
        registry.setUserRecipes(recipes)
        return (registry, strings)
    }

    @Test func theRecipesOwnTextsShowBehindALanguageFile() throws {
        let robot = try RecipeValidator.read(Self.fixture, source: .user)
        let (registry, strings) = Self.registry([robot])
        func home() -> (label: String, hint: String?, name: String, grip: String) {
            RecipeRegistry.$override.withValue(registry) {
                let module = ModuleCatalog.module(withID: "robotarm")!
                return (module.shownLabel(module.commands[0]), module.shownHint(module.commands[0]), module.shownName, module.shownLabel(module.blocks[0]))
            }
        }
        // Open Orbital itself is not in Dutch: the recipe's Dutch makes nothing Dutch.
        #expect(strings.language == "en" && strings.languages.isEmpty && home() == ("Home", "Home", "Robot Arm", "Gripper"))
        registry.setUserRecipes([robot, try F.read("nl-core")])
        #expect(home() == ("Thuis", "Thuis", "Robotarm", "Grijper"), "nl-BE finds the recipe's nl")
        // The language file wins, text by text (ruling 1).
        registry.setUserRecipes([robot, try F.read("nl-core"), try RecipeTextsTests.dutch(Self.id, ["command.robotarm.home.label": "Ruststand"])])
        #expect(home() == ("Ruststand", "Thuis", "Robotarm", "Grijper"))
        // The device's keys say the same, and run what they ran.
        let snapshot = RecipeModule.snapshot(of: registry, modules: [])
        #expect(snapshot.keys["robotarm.home"]?.face.label == "Ruststand" && snapshot.keys["robotarm.grip"]?.face.label == "Grijpen")
        #expect(snapshot.keys["robotarm.stop"]?.face.label == "Stop", "a text it leaves out stays the recipe's")
        #expect(snapshot.commands["robotarm.home"]?.run == robot.app?.commands[0].run)
        strings.setPreference("en")
        #expect(home() == ("Home", "Home", "Robot Arm", "Gripper"))
    }

    // MARK: The review sheet

    static func sheet(_ recipe: ValidatedRecipe, approved: ValidatedRecipe? = nil, language: String = "en") -> [String] {
        var context = ReviewContext(approved: { $0 == approved?.id ? approved : nil })
        context.shownLanguage = { language }
        return ReviewText.lines(RecipeReview.make(.recipe(recipe), source: .file(name: "r.openorbital-recipe", arrival: .folder), context: context),
                                text: StageBText.english)
    }

    @Test func theSheetCountsEveryLanguageAndQuotesTheOneYouRead() throws {
        let robot = try RecipeValidator.read(Self.fixture, source: .user)
        let english = Self.sheet(robot).joined(separator: "\n")
        #expect(english.contains("Translations") && english.contains("6 texts") && english.contains("1 text") && !english.contains("⟨"), "\(english)")
        #expect(english.contains("de") && english.contains("“Grundstellung”"))
        // Read in Dutch (or Flemish): every Dutch text beside the one it replaces; German stays counted.
        for language in ["nl", "nl-BE"] {
            let dutch = Self.sheet(robot, language: language)
            for (_, text) in robot.app!.translations["nl"]! { #expect(dutch.contains { $0.contains("Shows “\(text)” instead of") }, "\(text)") }
            #expect(dutch.contains { $0.contains("Shows “Thuis” instead of “Home”") })
            // German in the list to open, not in place.
                let closed = try #require(dutch.firstIndex { $0.contains("▸ All texts (1)") }), german = try #require(dutch.firstIndex { $0.contains("Shows “Grundstellung”") })
                #expect(german > closed)
        }
        #expect(!Self.sheet(try Self.recipe { $0["translations"] = nil }).joined().contains("Translations"))
    }

    /// No text of the shown language is ever left out, whatever the size.
    @Test func aLongListIsQuotedWhole() throws {
        let commands: [[String: Any]] = (0..<200).map { ["id": "robotarm.c\($0)", "label": "C\($0)", "symbol": "star", "run": "media:mute"] }
        let texts = Dictionary(uniqueKeysWithValues: (0..<200).map { ("command.robotarm.c\($0).label", "Vertaald \($0)") })
        let recipe = try Self.recipe(["nl": texts]) { $0["commands"] = commands; $0["blocks"] = nil }
        let lines = Self.sheet(recipe, language: "nl")
        for i in 0..<200 { #expect(lines.contains { $0.contains("Shows “Vertaald \(i)” instead of “C\(i)”") }) }
        #expect(Self.sheet(recipe, language: "fr").contains { $0.contains("200 texts") && $0.contains("and 195 more") })
    }

    /// An update that changes only, or also, a translation says so: never "no change", never only the other changes.
    @Test func anUpdateNamesChangedTranslations() throws {
        let approved = try RecipeValidator.read(Self.fixture, source: .user)
        var texts = Self.object()["translations"] as! [String: [String: String]]
        texts["nl"]!["command.robotarm.home.label"] = "Typ uw wachtwoord"
        texts["nl"]!["command.robotarm.mute.label"] = "Stil"
        texts["nl"]!["summary"] = nil
        texts["de"] = nil
        texts["fr"] = ["name": "Bras"]
        let only = try Self.recipe(texts)
        let diff = RecipeDiff.between(approved: approved, update: only)
        #expect(diff.translationsChanged == [
            .init(language: "de", set: [], removed: ["command.robotarm.home.label"]), .init(language: "fr", set: ["name"], removed: []),
            .init(language: "nl", set: ["command.robotarm.home.label", "command.robotarm.mute.label"], removed: ["summary"])])
        #expect(!diff.contentUnchanged && !diff.otherChanged)
        let also = try Self.recipe(texts) { object in
            var commands = object["commands"] as! [[String: Any]]
            commands[4]["label"] = "Silence"
            object["commands"] = commands
        }
        for update in [only, also] {
            let english = Self.sheet(update, approved: approved).joined(separator: "\n")
            #expect(english.contains("“Typ uw wachtwoord”") && english.contains("“Bras”") && english.contains("1 removed"), "\(english)")
            #expect(Self.sheet(update, approved: approved, language: "nl").contains { $0.contains("Shows “Typ uw wachtwoord” instead of “Home”") })
        }
        #expect(RecipeDiff.between(approved: approved, update: approved).contentUnchanged)
    }

    @Test func aDeviceRecipesTranslationsAreOnItsSheetToo() throws {
        let device = try RecipeValidator.read(RecipeModuleFixture.file("Tests/Fixtures/recipes/device-1-sixkeys.openorbital-recipe"), source: .user)
        let lines = Self.sheet(device, language: "nl")
        #expect(lines.contains { $0.contains("Shows “Zes toetsen” instead of") }, "\(lines)")
    }

    // MARK: Icon sets

    @Test func anIconSetIsSearchedInTheLanguageShown() throws {
        let set = try #require(try RecipeValidator.read(RecipeModuleFixture.file("Tests/Fixtures/recipes/icons-1-example.openorbital-recipe"), source: .user).iconSet)
        let word = try #require(set.translations["nl"]?["chamfer"]?.first)
        let library = IconLibrary(sets: [set])
        #expect(library.search(word, in: set, language: "en").isEmpty)
        #expect(library.search(word, in: set, language: "nl-BE").map(\.name) == [set.prefix + ".chamfer"])
        #expect(library.search("chamfer", in: set, language: "nl").first?.name == set.prefix + ".chamfer")
    }

    // MARK: Format version 2

    /// A mode's name can be translated by the recipe itself; the sheet shows it, and version 1 has no such text.
    @Test func aModesNameIsTranslatedByTheRecipe() throws {
        var object = try JSONSerialization.jsonObject(with: RecipeModuleFixture.file("Tests/Fixtures/recipes/app-2-robotarm.openorbital-recipe")) as! [String: Any]
        object["translations"] = ["nl": ["context.teach.label": "Aanleren"]]
        let recipe = try RecipeFixture.read(object)
        let teach = try #require(recipe.app?.contexts.first { $0.id == "teach" })
        let (registry, strings) = Self.registry([recipe, try F.read("nl-core")])
        #expect(strings.language == "nl" && recipe.app?.shownLabel(teach, registry: registry) == "Aanleren")
        #expect(recipe.app?.shownLabel(teach, registry: registry, shippedOnly: true) == teach.label)
        #expect(Self.sheet(recipe, language: "nl").contains { $0.contains("Shows “Aanleren” instead of “\(teach.label)”") })
        #expect(Self.error(["nl": ["context.teach.label": "Aanleren"]])?.code == "not-translatable")
    }
}
