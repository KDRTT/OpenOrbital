import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

/// The maintainer's decision (2026-12-20): an added app recipe may replace a recipe that comes with the app, but only by
/// saying so (`"replaces": "<built-in id>"`). It takes the built-in recipe's app; the built-in one is set aside as if
/// switched off while the added one is on, and comes back when it is switched off or removed. Without the field the
/// clash stays `set-aside`. Providers stay code: a replacing recipe brings its own module and commands.
struct RecipeReplaceTests {
    static let fixture = RecipeGuidesTests.fixtures.appendingPathComponent("app-1-replaces-music.openorbital-recipe")

    static func data() throws -> Data { try Data(contentsOf: fixture) }

    static func object() throws -> [String: Any] { try JSONSerialization.jsonObject(with: data()) as! [String: Any] }

    static func recipe(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> ValidatedRecipe {
        var object = try object()
        change(&object)
        return try RecipeValidator.read(RecipeFixture.data(object), source: .user)
    }

    /// A registry with the recipes that come with the app.
    static func registry() -> RecipeRegistry { RecipeRegistry(loader: { (RecipeCheck.builtInRecipes(), []) }) }

    @Test func theFileIsReadWithItsPointFirst() throws {
        let recipe = try Self.recipe()
        #expect(recipe.app?.replaces == "openorbital.music")
        #expect(recipe.sensitivePoints.first == .replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music"))
        #expect(SensitivePoint.replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music").severity == .ordinary)
        // Before any other point of the whole recipe on the sheet.
        let points: [SensitivePoint] = [.usesBuiltInPart(provider: "x"), .replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music")]
        #expect(Builder.readsDeviceFirst(points).first == points[1])
    }

    @Test func onlyABuiltInRecipesIdAndNoBuiltInProvider() throws {
        #expect(throws: RecipeError.unknownReplacement("com.example.other")) { try Self.recipe { $0["replaces"] = "com.example.other" } }
        #expect(throws: RecipeError.replacementUsesProvider("music")) { try Self.recipe { $0["provider"] = "music" } }
        #expect(throws: RecipeError.badValue("module", "music")) {
            try Self.recipe { $0["module"] = "music"; $0["commands"] = []; $0["blocks"] = [] }
        }
        #expect(throws: RecipeError.wrongType("replaces")) { try Self.recipe { $0["replaces"] = 1 } }
        // Its own provider name, unknown to the app, is no built-in part.
        #expect(try Self.recipe { $0["provider"] = "tunes" }.app?.provider == "tunes")
    }

    @Test func itTakesTheBuiltInsPlaceAndGivesItBack() throws {
        let registry = Self.registry()
        let mine = try Self.recipe()
        #expect(registry.setUserRecipes([mine]) == [])
        #expect(registry.apps.filter { $0.app == "com.apple.Music" }.map(\.id) == ["com.example.my-music"])
        #expect(registry.isReplaced("openorbital.music") && registry.replacement(of: "openorbital.music")?.id == mine.id)
        #expect(!registry.isSwitchedOff("openorbital.music"))
        // The built-in recipe's commands show as unavailable, under its name.
        #expect(registry.unavailableCommand("music.playpause")?.recipe != nil)
        #expect(registry.recipes.contains { $0.id == "openorbital.music" } == false)

        // Switched off: the built-in one is back.
        registry.setSwitchedOff([mine.id])
        #expect(registry.apps.filter { $0.app == "com.apple.Music" }.map(\.id) == ["openorbital.music"])
        #expect(!registry.isReplaced("openorbital.music") && registry.replacement(of: "openorbital.music") == nil)
        registry.setSwitchedOff([])
        #expect(registry.isReplaced("openorbital.music"))

        // Removed: back too.
        #expect(registry.setUserRecipes([]) == [])
        #expect(registry.apps.filter { $0.app == "com.apple.Music" }.map(\.id) == ["openorbital.music"])
    }

    @Test func withoutTheFieldTheClashStaysSetAside() throws {
        let registry = Self.registry()
        let plain = try Self.recipe { $0.removeValue(forKey: "replaces") }
        let problems = registry.setUserRecipes([plain])
        #expect(problems.map(\.code) == ["set-aside"])
        #expect(registry.apps.filter { $0.app == "com.apple.Music" }.map(\.id) == ["openorbital.music"])
    }

    @Test func aSecondReplacementOfOneBuiltInIsSetAside() throws {
        let registry = Self.registry()
        let first = try Self.recipe()
        let second = try Self.recipe { object in
            object["id"] = "com.example.other-music"; object["module"] = "othermusic"
            object["commands"] = [["id": "othermusic.play", "label": "Play", "symbol": "playpause", "run": "media:playPause"]]
            object["blocks"] = []
        }
        let problems = registry.setUserRecipes([first, second])
        #expect(problems.map(\.code) == ["clash"] && problems.first?.recipeID == second.id)
        #expect(registry.apps.filter { $0.app == "com.apple.Music" }.map(\.id) == [first.id])
    }

    @Test func aTargetThatIsNoBuiltInAppRecipeIsSetAside() throws {
        let registry = Self.registry()
        for target in ["openorbital.nothing", "openorbital.spacemouse-enterprise"] {
            let recipe = try Self.recipe { $0["replaces"] = target }
            let problems = registry.setUserRecipes([recipe])
            #expect(problems.map(\.code) == ["unreadable"], "\(target)")
            #expect(problems.first?.description.contains("is not a recipe for an app that comes with this version") == true)
            #expect(registry.userRecipes.isEmpty)
        }
    }

    @Test func theCommandLineCheckSaysWhatItReplaces() throws {
        let data = try Self.data()
        let report = RecipeCheck.run(paths: ["m"]) { _ in data }
        #expect(report.status == 0)
        #expect(report.lines.first == "m: ok (kind app, id com.example.my-music, replaces openorbital.music, 1 sensitive point)")
        #expect(report.lines.dropFirst().first?.contains("It replaces Open Orbital's own recipe for") == true)
        var object = try Self.object()
        object["replaces"] = "openorbital.nothing"
        let unknown = RecipeCheck.run(paths: ["u"]) { _ in RecipeFixture.data(object) }
        #expect(unknown.status == 1)
        #expect(unknown.lines.first?.hasPrefix("u: refused (code unknown-replacement, path replaces): ") == true)
    }

    @Test func theSheetSaysItAtTheTop() throws {
        let recipe = try Self.recipe()
        let review = RecipeReview.make(.recipe(recipe), source: ReviewSamples.file, context: ReviewSamples.context())
        let first = try #require(review.groups.first?.rows.first)
        #expect(first.kind == .replacesBuiltIn && first.mark == .warning)
        #expect(first.title.key == .pointReplacesBuiltIn)
        #expect(KeysTable.text("review.point.replacesBuiltIn")
                == "Replaces {recipe}, Open Orbital's own recipe for {app}. Its keys and screen take the place of the built-in ones until you switch this off.")
        #expect(KeysTable.text("review.point.replacesBuiltIn.detail")
                == "The built-in recipe's commands and live blocks are not available while this one replaces it.")
    }

    /// Settings › General › Recipes: the built-in row says which added recipe replaces it, and only while that one is on.
    @MainActor @Test func theBuiltInRowSaysWhatReplacesIt() throws {
        let registry = Self.registry()
        let mine = try Self.recipe()
        #expect(registry.setUserRecipes([mine]) == [])
        func row(_ id: String) -> BuiltInRecipeRow? {
            registry.allRecipes.first { $0.id == id }.flatMap { BuiltInRecipeRow($0, on: true, registry: registry) }
        }
        let replaced = try #require(row("openorbital.music")?.replacedBy)
        #expect(replaced == .value("My Music Keys"))
        #expect(GeneralContent.replacedText(replaced).hasPrefix("Replaced by "))
        #expect(GeneralContent.replacedText(replaced).contains("My Music Keys"))
        #expect(row("openorbital.claude")?.replacedBy == nil)
        // Switched off: the built-in recipe is in use again, and its row says nothing more.
        registry.setSwitchedOff([mine.id])
        #expect(try #require(row("openorbital.music")).replacedBy == nil)
    }

    // MARK: Security review of `replaces` (2026-12-20)

    static func review(_ name: String) throws -> Data {
        try Data(contentsOf: DuplicateKeyTests.folder.appendingPathComponent("replaces/" + name))
    }

    /// Blocker: a recipe for Terminal that says it replaces Claude's recipe. Before the fix it loaded, Claude's recipe
    /// went away, and the sheet said "for Terminal".
    @Test func aRecipeForAnotherAppCanNotReplace() throws {
        let data = try Self.review("mismatch-terminal-replaces-claude.openorbital-recipe")
        let recipe = try RecipeValidator.read(data, source: .user)
        let expected = RecipeError.replacementForOtherApp("openorbital.claude", builtInApp: "com.anthropic.claudefordesktop", app: "com.apple.Terminal")
        #expect(expected.code == "unknown-replacement" && expected.path == "replaces")
        #expect(expected.description.contains("“com.anthropic.claudefordesktop”") && expected.description.contains("“com.apple.Terminal”"))

        // The registry sets it aside; Claude's recipe stays.
        let registry = Self.registry()
        let problems = registry.setUserRecipes([recipe])
        #expect(problems.map(\.code) == ["unreadable"] && problems.first?.description.contains("can only replace the one for its own app") == true)
        #expect(registry.userRecipes.isEmpty && !registry.isReplaced("openorbital.claude") && registry.replacement(of: "openorbital.claude") == nil)
        #expect(registry.apps.contains { $0.id == "openorbital.claude" })
        // The clash check (used by --validate-recipe and by the MCP proposal) refuses it with no recipe to name.
        let clash = try #require(registry.clash(with: recipe))
        #expect(clash.0 == nil && clash.1 == expected)
        // The command line refuses it.
        let report = RecipeCheck.run(paths: ["t"]) { _ in data }
        #expect(report.status == 1)
        #expect(report.lines.first?.hasPrefix("t: refused (code unknown-replacement, path replaces): ") == true)
        // The sheet names nothing the file chose as the replaced recipe.
        let review = RecipeReview.make(.recipe(recipe), source: ReviewSamples.file, context: ReviewSamples.context())
        let row = try #require(review.groups.flatMap(\.rows).first { $0.kind == .replacesBuiltIn })
        #expect(row.title.key == .pointReplacesNothing && row.title.arguments["id"] == .file(.identifier("openorbital.claude")))
    }

    @Test func twoReplacementsForDifferentAppsDoNotBothLoad() throws {
        let registry = Self.registry()
        let mine = try Self.recipe()
        let other = try Self.recipe { object in
            object["id"] = "com.example.other"; object["app"] = "com.example.player"; object["module"] = "player"
            object["commands"] = [["id": "player.play", "label": "Play", "symbol": "playpause", "run": "media:playPause"]]
            object["blocks"] = []
        }
        let problems = registry.setUserRecipes([mine, other])
        #expect(problems.map(\.code) == ["unreadable"] && problems.first?.description.contains("com.example.player") == true)
        #expect(registry.userRecipes.map(\.id) == [mine.id] && registry.replacement(of: "openorbital.music")?.id == mine.id)
    }

    /// The sheet's point names the replaced recipe by its own name and its app, from the loaded built-in recipe.
    @Test func theSheetNamesTheReplacedRecipeByItsOwnName() throws {
        let recipe = try Self.recipe { $0["name"] = "Claude" }          // a name chosen to mislead: never used for the point
        let builder = Builder(source: ReviewSamples.file, context: ReviewSamples.context())
        let row = builder.row(.replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music"), owner: .app(recipe.app!), isNew: false)
        #expect(row.title.key == .pointReplacesBuiltIn)
        #expect(row.title.arguments["app"] == builder.appValue("com.apple.Music"))
        #expect(row.title.arguments["recipe"] == .system(.make("Music")))
        // The update sheet's "Still there" line: the app by its macOS name, said once for the whole file.
        let short = try #require(builder.shortForm(.replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music"), owner: .app(recipe.app!)))
        #expect(short == ReviewPhrase(.shortReplacesBuiltIn, ["app": builder.appValue("com.apple.Music")]))
        let still = builder.stillThereRow([.replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music")], owner: .app(recipe.app!))
        #expect(still.title.arguments["points"] == .list([.phrase(short)], .comma))
    }

    /// Point 1: a replacement may not bring a developer team of its own (it would admit that team's programs to the
    /// motion stream without a question).
    @Test func aReplacementKeepsTheBuiltInsTeamOrNone() throws {
        let data = try Self.review("solidcraft-other-team.openorbital-recipe")
        let recipe = try RecipeValidator.read(data, source: .user)
        let registry = Self.registry()
        #expect(registry.clash(with: recipe)?.1 == .replacementTeam("ABCDE12345"))
        #expect(registry.setUserRecipes([recipe]).map(\.code) == ["unreadable"] && !registry.isReplaced("openorbital.solidcraft"))
        let report = RecipeCheck.run(paths: ["s"]) { _ in data }
        #expect(report.lines.first?.hasPrefix("s: refused (code replacement-team, path team): ") == true)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["team"] = "G5QA5U5X2S"
        let same = try RecipeValidator.read(RecipeFixture.data(object), source: .user)
        #expect(registry.clash(with: same) == nil)
        object.removeValue(forKey: "team")
        let none = try RecipeValidator.read(RecipeFixture.data(object), source: .user)
        #expect(registry.clash(with: none) == nil)
    }

    /// Point 4: a replacement may reuse the built-in recipe's screen layer, so the user's screen carries on.
    @Test func aReplacementMayReuseTheBuiltInsLayer() throws {
        let data = try Self.review("reuses-layer.openorbital-recipe")
        let recipe = try RecipeValidator.read(data, source: .user)
        let registry = Self.registry()
        #expect(registry.setUserRecipes([recipe]) == [])
        #expect(registry.apps.first { $0.app == "com.apple.Music" }?.screen?.layer == "music")
        #expect(RecipeCheck.run(paths: ["l"]) { _ in data }.status == 0)
    }
}
