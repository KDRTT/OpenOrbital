import Foundation

// The validator's branch for kind `icons` (docs/history/PLAN-open-platform.md, "Kind `icons`, format version 1", and the stage B
// rulings). Every rule there has a refusal here and a test in `IconSetRecipeTests`. An icon is a picture: nothing in a set
// runs, loads, links or names a file, so a set has no sensitive points.

extension RecipeValidator {
    static let iconNamePattern = "[a-z0-9][a-z0-9-]{0,59}"
    static let maxIcons = 2_000, maxIconPaths = 16, maxIconTags = 32, maxSetValues = 400_000
    /// Path values in one icon: what one key costs to draw the first time (Lucide's largest icon, `hop`, has 193).
    static let maxIconValues = 1_200
    /// Sub-paths in one icon: a third above Lucide's largest (`virus`, 20). Each costs a stroke and its caps.
    static let maxIconSubpaths = 27
    /// Sub-paths of one icon that draw only a point (`M1 1z`, `M12 16L12 16`): a third above Lucide's largest (2).
    static let maxIconDots = 3
    static let maxIconTranslations = 2_000, maxSourceCharacters = 200
    /// The only grid of version 1.
    static let iconGrid = 24

    static func readIcons(_ top: Fields, header: RecipeHeader, source origin: RecipeSource) throws -> IconSetRecipe {
        // Required for this kind: the header read it as optional.
        guard header.license != nil else { throw RecipeError.missing("license") }
        _ = try top.text("license", min: 1, max: 80)

        let source = try top.optionalString("source")
        if let source {
            guard (1...maxSourceCharacters).contains(source.unicodeScalars.count) else {
                throw RecipeError.textLength("source", min: 1, max: maxSourceCharacters)
            }
            guard isHTTPSLink(source) else { throw RecipeError.badValue("source", source) }
        }

        let prefix = try top.string("prefix")
        guard matches(prefix, modulePattern) else { throw RecipeError.badValue("prefix", prefix) }
        guard !IconSetRecipe.reservedPrefixes.contains(prefix)
            || (origin == .builtIn && prefix == IconSetRecipe.builtInPrefix) else { throw RecipeError.reservedPrefix(prefix) }

        var grid = iconGrid
        if top.dictionary["grid"] != nil, !(top.dictionary["grid"] is NSNull) {
            grid = try top.int("grid")
            guard grid == iconGrid else { throw RecipeError.badValue("grid", String(grid)) }
        }

        let list = try top.array("icons")
        guard !list.isEmpty else { throw RecipeError.missing("icons[0]") }
        guard list.count <= maxIcons else { throw RecipeError.tooMany("icons", max: maxIcons) }
        var icons: [IconSetRecipe.Icon] = []
        var names = Set<String>()
        var setValues = 0
        for (index, item) in list.enumerated() {
            let fields = try top.object(item, "icons[\(index)]")
            let name = try fields.string("name")
            guard matches(name, iconNamePattern) else { throw RecipeError.badValue(fields.path("name"), name) }
            guard names.insert(name).inserted else { throw RecipeError.duplicate(name, at: fields.path("name")) }

            let pathList = try fields.array("paths")
            guard !pathList.isEmpty else { throw RecipeError.missing(fields.path("paths[0]")) }
            guard pathList.count <= maxIconPaths else { throw RecipeError.tooMany(fields.path("paths"), max: maxIconPaths) }
            var paths: [String] = []
            var iconValues = 0, iconSubpaths = 0, iconDots = 0
            for (n, value) in pathList.enumerated() {
                let field = fields.path("paths[\(n)]")
                guard let text = value as? String else { throw RecipeError.wrongType(field) }
                guard (1...IconPath.maxCharacters).contains(text.unicodeScalars.count) else {
                    throw RecipeError.textLength(field, min: 1, max: IconPath.maxCharacters)
                }
                let summary: IconPath.Summary
                do { summary = try IconPath.read(text) } catch { throw RecipeError.badPath(field, "\(error)") }
                let values = summary.values
                iconValues += values
                iconSubpaths += summary.subpaths
                iconDots += summary.zeroLength
                guard iconSubpaths <= maxIconSubpaths else {
                    throw RecipeError.badPath(field, tr("error.recipe.icons.tooManySubpaths", "an icon has at most {max} sub-paths (M or m)", ["max": String(maxIconSubpaths)]))
                }
                guard iconDots <= maxIconDots else {
                    throw RecipeError.badPath(field, tr("error.recipe.icons.tooManyDots", "an icon has at most {max} sub-paths that draw only a point", ["max": String(maxIconDots)]))
                }
                guard iconValues <= maxIconValues else {
                    throw RecipeError.badPath(field, tr("error.recipe.icons.tooManyValues", "an icon has at most {max} path values", ["max": String(maxIconValues)]))
                }
                setValues += values
                guard setValues <= maxSetValues else {
                    throw RecipeError.badPath(field, tr("error.recipe.icons.setTooManyValues", "an icon set has at most {max} path values", ["max": String(maxSetValues)]))
                }
                paths.append(text)
            }

            var filled: [Int] = []
            if let filledList = try fields.optionalArray("filled") {
                guard !filledList.isEmpty else { throw RecipeError.missing(fields.path("filled[0]")) }
                guard filledList.count <= maxIconPaths else { throw RecipeError.tooMany(fields.path("filled"), max: maxIconPaths) }
                for (n, value) in filledList.enumerated() {
                    guard let number = Fields.int(value) else { throw RecipeError.wrongType(fields.path("filled[\(n)]")) }
                    guard paths.indices.contains(number) else { throw RecipeError.badValue(fields.path("filled[\(n)]"), String(number)) }
                    guard !filled.contains(number) else { throw RecipeError.duplicate(String(number), at: fields.path("filled")) }
                    filled.append(number)
                }
            }

            let tags = try words(fields, "tags")
            icons.append(.init(name: name, paths: paths, filled: filled, tags: tags))
        }

        let translations = try readIconTranslations(top, names: names)
        return IconSetRecipe(header: header, prefix: prefix, source: source, grid: grid, icons: icons, translations: translations)
    }

    /// A list of search words: at most `maxIconTags`, each text of 1 to 40 characters under the text rule.
    static func words(_ fields: Fields, _ key: String) throws -> [String] {
        guard let list = try fields.optionalArray(key) else { return [] }
        guard list.count <= maxIconTags else { throw RecipeError.tooMany(fields.path(key), max: maxIconTags) }
        return try list.enumerated().map { n, value in
            guard value is String else { throw RecipeError.wrongType(fields.path("\(key)[\(n)]")) }
            return try Fields([key + "[\(n)]": value], path: fields.prefix).text(key + "[\(n)]", min: 1, max: 40)
        }
    }

    /// `translations`: at most 40 languages, each a map of at most 2,000 keys `icon.<name>.tags` naming an icon of the set,
    /// each a list of words as `tags` (ruling 1 of the stage B contract). Language → icon name → words.
    static func readIconTranslations(_ top: Fields, names: Set<String>) throws -> [String: [String: [String]]] {
        guard let fields = try top.optionalObject("translations") else { return [:] }
        guard fields.dictionary.count <= maxLanguages else { throw RecipeError.tooMany("translations", max: maxLanguages) }
        var out: [String: [String: [String]]] = [:]
        // In a fixed order, so the same file always gives the same first refusal.
        for language in fields.dictionary.keys.sorted() {
            guard matches(language, languagePattern) else { throw RecipeError.badValue("translations", language) }
            guard let texts = fields.dictionary[language] as? [String: Any] else { throw RecipeError.wrongType(fields.path(language)) }
            guard texts.count <= maxIconTranslations else { throw RecipeError.tooMany(fields.path(language), max: maxIconTranslations) }
            var translated: [String: [String]] = [:]
            for key in texts.keys.sorted() {
                // The language and the key together are one cut segment of the path: at most 40 characters of the file.
                let item = Fields([language + "." + key: texts[key] as Any], path: "translations")
                let name = key.hasPrefix("icon.") && key.hasSuffix(".tags") && key.count > 10
                    ? String(key.dropFirst(5).dropLast(5)) : nil
                guard let name, names.contains(name) else {
                    throw RecipeError.badValue(item.path(language + "." + key), key)
                }
                translated[name] = try words(item, language + "." + key)
            }
            out[language] = translated
        }
        return out
    }
}
