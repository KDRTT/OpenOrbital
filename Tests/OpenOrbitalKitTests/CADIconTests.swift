import Testing
import Foundation
import CoreGraphics
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit

/// The app's own CAD icons (`Resources/Recipes/openorbital.cad-icons`, since 0.9.3), used by the SolidCraft recipe.
struct CADIconTests {
    static var set: IconSetRecipe { RecipeRegistry.shared.recipe(id: "openorbital.cad-icons")!.iconSet! }

    /// Names are stored in users' keys as `openorbital.<name>`: every one the SolidCraft recipe uses exists.
    @Test func everyCADIconTheSolidCraftRecipeNamesIsInTheSet() throws {
        let named = ShippedSolidCraft.recipe.commands.compactMap(\.icon).filter { $0.hasPrefix("openorbital.") }
        #expect(named.count == 94)
        for name in named { #expect(IconLibrary.current.icon(named: name) != nil, "\(name)") }
        let used = Set(named.map { String($0.dropFirst("openorbital.".count)) })
        #expect(Set(Self.set.icons.map(\.name)) == used)                          // none is left over
        #expect(Self.set.icons.count == 90)
    }

    /// The thickest line (2.5) is never cut off: every path keeps 1.25 units inside the 24 grid.
    @Test func everyIconKeepsItsMargin() throws {
        let inside = CGRect(x: 0, y: 0, width: 24, height: 24).insetBy(dx: 1.25, dy: 1.25)
        for icon in Self.set.icons {
            for path in icon.paths {
                let box = try #require(SVGPath.path(path)).boundingBoxOfPath
                #expect(inside.insetBy(dx: -0.01, dy: -0.01).contains(box), "\(icon.name): \(box)")
            }
        }
    }

    /// Only the app's own recipe may have the prefix `openorbital`, so an added set can never take its icons' place.
    @Test func thePrefixIsForTheAppsOwnSetOnly() throws {
        let file = try #require(RecipeFiles.builtInFolder).appendingPathComponent("openorbital.cad-icons.openorbital-recipe")
        var top = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        top["id"] = "com.example.cad"
        let data = try JSONSerialization.data(withJSONObject: top)
        #expect(throws: RecipeError.reservedPrefix("openorbital")) { try RecipeValidator.read(data, source: .user) }
        var other = Self.set
        other.header.id = "com.example.cad"
        #expect(IconLibrary(sets: [other]).sets.isEmpty)
        #expect(IconLibrary(sets: [Self.set]).sets.count == 1)
    }

    /// Drawn directly, as the Lucide icons are: a new screen shows all its icons in its first redraw, no dashed squares.
    @Test func theAppsOwnIconsNeverWaitForAPicture() throws {
        for icon in Self.set.icons { #expect(IconLibrary.lineIcon(icon, of: Self.set).pictureKey == nil) }
        var other = Self.set
        other.header.id = "com.example.cad"
        other.prefix = "cad"
        #expect(IconLibrary.lineIcon(other.icons[0], of: other).pictureKey != nil)
    }
}
