import Foundation

// Language recipes in the registry (docs/history/DESIGN-languages.md, section 5 step 2). A registry made with a `Strings` (the
// app's: `RecipeRegistry.shared` with `Strings.shared`) installs every language recipe in use there after each change,
// and removes the ones that went: approving, switching off or removing a language file changes the texts at once,
// without a restart. Other registries (tests, samples) leave every lookup alone.
//
// - A built-in file (`Resources/Languages/`) is installed with origin `.builtIn`, an added one with `.added`. An added
//   file with a built-in one's id loads beside it and is read first, per key.
// - Built-in language files are never switched off: the language is chosen on the General page, not by a switch.
// - The built-in `lang.en.core` is the English source table (generated from the code, step 4): it is never installed,
//   it is what core files are checked against.
// - A file that translates a recipe waits until that recipe is loaded; it is then checked against the recipe's own
//   fields. A file that fails that check is not installed and is listed as a problem. Texts the English lacks are dropped.

/// One installed table: a file's id and where it came from.
struct LanguageTableKey: Hashable, Sendable {
    let id: String
    let origin: LanguageTable.Origin
}

extension RecipeRegistry {
    /// The id of the English source table.
    public static let englishSourceID = "lang.en.core"

    /// True when `recipe` and `other` are language files of one id from different sources (both load).
    static func languageOverride(_ recipe: ValidatedRecipe, _ other: ValidatedRecipe) -> Bool {
        recipe.language != nil && other.language != nil && recipe.source != other.source
    }

    /// Installs the language recipes in use into `strings` when they may have changed. Called after the lock is released.
    func installLanguages() {
        guard let strings else { return }
        languageLock.lock()
        defer { languageLock.unlock() }
        lock.lock()
        guard languagesDirty else { lock.unlock(); return }
        languagesDirty = false
        let (tables, problems) = Self.languageTables(stored: stored, off: off)
        let before = installedLanguages
        installedLanguages = tables
        languageProblems = problems
        lock.unlock()
        for key in before.keys where tables[key] == nil { strings.remove(id: key.id, origin: key.origin) }
        let order = tables.keys.sorted { ($0.id, $0.origin.rawValue) < ($1.id, $1.origin.rawValue) }
        for key in order where before[key] != tables[key] {
            if let table = tables[key] { strings.install(table) }
        }
    }

    /// The tables the recipes in use give, and the problems found checking them against their English.
    static func languageTables(stored: [ValidatedRecipe], off: Set<String>) -> ([LanguageTableKey: LanguageTable], [RecipeProblem]) {
        let englishCore = stored.first { $0.source == .builtIn && $0.id == englishSourceID }?.language?.texts
        var tables: [LanguageTableKey: LanguageTable] = [:]
        var problems: [RecipeProblem] = []
        for recipe in stored {
            guard let language = recipe.language else { continue }
            if recipe.source == .builtIn && recipe.id == englishSourceID { continue }
            if recipe.source == .user && off.contains(recipe.id) { continue }
            let english: [String: LanguageRecipe.Entry]?
            if language.isCore {
                english = englishCore
            } else {
                // Waits for its recipe (any kind but another language file).
                guard let target = stored.first(where: { $0.id == language.translates && $0.language == nil }) else { continue }
                english = LanguageRecipe.english(of: target.recipe)
            }
            var extra = Set<String>()
            if let english {
                do {
                    extra = try RecipeValidator.checkLanguage(language, english: english)
                } catch {
                    let code = (error as? RecipeError)?.code ?? "language"
                    problems.append(recipe.source == .builtIn ? .builtInBroken(file: recipe.id, sentence: "\(error)")
                                    : .unreadable(file: recipe.id, code: code, sentence: "\(error)"))
                    continue
                }
            }
            let origin: LanguageTable.Origin = recipe.source == .builtIn ? .builtIn : .added
            tables[LanguageTableKey(id: recipe.id, origin: origin)] = language.table(origin: origin, dropping: extra)
        }
        return (tables, problems)
    }

    /// The app's own English texts (the generated table).
    public var appTexts: [String: LanguageRecipe.Entry] {
        allRecipes.first { $0.source == .builtIn && $0.id == Self.englishSourceID }?.language?.texts ?? [:]
    }

    /// The added language files in use that translate a recipe.
    public func addedLanguages(for id: String) -> [LanguageRecipe] {
        allRecipes.filter { $0.source == .user && !isSwitchedOff($0.id) }.compactMap(\.language).filter { $0.translates == id }
    }

    /// The language recipes in use, added and built in (built-in ones are never switched off).
    public var languages: [LanguageRecipe] {
        allRecipes.filter { $0.source == .builtIn || !isSwitchedOff($0.id) }.compactMap(\.language)
    }
}
