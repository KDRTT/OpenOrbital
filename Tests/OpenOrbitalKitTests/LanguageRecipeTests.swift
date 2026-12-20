import Testing
import Foundation
@testable import OpenOrbitalCore

/// The language fixtures (Tests/Fixtures/recipes/language-1-*.openorbital-recipe).
enum LanguageFixture {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/recipes")
    static let root = folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The refusing fixtures sit in their own folder: every file at the top of Tests/Fixtures/recipes/ must load.
    static let refusedFolder = folder.appendingPathComponent("language-1-refused")

    static func data(_ name: String) -> Data { try! Data(contentsOf: folder.appendingPathComponent("language-1-\(name).openorbital-recipe")) }
    static func refused(_ name: String) -> Data {
        try! Data(contentsOf: refusedFolder.appendingPathComponent("language-1-\(name).openorbital-recipe"))
    }
    static func object(_ name: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: data(name)) as! [String: Any] }

    static func read(_ data: Data, source: RecipeSource = .user) throws -> ValidatedRecipe { try RecipeValidator.read(data, source: source) }
    static func read(_ name: String, source: RecipeSource = .user) throws -> ValidatedRecipe { try read(data(name), source: source) }

    static func error(_ data: Data) -> RecipeError? {
        do { _ = try read(data); return nil } catch { return error as? RecipeError }
    }

    static func error(_ name: String) -> RecipeError? { error(data(name)) }

    /// The built-in Claude recipe, which `language-1-nl-claude` translates.
    static var claude: ValidatedRecipe {
        try! RecipeValidator.read(Data(contentsOf: root.appendingPathComponent("Resources/Recipes/openorbital.claude.openorbital-recipe")),
                                  source: .builtIn)
    }

    /// A small English source table: what the generated `en.core` will give for these keys.
    static let english: [String: LanguageRecipe.Entry] = [
        "menu.quit": .text("Quit Open Orbital"),
        "settings.device.shared.connectedVia": .text("Connected · {transport}"),
        "settings.iconPicker.count": .plural([.one: "{count} icon", .other: "{count} icons"]),
        "device.tile.recipeOff": .text("{recipe} off"),
    ]

    /// The English table as a built-in recipe file (`lang.en.core`).
    static var englishFile: Data {
        var object = LanguageFixture.object("nl-core")
        object["id"] = "lang.en.core"; object["language"] = "en"; object["languageName"] = "English"; object["checked"] = nil
        object["texts"] = ["menu.quit": "Quit Open Orbital", "settings.device.shared.connectedVia": "Connected · {transport}",
                           "settings.iconPicker.count": ["one": "{count} icon", "other": "{count} icons"],
                           "device.tile.recipeOff": "{recipe} off"]
        return try! JSONSerialization.data(withJSONObject: object)
    }
}

/// Kind `language`, format version 1 (docs/history/DESIGN-languages.md, section 3): each check has a refusing fixture with its
/// stable code; installing and removing reach `Strings`; a hostile file never crashes and never writes a key it may not.
struct LanguageRecipeTests {
    typealias F = LanguageFixture

    // MARK: Accepted

    @Test func theDutchCoreFileIsAccepted() throws {
        let recipe = try F.read("nl-core")
        #expect(recipe.sensitivePoints == [.changesAppTexts(language: "nl")] && recipe.app == nil && recipe.device == nil && recipe.iconSet == nil)
        let language = try #require(recipe.language)
        #expect(language.id == "lang.nl.core" && language.language == "nl" && language.languageName == "Nederlands")
        #expect(language.isCore && language.plural == .oneOther && !language.rightToLeft && language.basedOn == "1.4.0")
        #expect(language.texts.count == 10 && language.checked == ["menu.quit": "ec0e22b0"])
        #expect(language.texts["settings.iconPicker.count"] == .plural([.one: "{count} icoon", .other: "{count} iconen"]))
        #expect(language.texts["menu.quit"] == .text("Stop Open Orbital"))
        #expect(!RecipeValidator.laterKinds.contains("language"))
    }

    @Test func aFileThatTranslatesABuiltInRecipeIsAccepted() throws {
        let language = try #require(try F.read("nl-claude").language)
        #expect(language.translates == "openorbital.claude" && !language.isCore && language.plural == .oneOther)
        #expect(language.lookupKey("command.claude.newchat.label") == "recipe:openorbital.claude:command.claude.newchat.label")
        // Every key it writes is a field the Claude recipe has.
        let english = LanguageRecipe.english(of: F.claude.recipe)
        #expect(try RecipeValidator.checkLanguage(language, english: english).isEmpty)
        #expect(Set(language.texts.keys).isSubset(of: Set(english.keys)))
    }

    @Test func aTagWithAScriptAndARegionIsAccepted() throws {
        var object = F.object("nl-core")
        object["language"] = "zh-Hant-TW"; object["id"] = "lang.zh-Hant-TW.core"; object["plural"] = "none"
        object["texts"] = ["menu.quit": "結束 Open Orbital", "settings.iconPicker.count": ["other": "{count} 個圖示"]]
        object["checked"] = nil
        let language = try #require(try F.read(RecipeFixture.data(object)).language)
        #expect(language.language == "zh-Hant-TW" && language.plural == .none)
        // Arabic: six forms, right to left.
        object["language"] = "ar"; object["id"] = "lang.ar.core"; object["plural"] = "arabic"; object["direction"] = "rtl"
        object["texts"] = ["settings.iconPicker.count": ["zero": "لا أيقونات", "one": "أيقونة", "two": "أيقونتان",
                                                         "few": "{count} أيقونات", "many": "{count} أيقونة", "other": "{count} أيقونة"]]
        let arabic = try #require(try F.read(RecipeFixture.data(object)).language)
        #expect(arabic.rightToLeft && arabic.plural == .arabic)
        #expect(try RecipeValidator.checkLanguage(arabic, english: F.english).isEmpty)
    }

    @Test func unknownFieldsAreIgnoredAsForEveryKind() throws {
        var object = F.object("nl-core")
        object["comment"] = "for the translator"
        object["future"] = ["anything": [1, 2, 3]]
        #expect(try F.read(RecipeFixture.data(object)).language?.texts.count == 10)
    }

    // MARK: Refused, one fixture per check

    static let refusals: [(fixture: String, code: String, path: String?)] = [
        ("tag", "bad-value", "language"),
        ("id", "language-id", "id"),
        ("translates", "bad-value", "translates"),
        ("direction", "bad-value", "direction"),
        ("family", "bad-value", "plural"),
        ("plural-forms", "bad-plural", "texts.settings.iconPicker.count"),
        ("plural-in-recipe", "bad-plural", "texts.command.claude.newchat.label"),
        ("placeholder", "bad-placeholder", "texts.settings.device.shared.connectedVia"),
        ("placeholder-name", "bad-placeholder", "texts.settings.device.shared.connectedVia"),
        ("placeholder-bomb", "bad-placeholder", "texts.device.tile.recipeOff"),
        ("text-rule", "bad-character", "texts.menu.quit"),
        ("invisible", "bad-character", "texts.menu.quit"),
        ("markup", "markup", "texts.menu.quit"),
        ("length", "text-length", "texts.menu.quit"),
        ("field-length", "text-length", "texts.command.claude.newchat.label"),
        ("key", "bad-text-key", "texts.Menu quit"),
        ("recipe-key-in-core", "bad-text-key", "texts.recipe:openorbital.claude:name"),
        ("core-key-in-recipe", "not-translatable", "texts.menu.quit"),
        ("too-many", "too-many", "texts"),
        ("empty", "missing", "texts"),
        ("language-name", "text-length", "languageName"),
        ("checked", "bad-value", "checked.menu.quit"),
    ]

    @Test func eachCheckHasARefusingFixtureWithItsStableCode() throws {
        for (fixture, code, path) in Self.refusals {
            let error = try #require(F.error(F.refused(fixture)), "\(fixture) was accepted")
            #expect(error.code == code, "\(fixture): \(error.code)")
            #expect(error.path == path, "\(fixture): \(error.path ?? "nil")")
            // The sentence is safe to show: cleaned, and it quotes at most 40 characters of the file.
            #expect(!RecipeText.sentenceBreaksRule(error.description), "\(fixture)")
            #expect(error.description.hasSuffix("."), "\(fixture): \(error.description)")
        }
        // Every refusing fixture in the folder is in the list.
        let names = try FileManager.default.contentsOfDirectory(atPath: F.refusedFolder.path)
            .filter { $0.hasPrefix("language-1-") }
            .map { String($0.dropFirst("language-1-".count).dropLast(".openorbital-recipe".count)) }
        #expect(Set(names) == Set(Self.refusals.map(\.fixture)))
    }

    @Test func theSizeAndDepthCapsOfTheContractHold() {
        // 2 MB: made here, not kept as a fixture.
        var object = F.object("nl-core")
        object["texts"] = ["menu.quit": "Stop", "settings.padding.x": String(repeating: "a", count: 2 * 1024 * 1024)]
        #expect(F.error(RecipeFixture.data(object))?.code == "too-big")
        // Nested deeper than 16.
        var nested: Any = "x"
        for _ in 0..<20 { nested = ["other": nested] }
        object["texts"] = ["settings.iconPicker.count": nested]
        #expect(F.error(RecipeFixture.data(object))?.code == "too-deep")
        // A plural form that is not a text.
        object["texts"] = ["settings.iconPicker.count": ["one": ["x"], "other": "y"]]
        #expect(F.error(RecipeFixture.data(object)) == .wrongType("texts.settings.iconPicker.count.one"))
    }

    @Test func aRecipeFieldKeepsItsOwnLimit() {
        #expect(RecipeValidator.recipeFieldLimit("command.claude.newchat.hint") == 6)
        #expect(RecipeValidator.recipeFieldLimit("command.claude.newchat.label") == 40)
        #expect(RecipeValidator.recipeFieldLimit("key.esc.label") == 24)
        #expect(RecipeValidator.recipeFieldLimit("drawing.top.key.esc.text") == 12)
        #expect(RecipeValidator.recipeFieldLimit("name") == 80)
        for key in ["command..label", "command.x.run", "module", "app", "key.Esc.label", "drawing.top.key.esc.path", "id"] {
            #expect(RecipeValidator.recipeFieldLimit(key) == nil, "\(key)")
        }
    }

    @Test func placeholdersAreReadStrictly() {
        #expect(RecipeValidator.placeholderNames("Connected · {transport}") == ["transport"])
        #expect(RecipeValidator.placeholderNames("{a} and {a}, {{literal}} }}") == ["a", "a"])
        for bad in ["{", "}", "{}", "{Name}", "{a b}", "{a", "a}", "{a{b}}", "{" + String(repeating: "a", count: 25) + "}"] {
            #expect(RecipeValidator.placeholderNames(bad) == nil, "\(bad)")
        }
        #expect(RecipeValidator.placeholderNames("{" + String(repeating: "a", count: 24) + "}")?.count == 1)
        #expect(!RecipeValidator.hasMarkup("a < b, 3<4"))
        for markup in ["<b>", "</i>", "**bold**", "`code`", "[link](https://x)"] { #expect(RecipeValidator.hasMarkup(markup), "\(markup)") }
    }

    // MARK: Against the English

    @Test func againstTheEnglishTheSamePlaceholdersAndForms() throws {
        let core = try #require(try F.read("nl-core").language)
        // Extra keys are dropped, not refused.
        let extra = try RecipeValidator.checkLanguage(core, english: F.english)
        #expect(extra == Set(core.texts.keys).subtracting(F.english.keys))
        let placeholders = try #require(try F.read("english-placeholders").language)
        #expect(throws: RecipeError.badLanguage("texts.settings.device.shared.connectedVia",
                                                .placeholderMismatch(has: ["verbinding"], english: ["transport"]))) {
            try RecipeValidator.checkLanguage(placeholders, english: F.english)
        }
        let plural = try #require(try F.read("english-plural").language)
        #expect(throws: RecipeError.badLanguage("texts.settings.iconPicker.count", .pluralMismatch(englishIsPlural: true))) {
            try RecipeValidator.checkLanguage(plural, english: F.english)
        }
        // `one` may leave out {count}; `other` may not.
        var object = F.object("nl-core")
        object["texts"] = ["settings.iconPicker.count": ["one": "één icoon", "other": "{count} iconen"]]
        let one = try #require(try F.read(RecipeFixture.data(object)).language)
        #expect(try RecipeValidator.checkLanguage(one, english: F.english).isEmpty)
        object["texts"] = ["settings.iconPicker.count": ["one": "{count} icoon", "other": "iconen"]]
        let other = try #require(try F.read(RecipeFixture.data(object)).language)
        #expect(throws: RecipeError.self) { try RecipeValidator.checkLanguage(other, english: F.english) }
        // A plural object where the English is one text.
        object["texts"] = ["menu.quit": ["one": "Stop", "other": "Stop"]]
        let wrong = try #require(try F.read(RecipeFixture.data(object)).language)
        #expect(throws: RecipeError.badLanguage("texts.menu.quit", .pluralMismatch(englishIsPlural: false))) {
            try RecipeValidator.checkLanguage(wrong, english: F.english)
        }
    }

    /// The English of every refusal sentence of this kind passes the kind's own text checks, so the English table that is
    /// generated from the code (`lang.en.core`) loads.
    @Test func everyEnglishRefusalSentencePassesTheTextChecks() throws {
        let source = try String(contentsOf: F.root.appendingPathComponent("Sources/OpenOrbitalCore/RecipeValidator+Language.swift"), encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: #"tr\("(error\.recipe\.language\.[A-Za-z]+)", "((?:[^"\\]|\\.)*)""#)
        let matches = pattern.matches(in: source, range: NSRange(source.startIndex..., in: source))
        #expect(matches.count == 15)
        for match in matches {
            let key = String(source[Range(match.range(at: 1), in: source)!])
            let english = String(source[Range(match.range(at: 2), in: source)!])
            #expect(throws: Never.self, "\(key)") { try RecipeValidator.checkText(english, path: key, limit: RecipeValidator.maxText) }
            #expect(throws: Never.self, "\(key)") { _ = try RecipeValidator.textLimit(key, core: true, path: key) }
        }
    }

    /// Core keys of the stage B designs start with `recipe.` and are core keys like any other.
    @Test func coreKeysStartingWithRecipeDotAreCoreKeys() throws {
        var object = F.object("nl-core")
        object["texts"] = ["recipe.claude.name": "Claude", "recipe.solidcraft.context.sheetMetal": "Plaatwerk"]
        object["checked"] = nil
        #expect(try F.read(RecipeFixture.data(object)).language?.texts.count == 2)
        #expect(!LanguageRecipe.lookupKey(recipe: "openorbital.claude", field: "name").hasPrefix("recipe."))
    }

    @Test func languageRefusalCodesNeverChange() {
        let refusals: [LanguageRefusal] = [.idMismatch(expected: "x"), .badKey, .notTranslatable, .pluralCategories(.polish), .pluralNotAllowed,
                                           .pluralMismatch(englishIsPlural: true), .badPlaceholder, .tooManyPlaceholders,
                                           .placeholderMismatch(has: [], english: ["a"]), .markup, .blank, .englishCore, .englishVariant("en-GB"),
                                           .wrongFamily(.polish, language: "nl", expected: [.oneOther])]
        #expect(refusals.map(\.code) == ["language-id", "bad-text-key", "not-translatable", "bad-plural", "bad-plural", "plural-mismatch",
                                         "bad-placeholder", "bad-placeholder", "placeholder-mismatch", "markup", "blank-text", "english-core", "english-variant", "wrong-plural-family"])
        for refusal in refusals {
            let error = RecipeError.badLanguage("texts.a.b", refusal)
            #expect(error.code == refusal.code && error.path == "texts.a.b" && error.description.hasSuffix("."), "\(error.description)")
        }
        // The sentence about placeholders shows braces as braces.
        #expect(RecipeError.badLanguage("texts.a.b", .placeholderMismatch(has: ["name"], english: ["transport"])).description
                == "The translation of texts.a.b has {name} where the English has {transport}.")
    }

    // MARK: Installing

    @Test func anAddedFileIsInstalledSwitchedOffAndRemovedWithoutARestart() throws {
        let strings = Strings(systemLanguages: ["nl-BE"])
        let registry = RecipeRegistry(strings: strings)
        #expect(strings.text("menu.quit", english: "Quit Open Orbital") == "Quit Open Orbital")
        let nl = try F.read("nl-core")
        registry.setUserRecipes([nl])
        #expect(strings.language == "nl")
        #expect(strings.text("menu.quit", english: "Quit Open Orbital") == "Stop Open Orbital")
        #expect(strings.text("settings.device.shared.connectedVia", english: "Connected · {transport}", ["transport": "USB"]) == "Verbonden · USB")
        #expect(strings.plural("settings.iconPicker.count", count: PluralOperands(3), one: "{count} icon", other: "{count} icons") == "3 iconen")
        #expect(strings.tables.map(\.origin) == [.added])
        // Switched off: English again; on: Dutch again.
        registry.setSwitchedOff([nl.id])
        #expect(strings.tables.isEmpty && strings.text("menu.quit", english: "Quit") == "Quit")
        registry.setSwitchedOff([])
        #expect(strings.text("menu.quit", english: "Quit") == "Stop Open Orbital")
        // Removed.
        registry.setUserRecipes([])
        #expect(strings.tables.isEmpty && strings.language == "en")
    }

    @Test func aBuiltInFileLoadsWithTheBuiltInsAndAnAddedOneWithItsIdIsReadFirst() throws {
        let strings = Strings(systemLanguages: ["nl"])
        let builtIn = try F.read("nl-core", source: .builtIn)
        let registry = RecipeRegistry(loader: { ([builtIn], []) }, strings: strings)
        #expect(registry.problems.isEmpty)
        #expect(strings.tables.map(\.origin) == [.builtIn] && strings.tables.map(\.id) == ["lang.nl.core"])
        #expect(strings.text("menu.quit", english: "Quit") == "Stop Open Orbital")
        // An added file with the same id loads beside it (no clash) and wins per key.
        var object = F.object("nl-core")
        object["texts"] = ["menu.quit": "Open Orbital afsluiten"]
        object["checked"] = nil
        registry.setUserRecipes([try F.read(RecipeFixture.data(object))])
        #expect(registry.problems.isEmpty && registry.setAsideRecipes.isEmpty)
        #expect(strings.text("menu.quit", english: "Quit") == "Open Orbital afsluiten")
        #expect(strings.text("settings.tabs.device", english: "Device") == "Apparaat")
        // Switching the added one off never switches the built-in one off.
        registry.setSwitchedOff(["lang.nl.core"])
        #expect(strings.text("menu.quit", english: "Quit") == "Stop Open Orbital")
        #expect(registry.languages.map(\.id) == ["lang.nl.core"])
    }

    @Test func aCoreFileIsCheckedAgainstTheEnglishSourceWhenThereIsOne() throws {
        let strings = Strings(systemLanguages: ["nl"])
        let english = try F.read(F.englishFile, source: .builtIn)
        let registry = RecipeRegistry(loader: { ([english], []) }, strings: strings)
        registry.setUserRecipes([try F.read("english-placeholders")])
        #expect(strings.tables.isEmpty, "the English source is never installed; the refused file neither")
        #expect(registry.problems.map(\.code) == ["unreadable"])
        // Keys the English lacks are dropped from the installed table.
        registry.setUserRecipes([try F.read("nl-core")])
        #expect(registry.problems.isEmpty)
        let table = try #require(strings.tables.first)
        #expect(Set(table.texts.keys) == ["menu.quit", "settings.device.shared.connectedVia", "device.tile.recipeOff"])
        #expect(Set(table.plurals.keys) == ["settings.iconPicker.count"])
    }

    @Test func aRecipeTranslationWaitsForItsRecipeAndStaysInItsNamespace() throws {
        let strings = Strings(systemLanguages: ["nl"])
        let registry = RecipeRegistry(strings: strings)
        // A language is chosen by its core table; the recipe's table follows it.
        let core = try F.read("nl-core")
        registry.setUserRecipes([core, try F.read("nl-claude")])
        #expect(strings.tables.map(\.id) == ["lang.nl.core"], "Claude is not loaded yet")
        try registry.add(F.claude)
        let key = LanguageRecipe.lookupKey(recipe: "openorbital.claude", field: "command.claude.newchat.label")
        #expect(strings.text(key, english: "New chat") == "Nieuwe chat")
        #expect(strings.text("recipe:openorbital.claude:name", english: "Claude") == "Claude")
        // Every installed key is the recipe's.
        let claude = try #require(strings.tables.first { $0.id == "lang.nl.openorbital.claude" })
        #expect(claude.texts.count == 14 && claude.texts.keys.allSatisfy { $0.hasPrefix("recipe:openorbital.claude:") })
        #expect(strings.text("menu.quit", english: "Quit") == "Stop Open Orbital")
        // Its English check: a placeholder the label does not have is refused, and nothing is installed.
        var object = F.object("nl-claude")
        object["texts"] = ["command.claude.newchat.label": "Nieuwe {chat}"]
        registry.setUserRecipes([core, try F.read(RecipeFixture.data(object))])
        #expect(strings.tables.map(\.id) == ["lang.nl.core"] && registry.problems.map(\.code) == ["unreadable"])
    }

    // MARK: Hostile files

    /// Random damage to a good file: the validator never crashes, and whatever it accepts writes only its own keys.
    @Test func damagedFilesNeverCrashAndNeverWriteOtherKeys() throws {
        let bases = [F.data("nl-core"), F.data("nl-claude")]
        var generator = LanguageDamage(seed: 0x5EED)
        let insert: [[UInt8]] = [Array("\u{202E}".utf8), Array("\u{2066}".utf8), Array("\u{200B}".utf8), Array("{".utf8), Array("}".utf8),
                                 Array("{{".utf8), Array("recipe:".utf8), Array("\"x\":{\"one\":\"a\"},".utf8), Array("[".utf8), Array("\\u0000".utf8)]
        for round in 0..<400 {
            var bytes = [UInt8](bases[round % 2])
            for _ in 0..<(1 + Int(generator.next() % 4)) {
                let at = Int(generator.next() % UInt64(bytes.count))
                switch generator.next() % 3 {
                case 0: bytes[at] = UInt8(truncatingIfNeeded: generator.next())
                case 1: bytes.insert(contentsOf: insert[Int(generator.next() % UInt64(insert.count))], at: at)
                default: bytes.remove(at: at)
                }
            }
            guard let language = try? RecipeValidator.read(Data(bytes), source: .user).language else { continue }
            for (key, entry) in language.texts {
                if language.isCore { #expect(!key.contains(":"), "\(key)") }
                else { #expect(RecipeValidator.recipeFieldLimit(key) != nil, "\(key)") }
                let texts: [String] = switch entry { case .text(let text): [text]; case .plural(let forms): Array(forms.values) }
                for text in texts { #expect(!RecipeText.breaksRule(text) && RecipeValidator.placeholderNames(text) != nil) }
            }
            let table = language.table(origin: .added)
            #expect(table.texts.keys.allSatisfy { language.isCore ? !$0.contains(":") : $0.hasPrefix("recipe:" + language.translates + ":") })
        }
    }

    @Test func aTableThatSkippedTheValidatorStillCannotHideOrReorderText() {
        let strings = Strings(systemLanguages: ["nl"])
        strings.install(LanguageTable(id: "lang.nl.core", language: "nl", texts: ["menu.quit": "Stop\u{202E}Orbital\u{2066}"]))
        #expect(strings.text("menu.quit", english: "Quit") == "Stop\u{FFFD}Orbital\u{FFFD}")
    }

    // MARK: The review sheet

    @Test func theReviewSheetSaysLanguageWhatItTranslatesAndHowManyTexts() throws {
        let core = RecipeReview.make(.recipe(try F.read("nl-core")), source: .file(name: "nl.openorbital-recipe", arrival: .folder))
        let lines = ReviewText.lines(core, text: KeysTable.text).joined(separator: "\n")
        #expect(core.symbol == .language)
        #expect(lines.contains("A language file changes the texts Open Orbital shows."), "\(lines)")
        #expect(lines.contains("Language") && lines.contains("Nederlands") && lines.contains("Open Orbital's own texts"))
        #expect(lines.contains("10 texts") && lines.contains("Made for version"))
        #expect(!lines.contains("⟨"), "a key without text: \(lines)")
        #expect(core.groups.map(\.kind) == [.attention], "its one point, and no \"What it does\" row about keys")

        // A recipe translation: the recipe's name when it is loaded, and the texts it does not use.
        var object = F.object("nl-claude")
        var texts = object["texts"] as! [String: Any]
        texts["command.claude.gone.label"] = "Weg"
        object["texts"] = texts
        let file = try F.read(RecipeFixture.data(object))
        var context = ReviewContext()
        context.loadedRecipe = { $0 == "openorbital.claude" ? F.claude : nil }
        let claude = ReviewText.lines(RecipeReview.make(.recipe(file), source: .file(name: "c.openorbital-recipe", arrival: .folder),
                                                        context: context), text: KeysTable.text).joined(separator: "\n")
        #expect(claude.contains("Claude") && claude.contains("openorbital.claude") && claude.contains("15 texts"), "\(claude)")
        #expect(claude.contains("1 not used") && claude.contains("command.claude.gone.label"), "\(claude)")
        let waiting = ReviewText.lines(RecipeReview.make(.recipe(file), source: .file(name: "c.openorbital-recipe", arrival: .folder)),
                                       text: KeysTable.text).joined(separator: "\n")
        #expect(waiting.contains("not added: used once it is"), "\(waiting)")
    }

    @Test func anUpdateListsTheTextsItAddsRemovesAndChanges() throws {
        let approved = try F.read("nl-core")
        var object = F.object("nl-core")
        var texts = object["texts"] as! [String: Any]
        texts["menu.quit"] = "Open Orbital afsluiten"
        texts["settings.tabs.cap"] = nil
        texts["settings.tabs.keys"] = "Toetsen"
        object["texts"] = texts
        object["version"] = "2"
        let update = try F.read(RecipeFixture.data(object))
        let diff = RecipeDiff.between(approved: approved, update: update)
        #expect(diff.textsAdded == ["settings.tabs.keys"] && diff.textsRemoved == ["settings.tabs.cap"] && diff.textsChanged == ["menu.quit"])
        #expect(!diff.otherChanged && !diff.contentUnchanged)
        var context = ReviewContext()
        context.approved = { $0 == approved.id ? approved : nil }
        let lines = ReviewText.lines(RecipeReview.make(.recipe(update), source: .file(name: "nl.openorbital-recipe", arrival: .folder),
                                                       context: context), text: KeysTable.text).joined(separator: "\n")
        #expect(lines.contains("settings.tabs.keys") && lines.contains("settings.tabs.cap") && lines.contains("menu.quit"), "\(lines)")
        #expect(!lines.contains("⟨"), "\(lines)")
    }
}

/// A small deterministic generator for the damage test.
private struct LanguageDamage {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
