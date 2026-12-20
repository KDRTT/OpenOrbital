import Foundation

// `OpenOrbital --print-stored-keys` (developer): the table of stored settings keys, as `StoredKeys` has it. Pure: the command
// in `Sources/OpenOrbital/main.swift` prints the lines and reads nothing else.

public extension StoredKeys {
    /// The group a pattern's keys belong to in a backup, as a word: general, device, blocks or recipes.
    static func groupName(of entry: StoredKey) -> String {
        switch entry.groupKind {
        case .general: "general"
        case .device: "device"
        case .blocks: "blocks"
        case .recipes: "recipes"
        }
    }

    /// `StoredKeys.all` as a table: a header, then one line per entry with its pattern, type, backup group and meaning,
    /// in columns separated by two spaces.
    static func printedTable() -> [String] {
        let rows = [["pattern", "type", "group", "meaning"]]
            + all.map { [$0.pattern, $0.type.rawValue, groupName(of: $0), $0.meaning] }
        let widths = (0..<3).map { column in rows.map { $0[column].count }.max() ?? 0 }
        return rows.map { row in
            (0..<3).map { row[$0].padding(toLength: widths[$0], withPad: " ", startingAt: 0) }.joined(separator: "  ") + "  " + row[3]
        }
    }
}
