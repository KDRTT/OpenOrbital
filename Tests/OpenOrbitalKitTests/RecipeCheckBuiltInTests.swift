import Foundation
import Testing
@testable import OpenOrbitalCore

/// Release review (2026-12-20), finding 2: `--validate-recipe` (and so the GitHub check) held a recipe against nothing,
/// while the app sets aside one that clashes with a built-in recipe. The check now loads the shipped recipes and refuses
/// such a file with the words the app's settings show.
struct RecipeCheckBuiltInTests {
    static func fixture(_ name: String) throws -> Data { try Data(contentsOf: DuplicateKeyTests.folder.appendingPathComponent(name)) }

    static func check(_ name: String, builtIns: [ValidatedRecipe]? = nil) throws -> RecipeCheck.Report {
        let data = try fixture(name)
        return RecipeCheck.run(paths: ["f"], builtIns: builtIns) { _ in data }
    }

    @Test func theShippedRecipesAreLoaded() {
        let recipes = RecipeCheck.builtInRecipes()
        let ids = Set(recipes.map(\.id))
        for id in ["openorbital.claude", "openorbital.music", "openorbital.solidcraft", "openorbital.spacemouse-enterprise",
                   "openorbital.spacemouse-wireless", "openorbital.cadmouse-pro-wireless"] {
            #expect(ids.contains(id), "\(id)")
        }
        #expect(recipes.contains { $0.language != nil }, "the shipped language files")
        #expect(recipes.allSatisfy { $0.source == .builtIn })
    }

    @Test func aRecipeForABuiltInAppIsRefusedAsTheAppSetsItAside() throws {
        let report = try Self.check("app/a38-builtin-app-clash.openorbital-recipe")
        #expect(report.status == 1)
        #expect(report.lines == ["f: refused (code set-aside, path app): “M” is set aside: “Music”, which comes with Open Orbital, already has a recipe for the app “com.apple.Music”."])
        // The same file against no built-in recipe passes the validator itself: the clash is the registry's.
        #expect(try Self.check("app/a38-builtin-app-clash.openorbital-recipe", builtIns: []).status == 0)
    }

    @Test func aDeviceRecipeForABuiltInDeviceIsRefused() throws {
        let report = try Self.check("device/d08-wireless-receiver.openorbital-recipe")
        #expect(report.status == 1)
        let line = try #require(report.lines.first)
        #expect(line.hasPrefix("f: refused (code set-aside, path match): “Six Keys” is set aside: "), "\(line)")
        #expect(line.contains("which comes with Open Orbital, already has the device"), "\(line)")
    }

    @Test func theWordsAreTheAppsOwn() throws {
        // What the registry says when the app loads the same file beside the built-in recipes.
        let recipe = try RecipeValidator.read(try Self.fixture("app/a38-builtin-app-clash.openorbital-recipe"), source: .user)
        let registry = RecipeRegistry(loader: { (RecipeCheck.builtInRecipes(), []) })
        let problems = registry.setUserRecipes([recipe])
        let problem = try #require(problems.first)
        let report = try Self.check("app/a38-builtin-app-clash.openorbital-recipe")
        #expect(report.lines == ["f: refused (code \(problem.code), path app): \(problem)"])
    }

    @Test func aRecipeThatClashesWithNothingIsOk() throws {
        let robot = try Data(contentsOf: RecipeGuidesTests.fixtures.appendingPathComponent("app-1-robotarm.openorbital-recipe"))
        let report = RecipeCheck.run(paths: ["r"]) { _ in robot }
        #expect(report.status == 0 && report.lines.first?.hasPrefix("r: ok (kind app,") == true, "\(report.lines)")
        // A language file with a built-in one's id is allowed beside it (it is read first, per key), as in the app.
        let dutch = try Data(contentsOf: RecipeGuidesTests.root.appendingPathComponent("Resources/Languages/nl.core.openorbital-recipe"))
        let language = RecipeCheck.run(paths: ["l"]) { _ in dutch }
        #expect(language.status == 0, "\(language.lines)")
    }
}
