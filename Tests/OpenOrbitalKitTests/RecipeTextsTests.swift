import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

// Stage C step 6 (docs/history/DESIGN-languages.md, section 5): the texts that come from recipes are shown translated. Each test
// has its own `Strings` and registry (the registry installs its language files there), so nothing here touches
// `Strings.shared`; the code under test reads the registry through `RecipeRegistry.$override`.

@MainActor
struct RecipeTextsTests {
    typealias F = LanguageFixture

    static let enterpriseID = "openorbital.spacemouse-enterprise"
    static let musicID = "openorbital.music"
    static let claudeID = "openorbital.claude"

    /// A language file translating `recipe` into Dutch.
    static func dutch(_ recipe: String, _ texts: [String: Any]) throws -> ValidatedRecipe {
        var object = F.object("nl-claude")
        object["id"] = "lang.nl." + recipe
        object["name"] = "Test"
        object["translates"] = recipe
        object["texts"] = texts
        return try F.read(RecipeFixture.data(object))
    }

    static var music: ValidatedRecipe { get throws { try dutch(musicID, ["name": "Muziek", "command.music.open.label": "Open Muziek"]) } }
    static var enterprise: ValidatedRecipe {
        get throws { try dutch(enterpriseID, ["key.fit.label": "Passend", "drawing.top.key.fit.text": "PAS", "name": "SpaceMouse Enterprise NL"]) }
    }

    /// The built-in recipes, the Enterprise's replaced by `enterprise` when given; a Dutch Mac.
    static func registry(enterprise: ValidatedRecipe? = nil, system: [String] = ["nl-BE"]) -> (RecipeRegistry, Strings) {
        let strings = Strings(systemLanguages: system)
        let builtIn = Recipes.builtIn.map { $0.id == enterpriseID ? (enterprise ?? $0) : $0 }
        return (RecipeRegistry(loader: { (builtIn, []) }, strings: strings), strings)
    }

    /// The Enterprise's recipe with its own `translations` field.
    static func enterpriseWithTranslations(_ translations: [String: [String: String]]) throws -> ValidatedRecipe {
        let url = F.root.appendingPathComponent("Resources/Recipes/\(enterpriseID).openorbital-recipe")
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        object["translations"] = translations
        return try RecipeValidator.read(RecipeFixture.data(object), source: .builtIn)
    }

    // MARK: A language file

    @Test func aLanguageFileChangesTheShownTextsAndNothingStored() throws {
        let (registry, _) = Self.registry()
        registry.setUserRecipes([try F.read("nl-core"), try F.read("nl-claude"), try Self.music, try Self.enterprise])
        #expect(registry.problems.isEmpty, "\(registry.problems)")
        RecipeRegistry.$override.withValue(registry) {
            // A command label, a block label, a module name and summary.
            let (claude, newChat) = ModuleCatalog.command("claude.newchat")!
            #expect(claude.shownLabel(newChat) == "Nieuwe chat")
            #expect(ActionText.short(.command("claude.newchat")) == "Nieuwe chat")
            #expect(ModuleCatalog.block("claude.chats").map { $0.module.shownLabel($0.block) } == "Recente chats")
            #expect(claude.shownSummary == "Scherm · zijtoetsen · kantelen scrolt")
            let music = ModuleCatalog.module(withID: "music")!
            #expect(music.shownName == "Muziek" && ActionText.short(.showLayer("music")) == "Muziek")
            #expect(music.shownSummary == "Screen · transport · volume", "a field the file leaves out stays the recipe's")
            // A device's key label, its drawing's text and its name.
            #expect(EnterpriseKeyID.fit.label == "Passend")
            #expect(EnterpriseKeyID.esc.label == "Esc")
            #expect(DeviceKind.spaceMouseEnterprise.displayName == "SpaceMouse Enterprise NL")
            let recipe = DeviceKind.spaceMouseEnterprise.recipe!
            let drawing = recipe.drawings.first { $0.id == "top" }!
            #expect(recipe.shownText(of: drawing.keys.first { $0.key == "fit" }!, in: drawing) == "PAS")

            // The stored values, ids and layouts keep the recipe's own text.
            #expect(newChat.label == "New chat" && newChat.id == "claude.newchat" && music.name == "Music")
            #expect(ModuleCatalog.all.map(\.id) == ["claude", "music", "solidcraft"])
            #expect(recipe.name == "SpaceMouse Enterprise" && recipe.key("fit")?.label == "Fit")
            let layouts = DeviceLayouts(device: "spaceMouseEnterprise")
            #expect(layouts.screen(.app("com.apple.Music")).name == "Music")
        }
        // The device screen: the key draws the translated label, and runs the same command.
        let snapshot = RecipeModule.snapshot(of: registry, modules: [])
        #expect(snapshot.keys["music.open"]?.face.label == "Open Muziek")
        #expect(snapshot.keys["music.open"]?.face.action == .command("music.open"))
        #expect(snapshot.commands["music.open"]?.recipeName == "Muziek")
        // The menu: the device's name.
        let input = StatusMenu.Input(mode: .running(.own), connected: ["spaceMouseEnterprise": "USB"],
                                     settings: AppSettings(defaults: Recipes.defaults()), registry: registry)
        #expect(StatusMenu.build(input).first?.first?.title == "SpaceMouse Enterprise NL · Own screen")
    }

    // MARK: The recipe's own translations

    @Test func aRecipesOwnTranslationsAreUsedAndLoseToALanguageFile() throws {
        let own = try Self.enterpriseWithTranslations(["nl": ["key.fit.label": "Past", "key.iso.label": "Iso NL"]])
        let (registry, strings) = Self.registry(enterprise: own)
        // No core table for Dutch: the language shown is English, so the recipe's own Dutch is not used either (rule 3).
        RecipeRegistry.$override.withValue(registry) {
            #expect(strings.language == "en")
            #expect(EnterpriseKeyID.iso.label == "ISO" && EnterpriseKeyID.fit.label == "Fit")
        }
        registry.setUserRecipes([try F.read("nl-core")])
        RecipeRegistry.$override.withValue(registry) {
            #expect(strings.language == "nl")
            #expect(EnterpriseKeyID.iso.label == "Iso NL" && EnterpriseKeyID.fit.label == "Past", "nl-BE finds the recipe's nl")
        }
        registry.setUserRecipes([try F.read("nl-core"), try Self.enterprise])
        RecipeRegistry.$override.withValue(registry) {
            #expect(EnterpriseKeyID.fit.label == "Passend", "the language file wins")
            #expect(EnterpriseKeyID.iso.label == "Iso NL", "the recipe's own fills what the file lacks")
        }
    }

    // MARK: A stranger's text

    @Test func anOverLongOrDirtyTranslationIsNotUsed() throws {
        let (registry, strings) = Self.registry()
        registry.setUserRecipes([try F.read("nl-core")])
        let key = { (field: String) in LanguageRecipe.lookupKey(recipe: Self.claudeID, field: field) }
        // A table that skipped the validator: 41 characters for a 40-character label; a hint of 7 for 6; a direction
        // override (installed as U+FFFD); only spaces.
        strings.install(LanguageTable(id: "lang.nl.openorbital.claude", language: "nl", translates: Self.claudeID, origin: .added, texts: [
            key("command.claude.newchat.label"): String(repeating: "x", count: 41),
            key("command.claude.send.label"): "Ver\u{202E}stuur",
            key("command.claude.stop.label"): "   ",
            key("command.claude.search.label"): String(repeating: "z", count: 40),
        ]))
        RecipeRegistry.$override.withValue(registry) {
            let claude = ModuleCatalog.module(withID: "claude")!
            let label = { (id: String) in claude.shownLabel(claude.commands.first { $0.id == id }!) }
            #expect(label("claude.newchat") == "New chat")
            #expect(label("claude.send") == "Send")
            #expect(label("claude.stop") == "Stop")
            #expect(label("claude.search") == String(repeating: "z", count: 40), "exactly the limit is used")
        }
        // The recipe's own translations get the same treatment.
        #expect(RecipeTexts.shown("⌘Z", recipe: Self.claudeID, field: "command.claude.undo.hint",
                                  own: ["nl": ["command.claude.undo.hint": "⌘Z long"]], registry: registry) == "⌘Z")
        #expect(RecipeTexts.shown("Fit", recipe: Self.enterpriseID, field: "key.fit.label",
                                  own: ["nl": ["key.fit.label": "Pa\u{2066}s"]], registry: registry) == "Fit")
        #expect(RecipeTexts.shown("Fit", recipe: Self.enterpriseID, field: "key.fit.label",
                                  own: ["nl": ["key.fit.label": "Pas"]], registry: registry) == "Pas")
        // A field no language file may translate always shows the recipe's text.
        #expect(RecipeTexts.shown("claude.newchat", recipe: Self.claudeID, field: "command.claude.newchat.id",
                                  own: ["nl": ["command.claude.newchat.id": "x"]], registry: registry) == "claude.newchat")
    }

    // MARK: Back to the originals

    @Test func switchingTheLanguageBackRestoresTheOriginals() throws {
        let (registry, strings) = Self.registry()
        registry.setUserRecipes([try F.read("nl-core"), try F.read("nl-claude"), try Self.enterprise])
        RecipeRegistry.$override.withValue(registry) {
            #expect(ActionText.short(.command("claude.newchat")) == "Nieuwe chat" && EnterpriseKeyID.fit.label == "Passend")
            strings.setPreference("en")
            #expect(ActionText.short(.command("claude.newchat")) == "New chat" && EnterpriseKeyID.fit.label == "Fit")
            #expect(DeviceKind.spaceMouseEnterprise.displayName == "SpaceMouse Enterprise")
            strings.setPreference(nil)
            #expect(ActionText.short(.command("claude.newchat")) == "Nieuwe chat")
        }
        #expect(RecipeModule.snapshot(of: registry, modules: []).keys["claude.newchat"]?.face.label == "Nieuwe chat")
        strings.setPreference("en")
        #expect(RecipeModule.snapshot(of: registry, modules: []).keys["claude.newchat"]?.face.label == "New chat")
    }

    @Test func aRecipeTurnedOffNoLongerShowsItsTranslations() throws {
        let (registry, _) = Self.registry()
        let claude = try F.read("nl-claude")
        registry.setUserRecipes([try F.read("nl-core"), claude, try Self.enterprise])
        // The language file switched off.
        registry.setSwitchedOff([claude.id])
        RecipeRegistry.$override.withValue(registry) {
            #expect(ActionText.short(.command("claude.newchat")) == "New chat")
            #expect(EnterpriseKeyID.fit.label == "Passend", "the other file stays on")
        }
        // The translated recipe switched off: what still names it (its switch, a key that needs it) shows its own text.
        registry.setSwitchedOff([Self.enterpriseID])
        RecipeRegistry.$override.withValue(registry) {
            #expect(EnterpriseKeyID.fit.label == "Fit" && DeviceKind.spaceMouseEnterprise.displayName == "SpaceMouse Enterprise")
            #expect(ActionText.short(.command("claude.newchat")) == "Nieuwe chat")
        }
        registry.setSwitchedOff([Self.claudeID])
        RecipeRegistry.$override.withValue(registry) {
            #expect(ModuleCatalog.command("claude.newchat") == nil)
            #expect(ActionText.short(.command("claude.newchat")) == "New chat")
            #expect(RecipeTexts.shown("Claude", recipe: Self.claudeID, field: "name") == "Claude")
        }
    }

    // MARK: Rule 3: the language comes from the core tables

    @Test func aRecipeFileNeverMakesALanguageChoosable() throws {
        let (registry, strings) = Self.registry(system: ["nl"])
        registry.setUserRecipes([try F.read("nl-claude"), try Self.music])
        #expect(strings.languages.isEmpty && strings.language == "en")
        RecipeRegistry.$override.withValue(registry) {
            #expect(ActionText.short(.command("claude.newchat")) == "New chat")
            #expect(ModuleCatalog.module(withID: "music")?.shownName == "Music")
        }
        // Once Open Orbital itself is in Dutch, the recipe follows.
        registry.setUserRecipes([try F.read("nl-core"), try F.read("nl-claude"), try Self.music])
        RecipeRegistry.$override.withValue(registry) {
            #expect(ModuleCatalog.module(withID: "music")?.shownName == "Muziek")
        }
        // A registry without a `Strings` (samples, tests) shows every original.
        let plain = Recipes.registry()
        RecipeRegistry.$override.withValue(plain) { #expect(ActionText.short(.command("claude.newchat")) == "New chat") }
    }
}
