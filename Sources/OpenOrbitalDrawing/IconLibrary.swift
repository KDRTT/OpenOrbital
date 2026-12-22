import Foundation
import OpenOrbitalCore

/// Every icon the app can draw by name: the built-in set (Lucide) and the icon sets in use (recipes of kind `icons`,
/// docs/history/PLAN-open-platform.md, "Kind `icons`"). A name without a dot is always a built-in icon; `cad.fillet` is the icon
/// `fillet` of the set with prefix `cad`. Every place that draws an icon by name asks here: the keys of built blocks,
/// a recipe's commands, the settings.
///
/// A name of a set that is not loaded (switched off, removed, never added) finds nothing, as a built-in name this version
/// does not have: the caller falls back (a recipe's key to its hint, then its label; a built block to a dashed square).
public struct IconLibrary: Sendable {
    public let builtIn: IconSet
    /// The sets, in load order. A set whose prefix is reserved or already taken by an earlier set is left out (the
    /// registry refuses such a set before it gets here).
    public let sets: [IconSetRecipe]

    public init(builtIn: IconSet = .lucide, sets: [IconSetRecipe] = []) {
        self.builtIn = builtIn
        var taken = Set<String>()
        self.sets = sets.filter { $0.hasUsablePrefix && taken.insert($0.prefix).inserted }
    }

    /// The built-in set and the icon sets of the registry in use (`RecipeRegistry.current`), at this moment.
    public static var current: IconLibrary { IconLibrary(builtIn: .lucide, sets: RecipeRegistry.current.iconSets) }

    /// The built-in set alone.
    public static let builtInOnly = IconLibrary()

    /// The icon stored under this name (`hammer`, `house` by its old name `home`, `cad.fillet`), named as stored.
    public func icon(named name: String) -> LineIcon? {
        guard let (prefix, short) = IconSetRecipe.split(name) else { return builtIn.icon(named: name) }
        guard let set = set(prefix: prefix), let icon = set.icon(named: short) else { return nil }
        return Self.lineIcon(icon, of: set)
    }

    /// The set in use with this prefix.
    public func set(prefix: String) -> IconSetRecipe? { sets.first { $0.prefix == prefix } }

    /// How many icons there are in all.
    public var count: Int { builtIn.icons.count + sets.reduce(0) { $0 + $1.icons.count } }

    /// A set's icon as the drawing code takes it: named `<prefix>.<name>` (the name that is stored), its filled paths
    /// marked as the built-in set marks them (a leading "F"; a set's path always starts with spaces or M, so the mark can't
    /// be confused with path text), with the key of its kept picture. The only place that makes a drawable icon from a
    /// set's data (a test keeps it so).
    public static func lineIcon(_ icon: IconSetRecipe.Icon, of set: IconSetRecipe) -> LineIcon {
        let paths = icon.paths.enumerated().map { i, path in icon.filled.contains(i) ? "F" + path : path }
        var line = LineIcon(name: set.prefix + "." + icon.name, paths: paths, tags: icon.tags)
        // The app's own set is drawn directly, as Lucide is: the limit on new pictures per redraw is for added files, and
        // would show dashed squares for a moment at every change of screen.
        guard !set.isBuiltIn else { return line }
        var hasher = Hasher()
        hasher.combine(set.id)
        hasher.combine(icon.name)
        hasher.combine(icon.drawingHash)
        line.pictureKey = hasher.finalize()
        return line
    }

    /// A set's icons matching every word of `query`, best first, as the built-in set's search ranks them (on the name
    /// without the prefix and the tags, with the set's own search words in `language` beside them); every icon in set order
    /// for an empty query.
    public func search(_ query: String, in set: IconSetRecipe, language: String = Strings.current.language) -> [LineIcon] {
        let words = LanguageTag.fallbacks(language).compactMap { set.translations[$0] }
        let bare = set.icons.map { icon in LineIcon(name: icon.name, paths: [], tags: icon.tags + words.flatMap { $0[icon.name] ?? [] }) }
        let found = IconSet.rank(query, pool: bare)
        return found.compactMap { set.icon(named: $0.name).map { Self.lineIcon($0, of: set) } }
    }
}
