import Foundation
import OpenOrbitalCore

// Pictures for translators (docs/history/DESIGN-languages.md, section 6): the developer's snapshot commands draw a screen into a
// PNG and write, beside it, which text keys that screen looked up. The app itself never uses this file.

/// `index.json` beside the pictures: each picture with its language, how it was made and its keys, and the other way
/// round each key with its pictures. Every run adds its own picture and leaves the others.
public struct SnapshotIndex: Codable, Equatable, Sendable {
    public struct Picture: Codable, Equatable, Sendable {
        public var language: String
        /// The command's arguments after the file, and its `SNAP_…` variables: enough to make the picture again.
        public var arguments: [String]
        public var environment: [String: String]
        /// Sorted. A key looked up while the screen was drawn: also one behind a closed menu or below the scrolled part.
        public var keys: [String]

        public init(language: String, arguments: [String], environment: [String: String], keys: Set<String>) {
            self.language = language; self.arguments = arguments
            self.environment = environment.filter { $0.key.hasPrefix("SNAP_") }
            self.keys = keys.sorted()
        }
    }

    public static let fileName = "index.json"
    public private(set) var pictures: [String: Picture] = [:]
    /// Text key → the pictures that show it, sorted.
    public private(set) var keys: [String: [String]] = [:]

    public init() {}

    /// Puts a picture in, in place of an earlier one with the same name.
    public mutating func add(_ name: String, _ picture: Picture) {
        pictures[name] = picture
        keys = [:]
        for (name, picture) in pictures.sorted(by: { $0.key < $1.key }) { for key in picture.keys { keys[key, default: []].append(name) } }
    }

    /// The keys of `texts` no picture shows, sorted.
    public func missing(from texts: some Sequence<String>) -> [String] { texts.filter { keys[$0] == nil }.sorted() }

    /// Adds a picture to the index beside it (made when there is none; an unreadable one is not replaced but thrown).
    public static func record(_ picture: Picture, of file: URL) throws {
        let url = file.deletingLastPathComponent().appendingPathComponent(fileName)
        var index = SnapshotIndex()
        if FileManager.default.fileExists(atPath: url.path) { index = try JSONDecoder().decode(SnapshotIndex.self, from: Data(contentsOf: url)) }
        index.add(file.lastPathComponent, picture)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(index) + Data("\n".utf8)).write(to: url)
    }
}

/// The language a snapshot is drawn in (`SNAP_LANGUAGE`): `en` when none is given, whatever the Mac's language is, so the
/// pictures are the same on every Mac; a tag of an installed language; or `keys`, which shows each text's key in its place.
public enum SnapshotLanguage {
    /// The pseudo-language `keys` (a tag no language has).
    public static let keysTag = "qqk"

    public enum Problem: Error, Equatable {
        /// No language file for this tag.
        case notInstalled(String)
        case noEnglishTable
    }

    /// Chooses the language in `strings` and returns its tag. `english`: the English table's texts, for `keys`.
    public static func choose(_ wanted: String?, in strings: Strings, english: [String: LanguageRecipe.Entry]?) throws -> String {
        var tag = wanted ?? Strings.english
        if tag == "keys" {
            guard let english else { throw Problem.noEnglishTable }
            var table = LanguageTable(id: "lang.\(keysTag).core", language: keysTag, languageName: keysTag, plural: .oneOther)
            for (key, entry) in english {
                switch entry {
                case .text: table.texts[key] = key
                case .plural: table.plurals[key] = [.one: key, .other: key]
                }
            }
            strings.install(table)
            tag = keysTag
        }
        guard tag == Strings.english || strings.languages.contains(where: { $0.tag == tag }) else { throw Problem.notInstalled(tag) }
        strings.setPreference(tag)
        return tag
    }
}

/// `SNAP_STATUS`: what the running app would report (a device connected, a battery, an error), as a JSON object of the
/// stored status keys, written into the snapshot's throw-away settings.
public enum SnapshotStatus {
    public struct Problem: Error, Equatable { public var key: String }

    /// Only keys of the status the app writes (`status.…`), with plain values: text, number, yes or no, a list of text, or
    /// text by text.
    public static func read(_ json: String) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { throw Problem(key: "SNAP_STATUS") }
        for (key, value) in object {
            guard key.hasPrefix("status."), value is String || value is NSNumber || value is [String] || value is [String: String] else { throw Problem(key: key) }
        }
        return object
    }
}
