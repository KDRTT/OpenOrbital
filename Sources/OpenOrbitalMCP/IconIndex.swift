import Foundation

// The built-in icon names for `search_icons` (docs/history/DESIGN-mcp.md, 3.8), read from Resources/lucide-icons.json without
// AppKit: names, old names, tags and categories only, never the drawings. The search ranks exactly as the settings'
// icon picker does (`IconSet.search` in OpenOrbitalDrawing); `iconSearchMatchesTheSettings` keeps the two equal.

public struct IconIndex: Sendable {
    public struct Icon: Sendable, Equatable {
        public let name: String
        public let tags: [String]
        public let categories: [String]
        public let aliases: [String]
    }

    public let version: String
    public let icons: [Icon]

    static func decode(_ data: Data) -> IconIndex? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = root["lucide"] as? String, let rows = root["icons"] as? [[Any]] else { return nil }
        let icons: [Icon] = rows.compactMap { row in
            guard row.count >= 5, let name = row[0] as? String, row[1] is [String] else { return nil }
            return Icon(name: name, tags: row[2] as? [String] ?? [], categories: row[3] as? [String] ?? [],
                        aliases: row[4] as? [String] ?? [])
        }
        return IconIndex(version: version, icons: icons)
    }

    /// Icons matching every word of `query` (in the name, an old name or a tag), best first.
    public func search(_ query: String) -> [Icon] {
        let words = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        guard !words.isEmpty else { return icons }
        var scored: [(score: Int, icon: Icon)] = []
        for icon in icons {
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

    private static func score(_ word: String, _ icon: Icon) -> Int? {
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
}
