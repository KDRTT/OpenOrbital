import Testing
import AppKit
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit

/// The independent review of step B9 (2026-12-13): no redraw of the device screen makes more than a few new pictures of
/// a set's icons, a press shows its pictures at once, the settings can't push the screen's pictures out, and a set that
/// takes a prefix already in use says so.
struct IconReviewFixTests {
    /// A set of 12 heavy icons (circles of radius 96, 4 paths of 296 values), with its own id so its pictures are its own.
    static func heavySet(_ id: String, prefix: String = "heavy") throws -> IconSetRecipe {
        var header = try IconFixture.set().header
        header.id = id
        let path = "M12 12" + String(repeating: "a96 96 0 1 1 0.5 0.5", count: 42)
        let icons = (0..<12).map { IconSetRecipe.Icon(name: "i\($0)", paths: Array(repeating: path + "M\($0) 0h1", count: 4)) }
        return IconSetRecipe(header: header, prefix: prefix, icons: icons)
    }

    static func screen(_ prefix: String) -> ScreenState {
        let blocks = (0..<12).map { n in
            Block.built(BuiltBlock(id: "b-k\(n)", name: "K", icon: .line("\(prefix).i\(n)"), iconSize: 36, label: "", pressedLook: .fill),
                        keys: [n + 1])
        }
        return BuiltBlockRenderTests.state(blocks)
    }

    static func registry(_ set: IconSetRecipe) throws -> RecipeRegistry {
        try RecipeRegistry([ValidatedRecipe(recipe: .icons(set), source: .user, sensitivePoints: [])])
    }

    @Test func aRedrawMakesAtMostThreePicturesAndTheScreenFillsIn() throws {
        let set = try Self.heavySet("com.example.heavy-frames")
        try RecipeRegistry.$override.withValue(Self.registry(set)) {
            var frames: [(pixels: [UInt16], made: Int, complete: Bool)] = []
            for _ in 0..<12 {
                let budget = IconArtist.PictureBudget()
                let frame = ScreenRenderer.renderFrame(Self.screen("heavy"), budget: budget)
                frames.append((frame.pixels, budget.made, frame.complete))
                if frame.complete { break }
            }
            #expect(frames.allSatisfy { $0.made <= IconArtist.picturesPerFrame })
            // 12 icons, each also in its pressed colour: 24 pictures, 3 a redraw.
            #expect(frames.count == 8 && frames.last?.complete == true && frames.dropLast().allSatisfy { !$0.complete })
            #expect(frames.first?.pixels != frames.last?.pixels)               // the first redraw showed dashed squares
            // Now every key draws, normal or pressed, without making a picture.
            for pressed in [Set<Int>(), Set(1...12)] {
                var state = Self.screen("heavy")
                state.pressed = pressed
                let budget = IconArtist.PictureBudget()
                let frame = ScreenRenderer.renderFrame(state, budget: budget)
                #expect(frame.complete && budget.made == 0, "\(pressed)")
            }
        }
    }

    /// A press shows its pressed picture at once when it was made in advance, and otherwise waits its turn too.
    @Test func thePressedPictureIsMadeInAdvanceWithinTheBudget() throws {
        let set = try Self.heavySet("com.example.heavy-press")
        try RecipeRegistry.$override.withValue(Self.registry(set)) {
            var state = Self.screen("heavy")
            let one = Array(state.layout?.blocks.prefix(1) ?? [])
            state.layout?.blocks = one                                               // one key
            let first = IconArtist.PictureBudget()
            #expect(ScreenRenderer.renderFrame(state, budget: first).complete && first.made == 2)   // normal, then pressed
            state.pressed = [1]
            let pressed = IconArtist.PictureBudget()
            #expect(ScreenRenderer.renderFrame(state, budget: pressed).complete && pressed.made == 0)
        }
    }

    /// A picture that can't be made never asks for another redraw (and the set's icon is not stroked on the frame).
    @Test func aPictureThatCannotBeMadeDoesNotAskForMoreRedraws() throws {
        let set = try Self.heavySet("com.example.heavy-fail")
        let icon = try #require(IconLibrary(sets: [set]).icon(named: "heavy.i0"))
        let budget = IconArtist.PictureBudget()
        let context = try #require(CGContext(data: nil, width: 700, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let drawn = IconArtist.$budget.withValue(budget) {
            IconArtist.draw(icon, in: CGRect(x: 0, y: 0, width: 600, height: 600), weight: .regular,    // over 512 pixels
                            colour: CGColor(red: 1, green: 1, blue: 1, alpha: 1), context: context)
        }
        #expect(!drawn && !budget.incomplete && budget.made == 0)
    }

    /// The controller draws again while pictures wait, and stops after a bounded number of redraws when they never come.
    @MainActor @Test func theControllerRedrawsUntilTheScreenIsCompleteAndNeverForever() throws {
        for (limit, id) in [(3, "com.example.heavy-ctl"), (0, "com.example.heavy-none")] {
            let set = try Self.heavySet(id)
            try RecipeRegistry.$override.withValue(Self.registry(set)) {
                let spy = DefaultFocusTests.Spy(), c = DefaultFocusTests().make(spy)
                c.picturesPerFrame = limit
                c.frontmostChanged(bundleID: "com.apple.finder", pid: 5)
                c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))    // V1: the screen follows the apps
                c.layouts = [Layout(id: "pages", name: "Pages", device: "spaceMouseEnterprise", app: "com.apple.iWork.Pages",
                                    blocks: Self.screen("heavy").layout?.blocks ?? [])]
                c.frontmostChanged(bundleID: "com.apple.iWork.Pages", pid: 5)
                var written: [Int] = []
                for _ in 0..<40 { c.redrawIfNeeded(); written.append(c.framesWritten) }
                let frames = written.last ?? 0
                #expect(written.suffix(10).allSatisfy { $0 == frames }, "\(limit): \(written)")   // it settles
                if limit == 3 { #expect(frames >= 8 && frames <= 10, "\(written)") }
                else { #expect(frames <= StandaloneController.maxIncompleteFrames + 3, "\(written)") }
            }
        }
    }

    /// The settings keep their pictures apart: drawing hundreds of icons in the picker never pushes out the screen's.
    @Test func theSettingsCannotPushOutTheScreensPictures() throws {
        let screenSet = try Self.heavySet("com.example.heavy-screen", prefix: "scr")
        let screenIcon = try #require(IconLibrary(sets: [screenSet]).icon(named: "scr.i0"))
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        IconArtist.draw(screenIcon, in: CGRect(x: 0, y: 0, width: 20, height: 20), weight: .regular, colour: white, context: context)
        let key = try #require(IconArtist.maker(screenIcon, in: CGRect(x: 0, y: 0, width: 20, height: 20), weight: .regular,
                                                colour: white, context: context, pool: .device)?.key)
        #expect(IconArtist.hasPicture(key))
        // 600 icons of other sets, as the picker shows them.
        var header = screenSet.header
        header.id = "com.example.many"
        let many = IconSetRecipe(header: header, prefix: "many",
                                 icons: (0..<600).map { IconSetRecipe.Icon(name: "m\($0)", paths: ["M1 1h\($0 % 20 + 1)"]) })
        let library = IconLibrary(sets: [many])
        for n in 0..<600 {
            let icon = try #require(library.icon(named: "many.m\(n)"))
            _ = IconArtist.image(icon, size: 20, colour: .white).cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        #expect(IconArtist.pictureCount(.settings) >= 100)
        #expect(IconArtist.hasPicture(key))
    }

    // MARK: Names

    @Test func aPrefixAlreadyInUseIsFound() throws {
        let tombstone = RemovedRecipeRecord(name: "Old CAD", prefix: "cad")
        func inUse(id: String = "com.example.new", removed: [String: RemovedRecipeRecord] = [:], stored: [String] = [],
                   recipes: [ValidatedRecipe] = []) -> Bool {
            IconSetRecipe.prefixIsInUse("cad", id: id, removed: removed, storedIconNames: stored, recipes: recipes)
        }
        #expect(!inUse())
        #expect(inUse(removed: ["com.example.old": tombstone]))
        #expect(!inUse(id: "com.example.old", removed: ["com.example.old": tombstone]))               // its own tombstone
        #expect(!inUse(removed: ["com.example.app": RemovedRecipeRecord(name: "App", module: "cad")]))  // a module, not a prefix
        #expect(inUse(stored: ["hammer", "cad.fillet"]))
        #expect(!inUse(stored: ["hammer", "cadx.fillet", "cad"]))
        var app = RecipeFixture.base
        app["commands"] = [["id": "robot.f", "label": "F", "symbol": "x", "icon": "cad.fillet", "run": "media:mute"]]
        app["blocks"] = []
        #expect(inUse(recipes: [try RecipeFixture.read(app)]))
        // An update of the loaded set with this prefix is not a point.
        let loaded = try IconFixture.read(IconFixture.base)
        #expect(!inUse(id: loaded.id, stored: ["cad.fillet"], recipes: [loaded]))
        #expect(inUse(id: "com.example.other", stored: ["cad.fillet"], recipes: [loaded]))
        // The review sheet's point.
        let point = SensitivePoint.takesIconPrefix(prefix: "cad")
        #expect(point.severity == .ordinary && point.description.contains("cad"))
        #expect(!RecipeText.breaksRule(SensitivePoint.takesIconPrefix(prefix: "c\u{202E}").description))
    }

    // MARK: The registry

    /// An added icon set whose prefix is taken is set aside with a problem, like any other clash, and a removed set's
    /// tombstone carries its prefix.
    @Test func aClashingSetIsSetAsideAndATombstoneHasThePrefix() throws {
        let first = try IconFixture.read(IconFixture.base)
        var other = IconFixture.base
        other["id"] = "com.example.other"
        let second = try IconFixture.read(other)
        let registry = RecipeRegistry()
        let problems = registry.setUserRecipes([first, second])
        #expect(registry.iconSets.map(\.id) == ["com.example.cad-icons"])
        #expect(registry.setAsideRecipes.map(\.id) == ["com.example.other"])
        #expect(problems == [.clash(id: "com.example.other", name: "CAD Icons", other: "CAD Icons", what: "the icon set prefix “cad”")])
        let record = try #require(RecipeApprovals.tombstone(first, date: Date(timeIntervalSince1970: 0)))
        #expect(record.kind == .icons && record.prefix == "cad" && record.module == nil && record.name == "CAD Icons")
    }
}
