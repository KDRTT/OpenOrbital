import Foundation

/// The language setting between `Strings` and UserDefaults (docs/history/DESIGN-languages.md, section 2): `Strings` reads and writes
/// nothing, so this does. The stored tag is `general.language`; absent means "follow macOS". A stored tag that is
/// malformed or not installed is kept as it is and `Strings` falls back to macOS's language for it.
public enum LanguageSetting {
    /// Hands macOS's languages and the stored choice to `strings` (at launch, and whenever the stored value changed).
    /// Raises the revision only when something differs, so a repeated call redraws nothing.
    public static func apply(_ settings: AppSettings, to strings: Strings = .shared, system: [String] = Strings.preferredLanguages) {
        if strings.systemLanguages != system { strings.setSystemLanguages(system) }
        let stored = settings.language
        if strings.preference != stored { strings.setPreference(stored) }
    }

    /// The user chose `tag` (nil: "Follow macOS"): stores it (nil removes the key) and switches at once.
    public static func choose(_ tag: String?, in settings: AppSettings, strings: Strings = .shared) {
        settings.language = tag
        strings.setPreference(settings.language)
    }

    /// What the General page's language row shows.
    public struct Row: Equatable, Sendable {
        /// The language "Follow macOS" gives now, by its own name.
        public var followName: String
        /// English first, then every other installed language, each by its own name.
        public var choices: [InstalledLanguage]
        /// The tag of the chosen entry; nil is "Follow macOS" (also for a stored tag that is not installed).
        public var selection: String?
        /// Only English is installed: the row says languages are added as recipe files.
        public var onlyEnglish: Bool { choices.count <= 1 }
    }

    public static func row(strings: Strings = .shared) -> Row {
        let english = InstalledLanguage(tag: Strings.english, name: "English")
        let installed = strings.languages.filter { $0.tag != Strings.english }
        let choices = [english] + installed
        func name(of tag: String) -> String { choices.first { $0.tag == tag }?.name ?? tag }
        let followed = strings.systemLanguage
        let chosen = strings.preference.flatMap(LanguageTag.normalized)
        let selection = chosen.flatMap { tag in choices.contains { $0.tag == tag } ? tag : nil }
        return Row(followName: name(of: followed), choices: choices, selection: selection)
    }
}
