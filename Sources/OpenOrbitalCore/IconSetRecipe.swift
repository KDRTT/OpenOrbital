import Foundation

// Kind `icons` (docs/history/PLAN-open-platform.md, "Kind `icons`, format version 1"): extra line icons for keys and blocks,
// used as `<prefix>.<name>`. A set changes nothing but pictures. The field names are in users' files: never rename one.

/// A recipe of kind `icons`, as the validator passed it.
public struct IconSetRecipe: Hashable, Sendable {
    /// One icon: stroke paths on a 24 grid, some of them also filled.
    public struct Icon: Hashable, Sendable {
        /// The name in the set (`fillet`); stored as `<prefix>.<name>`.
        public var name: String
        /// Path data that passed `IconPath`.
        public var paths: [String]
        /// Indexes into `paths` (from 0) of the paths that are filled as well as stroked.
        public var filled: [Int]
        /// Words to find it by.
        public var tags: [String]

        public init(name: String, paths: [String], filled: [Int] = [], tags: [String] = []) {
            self.name = name; self.paths = paths; self.filled = filled; self.tags = tags
        }

        /// A short stand-in for what the icon draws (its paths and which are filled), for this run of the app only: a
        /// picture of it is kept under this, not under the paths themselves.
        public var drawingHash: Int {
            var hasher = Hasher()
            hasher.combine(paths)
            hasher.combine(filled)
            return hasher.finalize()
        }
    }

    public var header: RecipeHeader
    /// The set's short name: its icons are `<prefix>.<name>`.
    public var prefix: String
    /// Where the icons come from: an https link, shown as text and never opened.
    public var source: String?
    /// The drawing grid: 24 in version 1.
    public var grid: Int
    public private(set) var icons: [Icon]
    /// Translated search words: language → icon name → words. Stored for stage C.
    public var translations: [String: [String: [String]]]
    private var index: [String: Int]

    public init(header: RecipeHeader, prefix: String, source: String? = nil, grid: Int = 24, icons: [Icon],
                translations: [String: [String: [String]]] = [:]) {
        self.header = header; self.prefix = prefix; self.source = source; self.grid = grid; self.icons = icons
        self.translations = translations
        var index: [String: Int] = [:]
        for (i, icon) in icons.enumerated() where index[icon.name] == nil { index[icon.name] = i }
        self.index = index
    }

    public var id: String { header.id }
    public var name: String { header.name }
    /// Required for this kind, so never empty in a set the validator passed.
    public var license: String { header.license ?? "" }

    /// The icon with this name in the set (without the prefix).
    public func icon(named name: String) -> Icon? { index[name].map { icons[$0] } }

    /// Prefixes a set may not take: the built-in set's names and the stored forms' words (`line:`, `letters:`, `none`).
    public static let reservedPrefixes: Set<String> = ["lucide", "openorbital", "line", "letters", "none"]

    /// The prefix of the app's own icon set (`Resources/Recipes/openorbital.cad-icons`): only a built-in recipe may use it,
    /// so no added set can clash with it.
    public static let builtInPrefix = "openorbital"

    /// Whether this set may stand in a library: its prefix is free to use, or it is the app's own set (an added recipe's
    /// id never starts with `openorbital.`).
    public var hasUsablePrefix: Bool {
        !Self.reservedPrefixes.contains(prefix) || isBuiltIn
    }

    /// The app's own icon set.
    public var isBuiltIn: Bool { prefix == Self.builtInPrefix && id.hasPrefix(RecipeValidator.reservedPrefix) }

    /// Whether a new icon set's prefix already stands for icons: a removed set had it (its tombstone; not this set's own),
    /// or a stored block's `line:` name or a loaded app recipe's command `icon` names it while no loaded set with this id
    /// gives those icons (an update of the same set is not a point). Names are looked up by prefix, so the new set's
    /// pictures would appear where the old ones were: the review sheet shows it (`SensitivePoint.takesIconPrefix`).
    public static func prefixIsInUse(_ prefix: String, id: String, removed: [String: RemovedRecipeRecord],
                                     storedIconNames: [String], recipes: [ValidatedRecipe]) -> Bool {
        if removed.contains(where: { $0.key != id && $0.value.kind == .icons && $0.value.prefix == prefix }) { return true }
        if recipes.contains(where: { $0.id == id && $0.iconSet?.prefix == prefix }) { return false }
        let named = { (name: String) in split(name)?.prefix == prefix }
        return storedIconNames.contains(where: named)
            || recipes.contains { $0.app?.commands.contains { $0.icon.map(named) ?? false } ?? false }
    }

    /// `cad.fillet` → (`cad`, `fillet`): a name of a set's icon as it is stored. Nil for a name without a dot, which is
    /// always a built-in icon.
    public static func split(_ storedName: String) -> (prefix: String, name: String)? {
        guard let dot = storedName.firstIndex(of: ".") else { return nil }
        return (String(storedName[..<dot]), String(storedName[storedName.index(after: dot)...]))
    }
}
