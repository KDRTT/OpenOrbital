import Foundation

// Kind `language` (docs/history/DESIGN-languages.md, section 3): the texts of one language, for Open Orbital itself (`core`) or for
// one app or device recipe. A language file is data: it changes the texts you read and nothing else. The field names are
// in users' files: never rename one.
//
// One key space. Every table `Strings` holds shares it, so a file can only ever write the keys of what it translates:
// - a core file writes the app's own keys (`menu.quit`, `settings.tabs.device`, also `recipe.claude.name` of the stage B
//   designs), which follow the core key pattern and so never hold a colon;
// - a file that translates a recipe writes that recipe's fields as the design names them (`name`,
//   `command.claude.newchat.label`, `key.esc.label`); the registry installs them as `recipe:<recipe id>:<field>`
//   (`LanguageRecipe.lookupKey`), so they can never reach a core key or another recipe's.

/// A recipe of kind `language`, as the validator passed it.
public struct LanguageRecipe: Hashable, Sendable {
    /// One translated text: plain, or one text per plural category of the file's family.
    public enum Entry: Hashable, Sendable {
        case text(String)
        case plural([PluralCategory: String])
    }

    /// What a core file's `translates` says.
    public static let core = "core"
    /// The start of every key that translates a recipe, in the shared key space. The colon keeps it apart from every core
    /// key (the core key pattern has none), and a recipe id never holds one, so the second colon ends the id.
    public static let recipeArea = "recipe:"

    public var header: RecipeHeader
    /// The language tag (`nl`, `pt-BR`, `zh-Hant`), ruling 2.
    public var language: String
    /// The language's own name ("Nederlands"), for the picker and the review sheet.
    public var languageName: String
    /// `core`, or the id of the recipe the file translates.
    public var translates: String
    public var rightToLeft: Bool
    public var plural: PluralFamily
    /// The app version the translator worked from. Information only.
    public var basedOn: String?
    /// Key (as written in the file) → text.
    public var texts: [String: Entry]
    /// Key → the first 8 hex digits of SHA-256 of the English the translator saw. Reports "outdated"; never refuses.
    public var checked: [String: String]

    public var id: String { header.id }
    public var name: String { header.name }
    public var isCore: Bool { translates == Self.core }

    /// The key a recipe's field is looked up under: `recipe:<recipe id>:<field>` (`recipe:openorbital.claude:name`).
    public static func lookupKey(recipe: String, field: String) -> String { recipeArea + recipe + ":" + field }

    /// The key a text of this file is installed under in `Strings`.
    public func lookupKey(_ key: String) -> String { isCore ? key : Self.lookupKey(recipe: translates, field: key) }

    /// The table `Strings` installs, without the keys in `dropping` (texts the English does not have).
    public func table(origin: LanguageTable.Origin, dropping: Set<String> = []) -> LanguageTable {
        var plain: [String: String] = [:], plurals: [String: [PluralCategory: String]] = [:]
        for (key, entry) in texts where !dropping.contains(key) {
            switch entry {
            case .text(let text): plain[lookupKey(key)] = text
            case .plural(let forms): plurals[lookupKey(key)] = forms
            }
        }
        return LanguageTable(id: id, language: language, languageName: languageName, translates: translates, origin: origin,
                             plural: plural, rightToLeft: rightToLeft, texts: plain, plurals: plurals)
    }

    /// The English a file that translates `recipe` is checked against: each translatable field the recipe has, keyed as a
    /// language file writes it (section 3, "What a file may translate"). An icon set has none.
    public static func english(of recipe: Recipe) -> [String: Entry] {
        var out: [String: Entry] = ["name": .text(recipe.header.name)]
        switch recipe {
        case .app(let app):
            if !app.summary.isEmpty { out["summary"] = .text(app.summary) }
            if !app.detail.isEmpty { out["detail"] = .text(app.detail) }
            for command in app.commands {
                out["command.\(command.id).label"] = .text(command.label)
                if let hint = command.hint { out["command.\(command.id).hint"] = .text(hint) }
            }
            for block in app.blocks { out["block.\(block.kind).label"] = .text(block.label) }
            for context in app.contexts { out["context.\(context.id).label"] = .text(context.label) }
        case .device(let device):
            out["brand"] = .text(device.brand)
            for key in device.keys {
                out["key.\(key.id).label"] = .text(key.label)
                if let does = key.does { out["key.\(key.id).does"] = .text(does) }
            }
            for drawing in device.drawings {
                for key in drawing.keys {
                    if let name = key.name { out["drawing.\(drawing.id).key.\(key.key).name"] = .text(name) }
                    if let text = key.text { out["drawing.\(drawing.id).key.\(key.key).text"] = .text(text) }
                }
            }
        case .icons, .language:
            return [:]
        }
        return out
    }
}
