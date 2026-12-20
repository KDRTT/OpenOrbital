import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// What reading the Dutch pictures turned up: names and dates that came out half translated.
@MainActor
struct ShownNamesTests {
    typealias F = LanguageFixture

    /// The built-in recipes with Dutch files that came with the app (made up here), on a Dutch Mac.
    static func dutch() throws -> (RecipeRegistry, Strings) {
        let core = LanguageSecurityTests.core("nl", ["import.where.namedButton": "Op het apparaat: {button}", "review.point.placeAndShortcut": "{place}: stuurt {shortcut}",
                                                     "import.point.keyToFront": "Stuurt {shortcut} naar de app vooraan", "import.where.sideKey": "Zijtoets {key}",
                                                     "backup.site.button": "knop {name}", "backup.site.frontApp": "de app vooraan"])
        func recipe(_ id: String, _ texts: [String: Any]) throws -> ValidatedRecipe {
            var object = F.object("nl-claude")
            object["id"] = "lang.nl." + id; object["translates"] = id; object["texts"] = texts
            return try F.read(RecipeFixture.data(object), source: .builtIn)
        }
        let strings = Strings(systemLanguages: ["nl"])
        let shipped = [try LanguageSecurityTests.read(core, source: .builtIn), try recipe("openorbital.music", ["name": "Muziek", "command.music.next.label": "Volgende"]),
                       try recipe("openorbital.cadmouse-pro-wireless", ["key.middle.label": "Middelste knop"])]
        return (RecipeRegistry(loader: { (Recipes.builtIn + shipped, []) }, strings: strings), strings)
    }

    static func review(_ settings: [String: Any], context: ReviewContext) throws -> [String] {
        let backup: [String: Any] = ["format": "openorbital.backup", "formatVersion": 1, "reason": "export", "created": "2026-12-16T10:00:00Z",
                                     "app": ["version": "0.2.0", "build": "1"], "formats": ["backup": 1, "recipe": 1, "layout": 1, "settings": 1],
                                     "settings": settings, "recipes": [Any]()]
        guard case .success(let source) = BackupImport.read(RecipeFixture.data(backup), fileName: "x.openorbital-backup", current: [:], approved: [:]) else { throw CocoaError(.fileReadCorruptFile) }
        let review = source.review(context: context)
        return review.groups.map { ReviewInk.spoken($0.label) } + review.pointGroups.flatMap { group in
            [group.header.map(ReviewInk.spoken) ?? ""] + group.rows.flatMap { [ReviewInk.spoken($0.title)] + $0.details.map(ReviewInk.spoken) }
        }
    }

    /// A backup's keys are named by the app in its own language, and the app in front is no app that could be missing.
    @Test func aBackupsKeysAndDevicesAreNamedInTheLanguageShown() throws {
        let settings: [String: Any] = ["device.cadMouseProWireless.button.middle": "cmd+c", "device.spaceMouseEnterprise.key.esc": "cmd+v",
                                       "device.spaceMouseWireless.bridgeSpeed": 1.5]
        func lines(_ registry: RecipeRegistry, _ strings: Strings) throws -> [String] {
            try Strings.$override.withValue(strings) {
                try RecipeRegistry.$override.withValue(registry) {
                    try Self.review(settings, context: LiveReviewContext.make(approvals: ApprovalFixture().approvals, defaults: Recipes.defaults(), registry: registry))
                }
            }
        }
        let (registry, strings) = try Self.dutch()
        let dutch = try lines(registry, strings)
        #expect(dutch.contains("Op het apparaat: Middelste knop") && dutch.contains("Zijtoets Esc"), "\(dutch)")
        #expect(dutch.contains("Stuurt ⌘C naar de app vooraan"), "\(dutch)")
        let english = try lines(Recipes.registry(), Strings(systemLanguages: ["en"]))
        #expect(english.contains("On the device: Middle button") && english.contains("Side key Esc") && english.contains("Sends ⌘C to the app in front"), "\(english)")
        for line in dutch + english {
            for raw in ["cadMouseProWireless", "spaceMouseWireless", "not installed", "Button Middle", "Key side", "Key button"] { #expect(!line.contains(raw), "\(line)") }
        }
        #expect(english.contains("SpaceMouse Wireless") && english.contains { $0.contains("CadMouse Pro Wireless") })
    }

    /// A chain over keys without labels names each by its place: never "Key side key Esc sends".
    @Test func aChainOfKeysWithoutLabelsNamesTheirPlaces() throws {
        let special = "device.spaceMouseEnterprise.key."
        let lines = try Self.review([special + "esc": "cmd+v", special + "tab": "return"],
                                    context: LiveReviewContext.make(approvals: ApprovalFixture().approvals, defaults: Recipes.defaults(), registry: Recipes.registry()))
        #expect(lines.contains("Side key Esc: sends ⌘V"), "\(lines)")
        #expect(!lines.contains { $0.contains("Key Side key") })
    }

    /// The name on a key whose recipe is off is the one the app's own language gives it.
    @Test func aSwitchedOffBuiltInRecipeKeepsItsShippedName() throws {
        let (registry, strings) = try Self.dutch()
        registry.setSwitchedOff(["openorbital.music"])
        #expect(registry.unavailableModules["music"] == "Muziek")
        #expect(registry.unavailableCommand("music.next").map { [$0.recipe, $0.label] } == ["Muziek", "Volgende"] && registry.unavailableLayer("music") == "Muziek")
        strings.setPreference("en")
        #expect(registry.unavailableModules["music"] == "Music")
    }

    @Test func theLanguageSwitchRenamesAnUnavailableKey() throws {
        let (registry, strings) = try Self.dutch()
        registry.setSwitchedOff(["openorbital.music"])
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                                              settings: Recipes.defaults(), registry: registry)
        controller.start()
        defer { controller.stop() }
        #expect(controller.screenState.unavailable["music"] == "Muziek")
        strings.setPreference("en")
        controller.languageChanged()
        #expect(controller.screenState.unavailable["music"] == "Music")
    }

    /// A date in a sentence is written in the sentence's language, whatever the Mac's is.
    @Test func datesFollowTheLanguageOfTheSheet() throws {
        let day = Date(timeIntervalSince1970: 1_797_170_700)
        let (registry, strings) = try Self.dutch()
        _ = registry.recipes                     // loads the recipes, and installs the languages
        #expect(Strings.$override.withValue(strings) { ReviewWords.addedOn(day) } == "13 december 2026")
        strings.setPreference("en")
        #expect(Strings.$override.withValue(strings) { ReviewWords.addedOn(day) }.contains("December"))
        // An added language does not word the sheets, so it does not write their dates.
        let (_, french) = LanguageSecurityTests.registry([try LanguageSecurityTests.read(LanguageSecurityTests.core(["menu.quit": "Quitter"]))])
        #expect(french.language == "fr" && french.guardedLocale.language.languageCode?.identifier == "en")
    }
}
