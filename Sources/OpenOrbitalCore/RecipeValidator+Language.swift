import Foundation

// The validator's branch for kind `language` (docs/history/DESIGN-languages.md, section 3, and its rulings). Every check there has
// a refusal here, a refusing fixture in Tests/Fixtures/recipes/ and a test in `LanguageRecipeTests`. A language file
// cannot act, so it has no sensitive points; what it may change is bounded by its key space (see `LanguageRecipe`).
//
// Limits. From the design: the contract's 2 MB and depth 16; 1 to 5,000 texts; a key of at most 120 characters; a text
// of 1 to 1,000 code points, or the limit of the recipe field it translates; `languageName` 1–40; `basedOn` at most 20.
// Chosen here (the design gives none): at most 20 placeholders in one text, and at most 5,000 `checked` entries.

/// Why a language file was refused, beyond the checks every kind shares. Each has a stable `code`.
public enum LanguageRefusal: Hashable, Sendable {
    /// `id` is not `lang.<language>.<translates>`.
    case idMismatch(expected: String)
    /// A key breaks the key rule (pattern or length).
    case badKey
    /// A key the file may not write: a field a recipe file cannot translate.
    case notTranslatable
    /// A plural object that does not give exactly the family's categories.
    case pluralCategories(PluralFamily)
    /// A plural object for a recipe's field (recipe fields are plain texts).
    case pluralNotAllowed
    /// A plain text where the English is a plural entry, or the other way round.
    case pluralMismatch(englishIsPlural: Bool)
    /// A brace that opens or closes no placeholder, or a placeholder name that breaks the rule.
    case badPlaceholder
    /// More placeholders in one text than `RecipeValidator.maxPlaceholders`.
    case tooManyPlaceholders
    /// The placeholder names differ from the English text's.
    case placeholderMismatch(has: [String], english: [String])
    /// Markup: `<` before a letter or `/`, `](`, `**`, or a backtick.
    case markup
    /// A text nobody can see: only spaces or invisible characters.
    case blank
    /// An added file for Open Orbital's own English: the English is the app's.
    case englishCore
    /// An added file for a kind of English (`en-GB`): the app has one English, so it would never show.
    case englishVariant(String)
    /// The plural family does not fit the language.
    case wrongFamily(PluralFamily, language: String, expected: [PluralFamily])

    /// Stable: callers key on it (`refusalCodesNeverChange` guards the list).
    public var code: String {
        switch self {
        case .idMismatch: "language-id"
        case .badKey: "bad-text-key"
        case .notTranslatable: "not-translatable"
        case .pluralCategories, .pluralNotAllowed: "bad-plural"
        case .pluralMismatch: "plural-mismatch"
        case .badPlaceholder, .tooManyPlaceholders: "bad-placeholder"
        case .placeholderMismatch: "placeholder-mismatch"
        case .markup: "markup"
        case .blank: "blank-text"
        case .englishCore: "english-core"
        case .englishVariant: "english-variant"
        case .wrongFamily: "wrong-plural-family"
        }
    }

    /// The sentence for the user about the field at `path` (a path holds at most 40 characters of the file's text).
    public func sentence(at path: String) -> String {
        let field = ["field": path]
        switch self {
        case .idMismatch(let expected):
            return tr("error.recipe.language.id", "A language file's id must be {expected}.", ["expected": RecipeText.quote(expected)])
        case .badKey:
            return tr("error.recipe.language.badKey", "The text key {field} is not a key: use lower-case words joined by dots, at most 120 characters.", field)
        case .notTranslatable:
            return tr("error.recipe.language.notTranslatable", "The file may not translate {field}.", field)
        case .pluralCategories(let family):
            return tr("error.recipe.language.pluralCategories", "The plural text {field} must give exactly the forms {forms} of the family {family}.",
                      ["field": path, "forms": family.categories.map(\.rawValue).joined(separator: ", "), "family": family.rawValue])
        case .pluralNotAllowed:
            return tr("error.recipe.language.pluralNotAllowed", "The text {field} translates a recipe's field: it must be one text, not plural forms.", field)
        case .pluralMismatch(let englishIsPlural):
            return englishIsPlural
                ? tr("error.recipe.language.needsPlural", "The English of {field} has plural forms: its translation must give them too.", field)
                : tr("error.recipe.language.needsText", "The English of {field} is one text: its translation must be one text too.", field)
        case .badPlaceholder:
            return tr("error.recipe.language.badPlaceholder", "The text {field} has a brace that is not a placeholder: write a placeholder as {{name}}, a brace as {{{{ or }}}}.", field)
        case .tooManyPlaceholders:
            return tr("error.recipe.language.tooManyPlaceholders", "The text {field} has more than {max} placeholders.",
                      ["field": path, "max": String(RecipeValidator.maxPlaceholders)])
        case .placeholderMismatch(let has, let english):
            let list = { (names: [String]) in names.isEmpty ? "–" : names.map { "{" + $0 + "}" }.joined(separator: " ") }
            return tr("error.recipe.language.placeholders", "The translation of {field} has {has} where the English has {english}.",
                      ["field": path, "has": list(has), "english": list(english)])
        case .markup:
            return tr("error.recipe.language.markup", "The text {field} holds markup (an angle-bracket tag, two asterisks, a backtick or a link): texts are shown as written.", field)
        case .blank:
            return tr("error.recipe.language.blank", "The text {field} has nothing to see: only spaces or invisible characters.", field)
        case .englishCore:
            return tr("error.recipe.language.englishCore", "A file can't replace Open Orbital's own English texts.")
        case .englishVariant(let language):
            return tr("error.recipe.language.englishVariant", "Texts in {language} would never show, because Open Orbital has one English: use the language en.", ["language": language])
        case .wrongFamily(let family, let language, let expected):
            return tr("error.recipe.language.wrongFamily", "The plural family {family} is not the one of the language {language}: use {expected}.",
                      ["family": family.rawValue, "language": language, "expected": expected.map(\.rawValue).joined(separator: ", ")])
        }
    }
}

extension RecipeValidator {
    /// `lang.<language>.<translates>`: a language file's id (ruling 2 tags hold capitals, which `idPattern` refuses).
    static let languageIDPattern = "lang\\." + languagePattern + "\\.(core|" + idPattern + ")"
    /// A core key: `<area>.<screen>.<element>[.<detail>]`, at most `maxTextKey` characters.
    static let textKeyPattern = "[a-z][A-Za-z0-9]*(\\.[A-Za-z0-9-]+){1,7}"
    static let placeholderNamePattern = "[a-z][A-Za-z0-9]{0,23}"
    static let checkedPattern = "[0-9a-f]{8}"
    static let maxTexts = 5_000, maxTextKey = 120, maxText = 1_000, maxPlaceholders = 20
    static let maxLanguageName = 40, maxBasedOn = 20

    static func readLanguage(_ top: Fields, header: RecipeHeader, source: RecipeSource) throws -> LanguageRecipe {
        // 1. The fields of the table, then the id they fix. (Field paths are named once, apart from the refusals.)
        let field = (language: top.path("language"), translates: top.path("translates"), id: top.path("id"),
                     direction: top.path("direction"), plural: top.path("plural"), texts: top.path("texts"), checked: top.path("checked"))
        let language = try top.string("language")
        guard matches(language, languagePattern) else { throw RecipeError.badValue(field.language, language) }
        let languageName = try top.text("languageName", min: 1, max: maxLanguageName)
        let translates = try top.string("translates")
        guard translates == LanguageRecipe.core || matches(translates, idPattern) else { throw RecipeError.badValue(field.translates, translates) }
        let expected = "lang.\(language).\(translates)"
        guard header.id == expected else { throw RecipeError.badLanguage(field.id, .idMismatch(expected: expected)) }
        if source == .user, language.split(separator: "-").first.map(String.init) == Strings.english {
            if translates == LanguageRecipe.core { throw RecipeError.badLanguage(field.language, .englishCore) }
            if language != Strings.english { throw RecipeError.badLanguage(field.language, .englishVariant(language)) }
        }
        let direction = try top.optionalString("direction") ?? "ltr"
        guard direction == "ltr" || direction == "rtl" else { throw RecipeError.badValue(field.direction, direction) }
        let familyName = try top.optionalString("plural") ?? PluralFamily.oneOther.rawValue
        guard let family = PluralFamily(rawValue: familyName) else { throw RecipeError.badValue(field.plural, familyName) }
        if let expected = PluralFamily.families(of: language), !expected.contains(family) {
            throw RecipeError.badLanguage(field.plural, .wrongFamily(family, language: language, expected: expected))
        }
        let basedOn = try top.optionalText("basedOn", min: 1, max: maxBasedOn)
        let isCore = translates == LanguageRecipe.core

        // 2–6. Every key and text, in a fixed order so the same file always gives the same first refusal.
        guard let textFields = try top.optionalObject("texts") else { throw RecipeError.missing(field.texts) }
        guard !textFields.dictionary.isEmpty else { throw RecipeError.missing(field.texts) }
        guard textFields.dictionary.count <= maxTexts else { throw RecipeError.tooMany(field.texts, max: maxTexts) }
        var texts: [String: LanguageRecipe.Entry] = [:]
        for key in textFields.dictionary.keys.sorted() {
            let path = textFields.path(key)
            let limit = try textLimit(key, core: isCore, path: path)
            switch textFields.dictionary[key] {
            case let text as String:
                try checkText(text, path: path, limit: limit)
                texts[key] = .text(text)
            case let forms as [String: Any]:
                guard isCore else { throw RecipeError.badLanguage(path, .pluralNotAllowed) }
                guard Set(forms.keys) == Set(family.categories.map(\.rawValue)) else {
                    throw RecipeError.badLanguage(path, .pluralCategories(family))
                }
                var out: [PluralCategory: String] = [:]
                for category in family.categories {
                    let formPath = path + "." + category.rawValue
                    guard let text = forms[category.rawValue] as? String else { throw RecipeError.wrongType(formPath) }
                    try checkText(text, path: formPath, limit: limit)
                    out[category] = text
                }
                texts[key] = .plural(out)
            default:
                throw RecipeError.wrongType(path)
            }
        }

        // `checked`: a hash per key, for "outdated" only.
        var checked: [String: String] = [:]
        if let fields = try top.optionalObject("checked") {
            guard fields.dictionary.count <= maxTexts else { throw RecipeError.tooMany(field.checked, max: maxTexts) }
            for key in fields.dictionary.keys.sorted() {
                let path = fields.path(key)
                _ = try textLimit(key, core: isCore, path: path)
                guard let hash = fields.dictionary[key] as? String else { throw RecipeError.wrongType(path) }
                guard matches(hash, checkedPattern) else { throw RecipeError.badValue(path, hash) }
                checked[key] = hash
            }
        }
        return LanguageRecipe(header: header, language: language, languageName: languageName, translates: translates,
                              rightToLeft: direction == "rtl", plural: family, basedOn: basedOn, texts: texts, checked: checked)
    }

    /// What needs attention in an added language file: it words the app itself, or a recipe that comes with the app.
    static func languagePoints(_ language: LanguageRecipe) -> [SensitivePoint] {
        if language.isCore { return [.changesAppTexts(language: language.language)] }
        return language.translates.hasPrefix(reservedPrefix) ? [.changesBuiltInTexts(recipe: language.translates)] : []
    }

    /// The longest text a key takes, after checking the key: the key rule and, for a core file, never a recipe's key; for
    /// a file that translates a recipe, one of the fields a recipe has (section 3), with that field's own limit. A core key
    /// can never take the recipe namespace: `recipe:` has a colon, which the key pattern never allows.
    static func textLimit(_ key: String, core: Bool, path: String) throws -> Int {
        guard key.unicodeScalars.count <= maxTextKey else { throw RecipeError.badLanguage(path, .badKey) }
        if core {
            guard matches(key, textKeyPattern) else { throw RecipeError.badLanguage(path, .badKey) }
            return maxText
        }
        guard let limit = recipeFieldLimit(key) else { throw RecipeError.badLanguage(path, .notTranslatable) }
        return limit
    }

    /// The limit of a recipe field a language file may translate, nil for any other key. App recipes: `name`, `summary`,
    /// `detail`, `command.<id>.label`, `command.<id>.hint`, `block.<kind>.label`, `context.<id>.label`. Device recipes: `name`, `brand`,
    /// `key.<id>.label`, `key.<id>.does`, `drawing.<id>.key.<key>.name`, `drawing.<id>.key.<key>.text`. The limits are
    /// those of the fields (and of a recipe's own `translations`).
    static func recipeFieldLimit(_ key: String) -> Int? {
        switch key {
        case "name": return 80
        case "summary", "detail": return 120
        case "brand": return 40
        default: break
        }
        func middle(_ prefix: String, _ suffix: String) -> String? {
            guard key.hasPrefix(prefix), key.hasSuffix(suffix), key.count > prefix.count + suffix.count else { return nil }
            return String(key.dropFirst(prefix.count).dropLast(suffix.count))
        }
        if let id = middle("command.", ".label"), matches(id, commandPattern) { return 40 }
        if let id = middle("command.", ".hint"), matches(id, commandPattern) { return 6 }
        if let kind = middle("block.", ".label"), matches(kind, commandPattern) { return 40 }
        if let id = middle("context.", ".label"), LayoutContext.isValid(id) { return 40 }
        if let id = middle("key.", ".label"), matches(id, keyPattern) { return 24 }
        if let id = middle("key.", ".does"), matches(id, keyPattern) { return 120 }
        let parts = key.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 5, parts[0] == "drawing", parts[2] == "key", matches(parts[1], drawingPattern), matches(parts[3], keyPattern) {
            if parts[4] == "name" { return 40 }
            if parts[4] == "text" { return 12 }
        }
        return nil
    }

    /// One text: the text rule, its length in code points, no markup, and well-formed placeholders.
    static func checkText(_ text: String, path: String, limit: Int) throws {
        guard !hasBadCharacter(text) else { throw RecipeError.badCharacter(path) }
        guard (1...limit).contains(text.unicodeScalars.count) else { throw RecipeError.textLength(path, min: 1, max: limit) }
        guard RecipeText.isVisible(text) else { throw RecipeError.badLanguage(path, .blank) }
        guard !hasMarkup(text) else { throw RecipeError.badLanguage(path, .markup) }
        guard let names = placeholderNames(text) else { throw RecipeError.badLanguage(path, .badPlaceholder) }
        guard names.count <= maxPlaceholders else { throw RecipeError.badLanguage(path, .tooManyPlaceholders) }
    }

    /// Rule 5: `<` followed by a letter or `/`, `](`, `**`, a backtick.
    static func hasMarkup(_ text: String) -> Bool {
        if text.contains("`") || text.contains("**") || text.contains("](") { return true }
        let scalars = Array(text.unicodeScalars)
        for (i, scalar) in scalars.enumerated() where scalar == "<" && i + 1 < scalars.count {
            let next = scalars[i + 1]
            if next == "/" || next.properties.isAlphabetic { return true }
        }
        return false
    }

    /// The placeholder names of a text in order (with repeats), or nil when a brace is neither `{{`, `}}` nor part of a
    /// `{name}` whose name follows the rule. Reads the text the way `Strings.pieces` does, but strictly.
    public static func placeholderNames(_ text: String) -> [String]? {
        let scalars = Array(text.unicodeScalars)
        var names: [String] = []
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let next = index + 1 < scalars.count ? scalars[index + 1] : nil
            if (scalar == "{" || scalar == "}") && next == scalar { index += 2; continue }
            if scalar == "}" { return nil }
            if scalar == "{" {
                guard let close = scalars[(index + 1)...].prefix(Strings.placeholderNameLimit + 1).firstIndex(of: "}") else { return nil }
                let name = String(String.UnicodeScalarView(scalars[(index + 1)..<close]))
                guard matches(name, placeholderNamePattern) else { return nil }
                names.append(name)
                index = close + 1
                continue
            }
            index += 1
        }
        return names
    }

    // MARK: A recipe's own translations

    /// The `translations` field of an app or device recipe (design, section 3, "`translations` inside recipes"): language
    /// → text key → text, at most `maxLanguages` languages of at most `maxTranslations` texts. A key must name a text
    /// this recipe has (the keys a language file uses); its text passes the rules of the text it replaces: the text rule
    /// and that field's length. In a fixed order, so the same file always gives the same first refusal. `noSuchText`
    /// makes the refusal of any other key from its path.
    static func readTranslations(_ top: Fields, recipe: Recipe, noSuchText: (String) -> RecipeError) throws -> [String: [String: String]] {
        guard let fields = try top.optionalObject("translations") else { return [:] }
        guard fields.dictionary.count <= maxLanguages else { throw RecipeError.tooMany(fields.prefix, max: maxLanguages) }
        let english = LanguageRecipe.english(of: recipe)
        var out: [String: [String: String]] = [:]
        for language in fields.dictionary.keys.sorted() {
            guard matches(language, languagePattern) else { throw RecipeError.badValue(fields.prefix, language) }
            guard let texts = fields.dictionary[language] as? [String: Any] else { throw RecipeError.wrongType(fields.path(language)) }
            guard texts.count <= maxTranslations else { throw RecipeError.tooMany(fields.path(language), max: maxTranslations) }
            var translated: [String: String] = [:]
            for key in texts.keys.sorted() {
                // The language and the key together are one cut segment of the path: at most 40 characters of the file.
                let name = language + "." + key
                let item = Fields([name: texts[key] as Any], path: fields.prefix)
                guard english[key] != nil, let limit = recipeFieldLimit(key) else { throw noSuchText(item.path(name)) }
                let text = try item.text(name, min: 1, max: limit)
                guard RecipeText.isVisible(text) else { throw RecipeError.badLanguage(item.path(name), .blank) }
                translated[key] = text
            }
            out[language] = translated
        }
        return out
    }

    // MARK: Against the English

    /// Check 3 of section 3, for when the English is known (the English source table for a core file, the recipe's own
    /// fields for a file that translates one): each translated key the English has takes the same form (one text, or
    /// plural forms) and the same set of placeholder names; in a plural entry each form has the English `other`'s names,
    /// except that a form which always means one number may leave out `{count}`. Returns the keys the English lacks: not an error (a
    /// file made for another version), they are dropped and listed.
    public static func checkLanguage(_ recipe: LanguageRecipe, english: [String: LanguageRecipe.Entry]) throws -> Set<String> {
        var extra = Set<String>()
        for key in recipe.texts.keys.sorted() {
            guard let entry = recipe.texts[key] else { continue }
            let path = "texts." + RecipeText.excerpt(key)
            guard let source = english[key] else { extra.insert(key); continue }
            switch (entry, source) {
            case (.text(let text), .text(let englishText)):
                try samePlaceholders(text, as: englishText, path: path, mayDropCount: false)
            case (.plural(let forms), .plural(let englishForms)):
                guard let other = englishForms[.other] ?? englishForms.values.first else { continue }
                for category in forms.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                    try samePlaceholders(forms[category] ?? "", as: other, path: path + "." + category.rawValue,
                                         mayDropCount: recipe.plural.meansOneNumber(category))
                }
            case (.text, .plural):
                throw RecipeError.badLanguage(path, .pluralMismatch(englishIsPlural: true))
            case (.plural, .text):
                throw RecipeError.badLanguage(path, .pluralMismatch(englishIsPlural: false))
            }
        }
        return extra
    }

    static func samePlaceholders(_ text: String, as english: String, path: String, mayDropCount: Bool) throws {
        let has = Set(placeholderNames(text) ?? []), wants = Set(placeholderNames(english) ?? [])
        if has == wants || (mayDropCount && wants.contains("count") && has == wants.subtracting(["count"])) { return }
        throw RecipeError.badLanguage(path, .placeholderMismatch(has: has.sorted(), english: wants.sorted()))
    }
}
