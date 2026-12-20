import Combine
import Foundation
import Testing
@testable import OpenOrbitalCore
import OpenOrbitalSettingsUI

// Stage C step 8: choosing the language and switching it without a restart. Every test uses its own `Strings` and its own
// defaults, never `Strings.shared`.

private func settings() -> AppSettings {
    AppSettings(defaults: UserDefaults(suiteName: "csm-test-lang-\(UUID().uuidString)")!)
}

private func table(_ tag: String, _ name: String) -> LanguageTable {
    LanguageTable(id: "lang.\(tag).core", language: tag, languageName: name, texts: ["a": tag])
}

struct LanguagePickerTests {
    @Test func launchHandsStoredAndSystemToTheLookup() {
        let strings = Strings(systemLanguages: [], preference: nil)
        strings.install(table("nl", "Nederlands")); strings.install(table("fr", "Français"))
        let stored = settings()
        LanguageSetting.apply(stored, to: strings, system: ["fr-BE", "en"])
        #expect(strings.language == "fr" && strings.preference == nil)            // follows macOS
        stored.language = "nl"
        LanguageSetting.apply(stored, to: strings, system: ["fr-BE", "en"])
        #expect(strings.language == "nl" && strings.preference == "nl")           // the stored choice wins
        let revision = strings.revision
        LanguageSetting.apply(stored, to: strings, system: ["fr-BE", "en"])
        #expect(strings.revision == revision)                                     // nothing differs: nothing redraws
    }

    @Test func choosingStoresAndSwitchesAtOnce() {
        let strings = Strings(systemLanguages: ["en"])
        strings.install(table("nl", "Nederlands"))
        let stored = settings()
        LanguageSetting.choose("nl", in: stored, strings: strings)
        #expect(stored.defaults.string(forKey: "general.language") == "nl" && strings.language == "nl")
    }

    @Test func followMacOSRemovesTheKey() {
        let strings = Strings(systemLanguages: ["en"])
        strings.install(table("nl", "Nederlands"))
        let stored = settings()
        LanguageSetting.choose("nl", in: stored, strings: strings)
        LanguageSetting.choose(nil, in: stored, strings: strings)
        #expect(stored.defaults.object(forKey: "general.language") == nil)
        #expect(strings.preference == nil && strings.language == "en")
    }

    @Test func aMalformedOrMissingStoredTagFallsBackAndStaysStored() {
        let strings = Strings(systemLanguages: ["nl"])
        strings.install(table("nl", "Nederlands"))
        let stored = settings()
        for bad in ["not a tag!", "xx", "pt-BR"] {
            stored.language = bad
            LanguageSetting.apply(stored, to: strings, system: ["nl"])
            #expect(strings.language == "nl")                                      // macOS's language, not an error
            #expect(stored.defaults.string(forKey: "general.language") == bad)     // never deleted
            #expect(LanguageSetting.row(strings: strings).selection == nil)       // the row shows Follow macOS
        }
    }

    @Test func theRowListsEnglishAlwaysAndEveryInstalledLanguage() {
        let none = Strings(systemLanguages: ["nl"])
        var row = LanguageSetting.row(strings: none)
        #expect(row.choices.map(\.tag) == ["en"] && row.choices[0].name == "English")
        #expect(row.onlyEnglish && row.followName == "English" && row.selection == nil)

        let one = Strings(systemLanguages: ["nl-BE"], preference: "nl")
        one.install(table("nl", "Nederlands"))
        row = LanguageSetting.row(strings: one)
        #expect(row.choices.map(\.name) == ["English", "Nederlands"] && !row.onlyEnglish)
        #expect(row.followName == "Nederlands" && row.selection == "nl")

        let several = Strings(systemLanguages: ["de"], preference: "en")
        several.install(table("nl", "Nederlands")); several.install(table("fr", "Français")); several.install(table("en", "English"))
        row = LanguageSetting.row(strings: several)
        #expect(row.choices.map(\.tag) == ["en", "fr", "nl"])                     // English once, first
        #expect(row.followName == "English" && row.selection == "en")
    }

    @MainActor @Test func theRevisionReachesAnObserver() async {
        let strings = Strings(systemLanguages: ["en"])
        strings.install(table("nl", "Nederlands"))
        let observer = StringsRevision(strings)
        let before = observer.revision
        LanguageSetting.choose("nl", in: settings(), strings: strings)
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(observer.revision > before && observer.revision == strings.revision)
    }

    @MainActor @Test func theStoreFollowsTheStoredKeyAndWritesIt() {
        let strings = Strings(systemLanguages: ["en"])
        strings.install(table("nl", "Nederlands"))
        let defaults = UserDefaults(suiteName: "csm-test-lang-\(UUID().uuidString)")!
        let store = SettingsStore(defaults: defaults, linked: false, strings: strings, systemLanguages: { ["en"] })
        #expect(strings.language == "en")
        store.setLanguage("nl")
        #expect(defaults.string(forKey: "general.language") == "nl" && strings.language == "nl")
        // Another process (the pane) wrote the key: reload follows it.
        defaults.set("en", forKey: "general.language")
        store.reload()
        #expect(strings.language == "en")
        defaults.removeObject(forKey: "general.language")
        store.reload()
        #expect(strings.preference == nil)
    }

    @Test func theKeyIsStoredAndBackedUp() throws {
        let key = try #require(StoredKeys.all.first { $0.pattern == "general.language" })
        #expect(key.type == .string && !key.meaning.isEmpty)
        #expect(Strings.preferenceKey == "general.language" && AppSettings.languageKey == "general.language")
        let checked = try Backup.read(BackupTests.file(["general.language": "pt-BR"]))
        #expect(checked.backup.settings["general.language"] != nil)
    }
}
