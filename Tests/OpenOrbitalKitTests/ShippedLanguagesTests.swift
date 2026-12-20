import Testing
import Foundation
import AppKit
@testable import OpenOrbitalCore

/// Stage C, step 10: tests over every language file the app ships (`Resources/Languages/`). They read the folder, so a
/// language added later (`nl.core.openorbital-recipe`, `nl.<recipe>.openorbital-recipe`) is checked without an edit here.
/// Only English ships when this was written; every test passes with that alone.
enum Shipped {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var languagesFolder: URL { root.appendingPathComponent("Resources/Languages") }
    static var recipesFolder: URL { root.appendingPathComponent("Resources/Recipes") }
    static var contextFolder: URL { root.appendingPathComponent("Languages/context") }

    struct File { var name: String; var data: Data }

    static func files(in folder: URL) -> [File] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix("." + RecipeValidator.fileExtension) }.sorted()
        return names.map { File(name: $0, data: (try? Data(contentsOf: folder.appendingPathComponent($0))) ?? Data()) }
    }

    /// Each shipped language file as the validator reads it, or the refusal.
    static func languageFiles() -> [(name: String, result: Result<LanguageRecipe, Error>)] {
        files(in: languagesFolder).map { file in
            do {
                guard let language = try RecipeValidator.read(file.data, source: .builtIn).language else { throw RecipeError.unknownKind("not a language") }
                return (file.name, .success(language))
            } catch { return (file.name, .failure(error)) }
        }
    }

    static func languages() -> [(name: String, language: LanguageRecipe)] {
        languageFiles().compactMap { if case .success(let language) = $0.result { ($0.name, language) } else { nil } }
    }

    static func coreFiles() -> [(name: String, language: LanguageRecipe)] { languages().filter { $0.language.isCore } }
    static func recipeFiles() -> [(name: String, language: LanguageRecipe)] { languages().filter { !$0.language.isCore } }

    /// The English table (the generated `en.core`).
    static func english() throws -> LanguageRecipe {
        try #require(coreFiles().first { $0.language.language == "en" }?.language, "Resources/Languages has no English core file")
    }

    /// The built-in recipes, by id.
    static func builtInRecipes() -> [String: ValidatedRecipe] {
        var out: [String: ValidatedRecipe] = [:]
        for file in files(in: recipesFolder) {
            if let recipe = try? RecipeValidator.read(file.data, source: .builtIn) { out[recipe.recipe.header.id] = recipe }
        }
        return out
    }

    /// The context list of what a language file translates: `core.json`, or `<recipe id>.json` for a recipe; nil when there is none.
    static func context(translates: String) -> [String: [String: Any]]? {
        let url = contextFolder.appendingPathComponent(translates + ".json")
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return nil }
        return object
    }

    // MARK: Limits

    /// The text with its placeholders taken out (a width cannot be known for a value that comes later) and doubled braces
    /// as one.
    static func shown(_ text: String) -> String {
        text.replacingOccurrences(of: "\\{[a-z][A-Za-z0-9]*\\}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "{{", with: "{").replacingOccurrences(of: "}}", with: "}")
    }

    static let weights: [String: NSFont.Weight] = ["ultralight": .ultraLight, "thin": .thin, "light": .light, "regular": .regular,
                                                   "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy, "black": .black]

    /// A context `limit.font` such as "system 16 semibold" (the renderer draws device texts with the system font, `TitleFitter`).
    static func font(_ spec: String) -> NSFont? {
        let parts = spec.split(separator: " ").map(String.init)
        guard parts.count >= 2, parts[0] == "system", let size = Double(parts[1]), size > 0 else { return nil }
        let name = parts.count > 2 ? parts[2] : "regular"
        guard parts.count <= 3, let weight = weights[name] else { return nil }
        return NSFont.systemFont(ofSize: CGFloat(size), weight: weight)
    }

    static func width(_ text: String, font: NSFont) -> Double { Double((text as NSString).size(withAttributes: [.font: font]).width) }

    /// The texts of one entry: the text, or one per plural form.
    static func forms(_ entry: LanguageRecipe.Entry) -> [(form: String, text: String)] {
        switch entry {
        case .text(let text): [("", text)]
        case .plural(let forms): forms.map { ($0.key.rawValue, $0.value) }.sorted { $0.0 < $1.0 }
        }
    }

    /// Every translated text against the `limit` of its context entry (`chars`, or `widthPx` at `font`). Returns how many
    /// limits were looked at and what went wrong, one readable line each.
    static func limitProblems(texts: [String: LanguageRecipe.Entry], context: [String: [String: Any]]) -> (checked: Int, problems: [String]) {
        var checked = 0
        var problems: [String] = []
        for key in texts.keys.sorted() {
            guard let entry = texts[key], let limit = context[key]?["limit"] as? [String: Any] else { continue }
            let chars = (limit["chars"] as? NSNumber)?.intValue
            let widthPx = (limit["widthPx"] as? NSNumber)?.doubleValue
            if chars == nil && widthPx == nil { problems.append("\(key): the limit has neither chars nor widthPx"); continue }
            checked += 1
            var font: NSFont?
            if widthPx != nil {
                font = (limit["font"] as? String).flatMap(Self.font)
                if font == nil { problems.append("\(key): widthPx needs a font such as \"system 16 semibold\", got \(String(describing: limit["font"]))"); continue }
            }
            for (form, text) in forms(entry) {
                let name = form.isEmpty ? key : "\(key) (\(form))"
                let visible = shown(text)
                if let chars, visible.count > chars { problems.append("\(name): \(visible.count) characters, the limit is \(chars): \(text)") }
                if let widthPx, let font {
                    let measured = width(visible, font: font)
                    if measured > widthPx { problems.append("\(name): \(Int(measured.rounded(.up))) px wide, the limit is \(Int(widthPx)): \(text)") }
                }
            }
        }
        return (checked, problems)
    }

    /// What `LanguageRecipe.english(of:)` must list for a recipe, read from the recipe's own JSON (not through the model).
    static func expectedFields(of data: Data) throws -> [String: String] {
        let top = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var out: [String: String] = [:]
        func put(_ key: String, _ value: Any?) { if let text = value as? String, !text.isEmpty { out[key] = text } }
        put("name", top["name"])
        switch top["kind"] as? String {
        case "app":
            put("summary", top["summary"]); put("detail", top["detail"])
            for case let command as [String: Any] in top["commands"] as? [Any] ?? [] {
                guard let id = command["id"] as? String else { continue }
                put("command.\(id).label", command["label"]); put("command.\(id).hint", command["hint"])
            }
            for case let block as [String: Any] in top["blocks"] as? [Any] ?? [] {
                guard let kind = block["kind"] as? String else { continue }
                put("block.\(kind).label", block["label"])
            }
            if (top["formatVersion"] as? Int ?? 1) >= 2 {
                for case let context as [String: Any] in top["contexts"] as? [Any] ?? [] {
                    guard let id = context["id"] as? String else { continue }
                    put("context.\(id).label", context["label"])
                }
            }
        case "device":
            put("brand", top["brand"])
            for case let key as [String: Any] in top["keys"] as? [Any] ?? [] {
                guard let id = key["id"] as? String else { continue }
                put("key.\(id).label", key["label"]); put("key.\(id).does", key["does"])
            }
            for case let drawing as [String: Any] in top["drawings"] as? [Any] ?? [] {
                guard let drawingID = drawing["id"] as? String else { continue }
                for case let key as [String: Any] in drawing["keys"] as? [Any] ?? [] {
                    guard let id = key["key"] as? String else { continue }
                    put("drawing.\(drawingID).key.\(id).name", key["name"]); put("drawing.\(drawingID).key.\(id).text", key["text"])
                }
            }
        default: break
        }
        return out
    }
}

struct ShippedLanguagesTests {
    typealias S = Shipped

    // MARK: Every file validates

    @Test func englishShipsAndIsTheOnlyCoreFileWithoutATranslator() throws {
        let english = try S.english()
        #expect(english.isCore && english.id == "lang.en.core")
        #expect(english.texts.count > 1000)
    }

    @Test func everyShippedFileIsALanguageFileTheValidatorAccepts() {
        let all = S.languageFiles()
        #expect(!all.isEmpty)
        for (name, result) in all {
            if case .failure(let error) = result { Issue.record("\(name): \(error)") }
        }
    }

    @Test func aFileAndItsIdStartWithTheLanguageTagAndTheIdEndsWithWhatItTranslates() {
        for (name, language) in S.languages() {
            let tag = language.language
            #expect(language.id.hasPrefix("lang.\(tag)."), "\(name): the id \(language.id) starts with lang.\(tag).")
            #expect(language.id.hasSuffix(language.isCore ? ".core" : language.translates), "\(name): the id \(language.id) ends with what it translates")
            #expect(name.hasPrefix(tag + "."), "\(name): a file starts with its language tag \(tag)")
        }
    }

    // MARK: Core files against the English

    @Test func everyCoreTranslationHasTheEnglishsPlaceholdersAndPluralForm() throws {
        let english = try S.english()
        for (name, language) in S.coreFiles() where language.language != "en" {
            for key in language.texts.keys.sorted() {
                var single = language
                single.texts = [key: language.texts[key]!]
                do { _ = try RecipeValidator.checkLanguage(single, english: english.texts) } catch { Issue.record("\(name): \(key): \(error)") }
                // The same, said in the test: plural keys are plural in both, plain keys plain.
                switch (language.texts[key], english.texts[key]) {
                case (.text(let text)?, .text(let source)?):
                    #expect(RecipeValidator.placeholderNames(text).map(Set.init) == RecipeValidator.placeholderNames(source).map(Set.init),
                            "\(name): \(key) has other placeholders than the English")
                case (.plural?, .plural?), (_, nil): break
                case (.text?, .plural?): Issue.record("\(name): \(key) is plural in the English and plain here")
                case (.plural?, .text?): Issue.record("\(name): \(key) is plain in the English and plural here")
                case (nil, _): break
                }
            }
        }
    }

    @Test func noCoreTranslationHasAKeyTheEnglishLacks() throws {
        let english = try S.english()
        for (name, language) in S.coreFiles() where language.language != "en" {
            let extra = language.texts.keys.filter { english.texts[$0] == nil }.sorted()
            #expect(extra.isEmpty, "\(name) has keys the English lacks: \(extra.prefix(5))")
            let dropped = try RecipeValidator.checkLanguage(language, english: english.texts)
            #expect(dropped.isEmpty, "\(name): checkLanguage drops \(dropped.sorted().prefix(5))")
        }
    }

    // MARK: Context

    @Test func everyKeyOfTheEnglishTableHasAContextEntry() throws {
        let english = try S.english()
        let context = try #require(S.context(translates: "core"), "Languages/context/core.json is missing or unreadable")
        let missing = english.texts.keys.filter { context[$0] == nil }.sorted()
        #expect(missing.isEmpty, "\(missing.count) key(s) have no context entry: \(missing.prefix(5))")
    }

    @Test func everyShippedTranslationRespectsTheLimitsOfTheContext() throws {
        var checked = 0
        for (name, language) in S.languages() {
            guard let context = S.context(translates: language.translates) else { continue }
            let result = S.limitProblems(texts: language.texts, context: context)
            checked += result.checked
            #expect(result.problems.isEmpty, "\(name): \(result.problems.prefix(5))")
        }
        if checked == 0 { print("[shipped languages] no context entry sets a limit (chars or widthPx) yet: nothing was measured") }
    }

    // The checker itself, on made-up data: a limit that is set is held, in characters and in pixels.

    @Test func theCharacterLimitIsHeldForEveryPluralForm() {
        let context: [String: [String: Any]] = ["a.b": ["limit": ["chars": 5]], "a.c": ["limit": ["chars": 10]]]
        let texts: [String: LanguageRecipe.Entry] = ["a.b": .text("abcdef"), "a.c": .plural([.one: "{count} icon", .other: "{count} iconen en meer"])]
        let result = S.limitProblems(texts: texts, context: context)
        #expect(result.checked == 2 && result.problems.count == 2)
        #expect(result.problems[0].hasPrefix("a.b: 6 characters"))
        #expect(result.problems[1].hasPrefix("a.c (other): 15 characters"))
        // A placeholder counts for nothing: its value comes later.
        #expect(S.limitProblems(texts: ["a.b": .text("abc{name}")], context: context).problems.isEmpty)
    }

    @Test func theWidthLimitIsMeasuredWithTheRenderersFont() throws {
        let font = try #require(S.font("system 16 semibold"))
        let wide = S.width("Show the Music screen", font: font)
        let context: [String: [String: Any]] = ["d.x": ["limit": ["font": "system 16 semibold", "widthPx": Int(wide) + 2]],
                                                "d.y": ["limit": ["font": "system 16 semibold", "widthPx": Int(wide) - 20]]]
        let texts: [String: LanguageRecipe.Entry] = ["d.x": .text("Show the Music screen"), "d.y": .text("Show the Music screen")]
        let result = S.limitProblems(texts: texts, context: context)
        #expect(result.checked == 2 && result.problems.count == 1 && result.problems[0].hasPrefix("d.y: "))
        // The renderer's own measure (TitleFitter) is the system font, semibold.
        let renderer = NSFont.systemFont(ofSize: 16, weight: .semibold)
        #expect(S.width("Music", font: font) == S.width("Music", font: renderer))
    }

    @Test func aWidthWithoutAFontOrALimitWithoutANumberIsReported() {
        let context: [String: [String: Any]] = ["a.b": ["limit": ["widthPx": 100]], "a.c": ["limit": ["font": "system 12"]],
                                                "a.d": ["limit": ["font": "serif 12", "widthPx": 50]]]
        let texts: [String: LanguageRecipe.Entry] = ["a.b": .text("x"), "a.c": .text("x"), "a.d": .text("x")]
        #expect(S.limitProblems(texts: texts, context: context).problems.count == 3)
        #expect(S.font("system 16 semibold") != nil && S.font("system 12") != nil && S.font("serif 12") == nil && S.font("system 12 gigantic") == nil)
    }

    // MARK: The built-in recipes

    @Test func theSixBuiltInRecipesHaveTheirTranslatableFieldsListed() throws {
        let ids = ["openorbital.claude", "openorbital.music", "openorbital.solidcraft", "openorbital.spacemouse-enterprise",
                   "openorbital.spacemouse-wireless", "openorbital.cadmouse-pro-wireless"]
        let recipes = S.builtInRecipes()
        for id in ids { #expect(recipes[id] != nil, "\(id) is not a built-in recipe") }
        for file in S.files(in: S.recipesFolder) {
            let recipe = try RecipeValidator.read(file.data, source: .builtIn)
            guard recipe.iconSet == nil else { continue }
            let listed = LanguageRecipe.english(of: recipe.recipe)
            let expected = try S.expectedFields(of: file.data)
            #expect(!expected.isEmpty && expected["name"] != nil, "\(file.name): the name is the least a recipe has to translate")
            #expect(Set(listed.keys) == Set(expected.keys),
                    "\(file.name): LanguageRecipe lists \(Set(listed.keys).symmetricDifference(expected.keys).sorted().prefix(5)) differently from the recipe")
            for (key, text) in expected { #expect(listed[key] == .text(text), "\(file.name): \(key)") }
        }
    }

    @Test func aShippedRecipeLanguageFileNamesOnlyFieldsItsRecipeHas() throws {
        let recipes = S.builtInRecipes()
        for (name, language) in S.recipeFiles() {
            let recipe = try #require(recipes[language.translates], "\(name) translates \(language.translates), which is not a built-in recipe")
            let english = LanguageRecipe.english(of: recipe.recipe)
            let extra = language.texts.keys.filter { english[$0] == nil }.sorted()
            #expect(extra.isEmpty, "\(name) names fields \(recipe.recipe.header.id) lacks: \(extra.prefix(5))")
            for key in language.texts.keys.sorted() {
                var single = language
                single.texts = [key: language.texts[key]!]
                do { _ = try RecipeValidator.checkLanguage(single, english: english) } catch { Issue.record("\(name): \(key): \(error)") }
            }
        }
    }

    // MARK: Coverage (a report, never a failure)

    /// What each shipped language does not translate yet. Also `scripts/dev/strings-export.py --coverage`.
    @Test func coverageReport() throws {
        let english = try S.english()
        let recipes = S.builtInRecipes()
        var lines: [String] = []
        for (name, language) in S.languages() {
            let base: [String: LanguageRecipe.Entry]
            if language.isCore {
                if language.language == "en" { continue }
                base = english.texts
            } else if let recipe = recipes[language.translates] {
                base = LanguageRecipe.english(of: recipe.recipe)
            } else { continue }
            let missing = base.keys.filter { language.texts[$0] == nil }.sorted()
            lines.append("[coverage] \(name): \(base.count - missing.count) of \(base.count) translated, \(missing.count) missing"
                         + (missing.isEmpty ? "" : " (first: " + missing.prefix(5).joined(separator: ", ") + ")"))
        }
        print(lines.isEmpty ? "[coverage] only English ships so far" : lines.joined(separator: "\n"))
    }
}
