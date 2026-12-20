import Foundation
import OpenOrbitalCore

// The built-in icon set: Lucide (ISC, plus MIT for the icons that come from Feather), shipped whole with its LICENSE in
// the app and the pane. `scripts/dev/make-lucide.py` makes `Resources/lucide-icons.json` from one pinned Lucide release.
// No brand logos (repo rule; the script drops them).

/// One line icon on Lucide's 24 × 24 grid.
public struct LineIcon: Hashable, Sendable, Identifiable {
    public let name: String
    /// SVG path data, one per drawn element. A path that starts with "F" is also filled (Lucide's dots).
    public let paths: [String]
    public let tags: [String]
    /// Lucide category ids (`arrows`, `multimedia`).
    public let categories: [String]
    /// Names the icon had before (`home` for `house`): kept so a search for the old name still finds it.
    public let aliases: [String]

    /// Set by `IconLibrary` for an icon of a set: a short key for its kept picture (`IconArtist`). Nil for a built-in
    /// icon, which is drawn directly.
    public var pictureKey: Int?

    public var id: String { name }

    /// The other words it is found by ("Also found as"): old names first, then tags.
    public var otherWords: [String] { aliases + tags }

    public init(name: String, paths: [String], tags: [String] = [], categories: [String] = [], aliases: [String] = []) {
        self.name = name; self.paths = paths; self.tags = tags; self.categories = categories; self.aliases = aliases
    }
}

/// The built-in icons, loaded once from the bundle (the app's or the pane's) and searchable by name, old names and tags.
public final class IconSet: Sendable {
    /// Lucide's release ("1.50.0"); empty when the resource is missing.
    public let version: String
    public let icons: [LineIcon]
    /// Category ids with their titles, sorted by title.
    public let categories: [(id: String, title: String)]
    private let index: [String: Int]

    init(version: String, icons: [LineIcon], categories: [(id: String, title: String)]) {
        self.version = version; self.icons = icons; self.categories = categories
        var index: [String: Int] = [:]
        for (i, icon) in icons.enumerated() { index[icon.name] = i }
        for (i, icon) in icons.enumerated() { for alias in icon.aliases where index[alias] == nil { index[alias] = i } }
        self.index = index
    }

    /// The set shipped with the app (read on first use).
    public static let lucide: IconSet = load()

    /// The icon with this name, or with this old name.
    public func icon(named name: String) -> LineIcon? { index[name].map { icons[$0] } }

    public func title(ofCategory id: String) -> String { categories.first { $0.id == id }?.title ?? id }

    /// Icons matching every word of `query` (in the name, an old name or a tag), best first: the name itself, a name
    /// that starts with the word, a name that has it, an old name, a tag. In `category` only, when given. An empty query
    /// gives every icon (of the category) in name order.
    public func search(_ query: String, category: String? = nil) -> [LineIcon] {
        Self.rank(query, pool: category.map { id in icons.filter { $0.categories.contains(id) } } ?? icons)
    }

    /// The icons of `pool` matching every word of `query`, ranked as `search` ranks them; `pool` itself for an empty query.
    /// `IconLibrary` ranks an icon set's icons with it too.
    static func rank(_ query: String, pool: [LineIcon]) -> [LineIcon] {
        let words = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        guard !words.isEmpty else { return pool }
        var scored: [(score: Int, icon: LineIcon)] = []
        for icon in pool {
            var total = 0
            var matchedAll = true
            for word in words {
                guard let score = Self.score(word, icon) else { matchedAll = false; break }
                total += score
            }
            if matchedAll { scored.append((total, icon)) }
        }
        return scored.sorted { $0.score != $1.score ? $0.score < $1.score : $0.icon.name < $1.icon.name }.map(\.icon)
    }

    private static func score(_ word: String, _ icon: LineIcon) -> Int? {
        let name = icon.name
        if name == word { return 0 }
        if name.hasPrefix(word) { return 1 }
        if name.split(separator: "-").contains(where: { $0.hasPrefix(word) }) { return 2 }
        if icon.aliases.contains(where: { $0 == word || $0.hasPrefix(word) }) { return 3 }
        if icon.tags.contains(word) { return 4 }
        if icon.tags.contains(where: { $0.hasPrefix(word) || $0.split(separator: " ").contains { $0.hasPrefix(word) } }) { return 5 }
        if name.contains(word) { return 6 }
        return nil
    }

    // MARK: Loading

    static func load() -> IconSet {
        guard let url = Resources.url("lucide-icons", "json"), let data = try? Data(contentsOf: url),
              let set = decode(data) else { return IconSet(version: "", icons: [], categories: []) }
        return set
    }

    static func decode(_ data: Data) -> IconSet? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = root["lucide"] as? String, let rows = root["icons"] as? [[Any]] else { return nil }
        let titles = (root["categories"] as? [String: String]) ?? [:]
        let icons: [LineIcon] = rows.compactMap { row in
            guard row.count >= 5, let name = row[0] as? String, let paths = row[1] as? [String] else { return nil }
            return LineIcon(name: name, paths: paths, tags: row[2] as? [String] ?? [], categories: row[3] as? [String] ?? [],
                            aliases: row[4] as? [String] ?? [])
        }
        let categories = titles.map { (id: $0.key, title: $0.value) }.sorted { $0.title < $1.title }
        return IconSet(version: version, icons: icons, categories: categories)
    }

    /// Lucide's LICENSE file as shipped (ISC, and MIT for the Feather icons); empty when it is missing.
    public static let licenseText: String = Resources.url("Lucide-LICENSE", "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
}

/// Files in `Resources/`: copied into the app's and the pane's bundle by `scripts/build.sh`; in a development build
/// (`swift run`, `swift test`) read from the repository.
public enum Resources {
    private final class Token {}

    /// `ext` may be empty (`NOTICE`, which sits in the repository's root).
    public static func url(_ name: String, _ ext: String) -> URL? {
        let type = ext.isEmpty ? nil : ext
        if let url = Bundle(for: Token.self).url(forResource: name, withExtension: type) { return url }
        if let url = Bundle.main.url(forResource: name, withExtension: type) { return url }
        guard let repo = SourceTree.root else { return nil }
        let file = ext.isEmpty ? name : name + "." + ext
        for folder in [repo.appendingPathComponent("Resources"), repo] {
            let source = folder.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: source.path) { return source }
        }
        return nil
    }
}
