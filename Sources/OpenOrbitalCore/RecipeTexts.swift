import Foundation

// The texts of recipes as the app shows them (docs/history/DESIGN-languages.md, section 3, "`translations` inside recipes, and
// language files"; section 5 step 6). Only what is drawn changes: a recipe's stored values, its ids and anything compared
// or saved keep the recipe's own text (`AppRecipe`, `DeviceRecipe` and `ModuleInfo` stay as the file wrote them).
//
// Which language. The language shown is the one `Strings` resolved, and `Strings` resolves it from core tables only: a
// recipe's texts follow that language (and its base language: `nl-BE` finds `nl`) when the recipe has them, and stay in
// the recipe's own language otherwise. A recipe file never makes a language choosable on its own: a German `translations`
// field, or a German file that translates one recipe, shows nothing while Open Orbital itself is not shown in German.
//
// A translated text is a stranger's text, like the original: it gets the original field's limit and the text rule at
// the point of use, after the validator already checked both. A text that is too long for its field, empty, or holds a
// character the text rule refuses (or the U+FFFD `Strings` put in its place) is not used, and the next source is tried.

/// The shown text of a recipe's translatable fields.
public enum RecipeTexts {
    /// The text one field of a recipe shows: a language file's translation first (`lang.<language>.<recipe id>`, an added
    /// file before a built-in one), then the recipe's own `translations` for the language shown, then `original`.
    ///
    /// - `field`: the field as a language file names it (`name`, `command.claude.newchat.label`, `key.esc.label`); a field
    ///   no language file may translate always shows `original`.
    /// - `own`: the recipe's own `translations` (language → field → text), of an app or device recipe.
    /// - `registry`: the registry the recipe is loaded in. A recipe switched off there shows its own text (or a translation
    ///   that came with the app: "Muziek uit"), and a registry
    ///   without a `Strings` (tests, samples) shows every original.
    /// - `shippedOnly`: only translations that came with the app count (where the user approves or is warned).
    ///
    /// A recipe's own text that nobody can see (only spaces: older files may have one) shows the id it belongs to.
    public static func shown(_ original: String, recipe: String, field: String, own: [String: [String: String]] = [:],
                             registry: RecipeRegistry = .current, shippedOnly: Bool = false) -> String {
        let original = RecipeText.isVisible(original) ? original : stand(in: field, of: recipe, for: original)
        guard let limit = RecipeValidator.recipeFieldLimit(field), let strings = registry.strings else { return original }
        let shippedOnly = shippedOnly || registry.isSwitchedOff(recipe)
        if let text = strings.translation(LanguageRecipe.lookupKey(recipe: recipe, field: field), shippedOnly: shippedOnly), usable(text, limit: limit) {
            return text
        }
        for tag in shippedOnly ? [] : LanguageTag.fallbacks(strings.language) {
            if let text = own[tag]?[field], usable(text, limit: limit) { return text }
        }
        return original
    }

    /// What shows in place of a name or label without anything to see: the recipe's, command's, block's or key's id.
    private static func stand(in field: String, of recipe: String, for original: String) -> String {
        if field == "name" { return recipe }
        for prefix in ["command.", "block.", "key.", "context."] where field.hasPrefix(prefix) && field.hasSuffix(".label") {
            return String(field.dropFirst(prefix.count).dropLast(".label".count))
        }
        return original
    }

    /// True when a translation may stand in for a field of `limit` code points: 1…limit Unicode scalars, something to see,
    /// nothing the text rule refuses, and no U+FFFD (what `Strings.install` puts where a refused character was).
    static func usable(_ text: String, limit: Int) -> Bool {
        let count = text.unicodeScalars.count
        guard count >= 1, count <= limit, RecipeText.isVisible(text) else { return false }
        return !text.unicodeScalars.contains { RecipeText.isRefused($0) || $0 == "\u{FFFD}" }
    }
}

// MARK: App recipes, as the settings see them

public extension ModuleInfo {
    /// The module's name as shown ("Claude").
    var shownName: String { shownName(in: .current) }
    /// The module's name as shown, for a module of `registry`.
    func shownName(in registry: RecipeRegistry) -> String {
        RecipeTexts.shown(name, recipe: recipeID, field: "name", own: translations, registry: registry)
    }
    /// The few words under the module's name as shown.
    var shownSummary: String { summary.isEmpty ? summary : shown(summary, field: "summary") }
    /// The line under the app's name on its page as shown.
    var shownDetail: String { detail.isEmpty ? detail : shown(detail, field: "detail") }
    /// A command's label as shown ("New chat").
    func shownLabel(_ command: ModuleCommand) -> String { shown(command.label, field: "command.\(command.id).label") }
    /// A command's shortcut hint as shown ("⌘Z"), nil when it has none.
    func shownHint(_ command: ModuleCommand) -> String? { command.hint.map { shown($0, field: "command.\(command.id).hint") } }
    /// A block's label as shown ("Recent chats").
    func shownLabel(_ block: ModuleBlock) -> String { shown(block.label, field: "block.\(block.kind).label") }

    private func shown(_ original: String, field: String) -> String {
        RecipeTexts.shown(original, recipe: recipeID, field: field, own: translations)
    }
}

public extension AppRecipe {
    /// The recipe's name as shown.
    func shownName(registry: RecipeRegistry = .current) -> String { shown(name, field: "name", registry: registry) }
    /// A command's label as shown.
    func shownLabel(_ command: Command, registry: RecipeRegistry = .current) -> String {
        shown(command.label, field: "command.\(command.id).label", registry: registry)
    }
    /// A block's label as shown.
    func shownLabel(_ block: Block, registry: RecipeRegistry = .current) -> String {
        shown(block.label, field: "block.\(block.kind).label", registry: registry)
    }
    /// A command's hint as shown, nil when it has none.
    func shownHint(_ command: Command, registry: RecipeRegistry = .current) -> String? {
        command.hint.map { shown($0, field: "command.\(command.id).hint", registry: registry) }
    }
    /// A command with its label and hint as shown, for code that draws it (the stored id and `run` stay).
    func shownCommand(_ command: Command, registry: RecipeRegistry = .current) -> Command {
        var out = command
        out.label = shownLabel(command, registry: registry)
        out.hint = shownHint(command, registry: registry)
        return out
    }

    private func shown(_ original: String, field: String, registry: RecipeRegistry) -> String {
        RecipeTexts.shown(original, recipe: id, field: field, own: translations, registry: registry)
    }
}

// MARK: Device recipes

public extension DeviceRecipe {
    /// One field as shown: language file, then the recipe's own `translations`, then the recipe's text.
    func shown(_ original: String, field: String, registry: RecipeRegistry = .current) -> String {
        RecipeTexts.shown(original, recipe: id, field: field, own: translations, registry: registry)
    }

    /// The device's name as shown ("SpaceMouse Enterprise").
    var shownName: String { shownName(registry: .current) }
    /// The device's name as shown, for a recipe of `registry`.
    func shownName(registry: RecipeRegistry) -> String { shown(name, field: "name", registry: registry) }
    /// The name where the user approves something or is warned: translated only by a file that came with the app.
    func guardedName(registry: RecipeRegistry) -> String { RecipeTexts.shown(name, recipe: id, field: "name", registry: registry, shippedOnly: true) }
    /// A key's name, in the same way; nil when the recipe has no such key.
    func guardedLabel(ofKey id: String, registry: RecipeRegistry) -> String? {
        key(id).map { RecipeTexts.shown($0.label, recipe: self.id, field: "key.\(id).label", registry: registry, shippedOnly: true) }
    }
    /// The maker as shown.
    var shownBrand: String { shown(brand, field: "brand") }
    /// A key's name as printed on it, as shown; nil when the recipe has no such key.
    func shownLabel(ofKey id: String) -> String? { key(id).map { shown($0.label, field: "key.\(id).label") } }
    /// What a key does when nothing is assigned, as shown; nil when the key or its `does` is missing.
    func shownDoes(ofKey id: String) -> String? { key(id)?.does.map { shown($0, field: "key.\(id).does") } }
    /// The name a drawing gives a key, as shown; nil when it gives none.
    func shownName(of key: Drawing.Key, in drawing: Drawing) -> String? {
        key.name.map { shown($0, field: "drawing.\(drawing.id).key.\(key.key).name") }
    }
    /// The text a drawing prints on a key, as shown; nil when it prints none.
    func shownText(of key: Drawing.Key, in drawing: Drawing) -> String? {
        key.text.map { shown($0, field: "drawing.\(drawing.id).key.\(key.key).text") }
    }
}
