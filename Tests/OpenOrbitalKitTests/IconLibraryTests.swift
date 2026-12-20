import Testing
import AppKit
import CoreGraphics
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Step B9: every icon is found by name through `IconLibrary` (built in, or `<prefix>.<name>` of a set in use), a missing
/// one falls back without a crash, and an icon never draws outside its box.
struct IconLibraryTests {
    let set = try! IconFixture.set()

    @Test func aBareNameIsBuiltInAndADottedNameComesFromItsSet() throws {
        let library = IconLibrary(sets: [set])
        #expect(library.icon(named: "hammer")?.name == "hammer")
        #expect(library.icon(named: "home")?.name == "house")                      // a built-in old name still works
        #expect(library.icon(named: "fillet") == nil)                              // a set's icon is never bare
        let fillet = try #require(library.icon(named: "cad.fillet"))
        #expect(fillet.name == "cad.fillet" && fillet.paths == ["M4 20V10a6 6 0 0 1 6-6h10", "M4 20h16"] && fillet.tags == ["round", "edge"])
        #expect(library.icon(named: "cad.hole")?.paths == ["FM12 12m-3 0a3 3 0 1 0 6 0a3 3 0 1 0-6 0"])   // filled
        #expect(library.icon(named: "cad.nothing") == nil && library.icon(named: "other.fillet") == nil)
        #expect(library.icon(named: "cad.") == nil && library.icon(named: ".fillet") == nil)
        #expect(library.count == IconSet.lucide.icons.count + 2)
    }

    @Test func aReservedOrTakenPrefixIsLeftOut() throws {
        var other = IconFixture.base
        other["id"] = "com.example.other"
        other["icons"] = [["name": "fillet", "paths": ["M1 1h1"]]]
        let second = try IconFixture.set(other)
        let library = IconLibrary(sets: [set, second])
        #expect(library.sets.count == 1 && library.icon(named: "cad.fillet")?.paths.count == 2)       // the first wins
        let reserved = IconSetRecipe(header: set.header, prefix: "lucide", icons: set.icons)              // the validator refuses this
        #expect(IconLibrary(sets: [reserved]).sets.isEmpty)
    }

    @Test func theCurrentLibraryFollowsTheRegistry() throws {
        let registry = try RecipeRegistry([try IconFixture.read(IconFixture.base)])
        RecipeRegistry.$override.withValue(registry) {
            #expect(IconLibrary.current.icon(named: "cad.fillet") != nil)
            registry.setSwitchedOff(["com.example.cad-icons"])
            #expect(IconLibrary.current.icon(named: "cad.fillet") == nil)          // switched off: not found, no crash
            #expect(IconLibrary.current.icon(named: "hammer") != nil)
            registry.setSwitchedOff([])
            registry.remove(id: "com.example.cad-icons")
            #expect(IconLibrary.current.icon(named: "cad.fillet") == nil)          // removed
        }
        RecipeRegistry.$override.withValue(RecipeRegistry()) { #expect(IconLibrary.current.sets.isEmpty) }
    }

    @Test func searchInASetRanksByTheNameWithoutThePrefix() {
        let library = IconLibrary(sets: [set])
        #expect(library.search("fil", in: set).map(\.name) == ["cad.fillet"])
        #expect(library.search("edge", in: set).map(\.name) == ["cad.fillet"])     // a tag
        #expect(library.search("", in: set).map(\.name) == ["cad.fillet", "cad.hole"])
        #expect(library.search("cad", in: set).isEmpty)
    }

    /// The picker shows each set in use as its own section after the built-in one, found by the same search.
    @MainActor @Test func thePickerSearchesTheSetsInUse() throws {
        let registry = try RecipeRegistry([try IconFixture.read(IconFixture.base)])
        func picker(_ query: String, recent: [String] = []) -> IconPicker {
            IconPicker(start: .none, weight: .regular, colour: .white, recent: recent, query: query, onCancel: {}, onChoose: { _, _ in })
        }
        RecipeRegistry.$override.withValue(registry) {
            #expect(picker("fil").setResults.map { $0.icons.map(\.name) } == [["cad.fillet"]])
            #expect(picker("").setResults.first?.icons.count == 2)
            #expect(picker("hammer").setResults.isEmpty && picker("hammer").results.contains { $0.name == "hammer" })
            #expect(picker("").library.count == IconSet.lucide.icons.count + 2)
        }
        RecipeRegistry.$override.withValue(RecipeRegistry()) {
            #expect(picker("fil").setResults.isEmpty)
        }
    }

    // MARK: A recipe's key

    @Test func aRecipeKeyShowsASetsIconOnlyWhileTheSetIsLoaded() {
        let command = AppRecipe.Command(id: "robot.x", label: "Fillet", symbol: "x", icon: "cad.fillet", hint: "F", run: .action(.media(.mute)))
        let loaded = RecipeKey.make(command, icons: IconLibrary(sets: [set]))
        #expect(loaded.face.icon == .line("cad.fillet") && loaded.hint == "F")
        let missing = RecipeKey.make(command, icons: .builtInOnly)                  // falls back to the hint, then the label
        #expect(missing.face.icon == .letters("F") && missing.hint == nil)
        var bare = command
        bare.hint = nil
        #expect(RecipeKey.make(bare, icons: .builtInOnly).face.textPlace == .textOnly)
    }

    @MainActor @Test func theModulesSnapshotUsesItsRegistrysSets() throws {
        var app = RecipeFixture.base
        app["provider"] = nil; app["callsForUser"] = nil
        app["commands"] = [["id": "robot.f", "label": "Fillet", "symbol": "x", "icon": "cad.fillet", "run": "media:mute"]]
        app["blocks"] = []
        let registry = try RecipeRegistry([try RecipeFixture.read(app), try IconFixture.read(IconFixture.base)])
        #expect(RecipeModule.snapshot(of: registry, modules: []).keys["robot.f"]?.face.icon == .line("cad.fillet"))
        registry.setSwitchedOff(["com.example.cad-icons"])
        #expect(RecipeModule.snapshot(of: registry, modules: []).keys["robot.f"]?.face.icon == BlockIcon.none)
    }

    // MARK: Drawing

    /// A built block that names an icon of a set that is not loaded draws a dashed square in the icon's place; with the set
    /// loaded it draws the icon.
    @Test func aBuiltBlockWithAMissingIconShowsADashedSquare() {
        func picture(_ icon: BlockIcon, _ library: IconLibrary) -> [UInt8] {
            BlockArtist.pixels(BuiltBlock(id: "b-x", name: "X", icon: icon, label: ""), icons: library).rgba
        }
        let none = picture(.none, .builtInOnly)
        let missing = picture(.line("cad.fillet"), .builtInOnly)
        let drawn = picture(.line("cad.fillet"), IconLibrary(sets: [set]))
        #expect(missing != none && drawn != none && drawn != missing)
        #expect(picture(.line("no-such-icon"), .builtInOnly) == missing)          // a built-in name this version lacks
    }

    /// An icon whose path runs far outside its 24 grid leaves every pixel outside its box unchanged.
    @Test func anIconIsClippedToItsBox() throws {
        let wild = "M-96-96L96 96M-96 12H96M12-96V96M-90 90a96 96 0 1 1 60-60"
        #expect(try IconPath.check(wild) == 19)
        let bounds = try #require(SVGPath.path(wild)).boundingBoxOfPath
        #expect(bounds.minX < -50 && bounds.maxX > 50)
        // Drawn directly (a built-in icon's way) and through a picture (a set icon's way).
        for name in ["wild", "x.wild"] {
            let icon = LineIcon(name: name, paths: [wild, "F" + wild])
            let size = 64, box = CGRect(x: 20, y: 20, width: 24, height: 24)
            var pixels = [UInt8](repeating: 0, count: size * size * 4)
            var before: [UInt8] = []
            pixels.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: size, height: size))
                before = Array(buffer.bindMemory(to: UInt8.self))
                IconArtist.draw(icon, in: box, weight: .bold, colour: CGColor(red: 1, green: 1, blue: 1, alpha: 1), context: context)
            }
            var inside = 0, outside = 0
            for y in 0..<size {
                for x in 0..<size {
                    let i = (y * size + x) * 4
                    let changed = pixels[i..<i + 4] != before[i..<i + 4]
                    // Rows in memory run from the top: the box covers the same rows either way (it is centred).
                    if box.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
                        if changed { inside += 1 }
                    } else if changed {
                        outside += 1
                    }
                }
            }
            #expect(outside == 0)
            #expect(inside > 100, "\(name)")                                          // and it did draw inside
        }
    }

    /// The costliest icons the limits allow: 1,200 values (4 paths of 296, or 16 of 72), every path filled and stroked.
    static let costliest: [(name: String, paths: [String])] = [
        ("circles", Array(repeating: "M12 12" + String(repeating: "a96 96 0 1 1 0.5 0.5", count: 42), count: 4)),
        ("circles in 16 paths", Array(repeating: "M12 12" + String(repeating: "a96 96 0 1 1 0.5 0.5", count: 10), count: 16)),
        ("ellipses", Array(repeating: "M12 12" + String(repeating: "a96 0.0000000000000000000001 45 1 0 0.5 0.5", count: 42), count: 4)),
        ("curves", Array(repeating: "M-96-96" + String(repeating: "C96-96-96 96 96 96C-96 96 96-96-96-96", count: 24)
                         + "C96-96-96 96 96 96", count: 4)),
        ("lines", Array(repeating: "M-96-96" + String(repeating: "L96 96-96 96 96-96-96-96", count: 37) + "L96 96", count: 4)),
        // The reviewer's dots, as far as the caps let them go: 27 sub-paths, 3 of them a point, the rest tiny.
        ("dots", ["M1 1zM2 2zM3 3z" + String(repeating: "M1 1h.01", count: 8)] + Array(repeating: String(repeating: "M1 1h.01", count: 8), count: 3)),
    ]

    static func icon(_ paths: [String], name: String) -> IconSetRecipe.Icon {
        IconSetRecipe.Icon(name: name, paths: paths, filled: Array(paths.indices))
    }

    /// The worst icon the limits allow strokes in a few milliseconds, even the first time. Measured 2026-12-13, release
    /// build, one icon at 44 points: 4 paths of 296 values of circles 3.3 ms, the same in 16 paths 0.8 ms, curves 0.7 ms,
    /// lines 0.08 ms, ellipses 0.02 ms.
    /// The bound is generous so a slow Mac never fails it; the picture cache pays this once per icon.
    @Test func theCostliestIconStrokesQuickly() throws {
        var worst = Duration.zero
        for (name, paths) in Self.costliest {
            #expect(try paths.reduce(0) { $0 + (try IconPath.check($1)) } <= RecipeValidator.maxIconValues, "\(name)")
            let icon = LineIcon(name: name, paths: paths.map { "F" + $0 })     // no picture: stroked each time
            var pixels = [UInt8](repeating: 0, count: 100 * 68 * 4)
            let time = pixels.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: 100, height: 68, bitsPerComponent: 8, bytesPerRow: 400,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                IconArtist.draw(icon, in: CGRect(x: 10, y: 10, width: 44, height: 44), weight: .bold,     // parse once
                                colour: CGColor(red: 1, green: 1, blue: 1, alpha: 1), context: context)
                return ContinuousClock().measure {
                    for _ in 0..<10 {
                        IconArtist.draw(icon, in: CGRect(x: 10, y: 10, width: 44, height: 44), weight: .bold,
                                        colour: CGColor(red: 1, green: 1, blue: 1, alpha: 1), context: context)
                    }
                } / 10
            }
            print("costliest icon \(name): \(time)")
            worst = max(worst, time)
        }
        // Release: 3.3 ms alone; the bound leaves room for a slow Mac and a busy test run. A debug build draws slower.
        #if DEBUG
        let bound = Duration.milliseconds(500)
        #else
        let bound = Duration.milliseconds(30)
        #endif
        #expect(worst < bound, "\(worst)")
    }

    /// A set's icon is stroked once and then copied: a screen of 12 such keys draws again without stroking.
    @Test func aSetsIconIsStrokedOnceThenCopied() throws {
        let set = IconSetRecipe(header: try IconFixture.set().header, prefix: "slow", icons: [Self.icon(Self.costliest[0].paths, name: "arcs")])
        let icon = try #require(IconLibrary(sets: [set]).icon(named: "slow.arcs"))
        #expect(icon.pictureKey != nil)
        var pixels = [UInt8](repeating: 0, count: 100 * 68 * 4)
        func screen(_ colour: CGColor) {
            pixels.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: 100, height: 68, bitsPerComponent: 8, bytesPerRow: 400,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                for _ in 0..<12 { IconArtist.draw(icon, in: CGRect(x: 10, y: 10, width: 44, height: 44), weight: .bold, colour: colour, context: context) }
            }
        }
        let colour = CGColor(red: 0.2, green: 0.9, blue: 0.4, alpha: 1)
        let key = IconArtist.PictureKey(icon: icon.pictureKey!, width: 44, height: 44, weight: .bold,
                                        colour: try #require(colour.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components))
        screen(colour)
        #expect(IconArtist.hasPicture(key))
        screen(colour)
        #expect(IconArtist.hasPicture(key))
        // A built-in icon is never kept as a picture.
        #expect(IconLibrary.builtInOnly.icon(named: "hammer")?.pictureKey == nil)
    }

    /// The kept pictures are bounded by count and by bytes, and the least recently used go first.
    @Test func thePictureCacheEvictsTheOldest() throws {
        let image = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                           space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        func key(_ n: Int) -> IconArtist.PictureKey { .init(icon: n, width: 2, height: 2, weight: .regular, colour: [1, 1, 1, 1]) }
        var cache = IconArtist.PictureCache()
        for n in 0..<3 { cache.put(key(n), image, bytes: 100, maxCount: 3, maxBytes: 1_000) }
        #expect(cache.get(key(0)) != nil)                                          // 0 is now newer than 1
        cache.put(key(3), image, bytes: 100, maxCount: 3, maxBytes: 1_000)
        #expect(cache.get(key(1)) == nil && cache.get(key(0)) != nil && cache.get(key(2)) != nil && cache.get(key(3)) != nil)
        #expect(cache.entries.count == 3 && cache.bytes == 300)
        // By bytes: a big picture pushes out as many old ones as it needs.
        cache.put(key(4), image, bytes: 850, maxCount: 3, maxBytes: 1_000)
        #expect(cache.bytes <= 1_000 && cache.get(key(4)) != nil && cache.get(key(3)) != nil && cache.entries.count == 2)
        // The same key again replaces, never counts twice.
        cache.put(key(4), image, bytes: 850, maxCount: 3, maxBytes: 1_000)
        #expect(cache.bytes == 950 && cache.entries.count == 2)
        #expect(IconArtist.maxPictures == 512 && IconArtist.maxPictureBytes == 8 * 1024 * 1024)
    }

    /// `SVGPath` never hands Core Graphics a value that is not finite, for any path the grammar passes: tiny and largest
    /// radii, zero radii, start equal to end, every flag, every rotation.
    @Test func noPathTheGrammarPassesGivesANonFinitePoint() throws {
        let radii = ["0", "0.0000000000000000000001", "-0.000000000000000000001", ".001", "1", "12.5", "96", "-96", "0.5"]
        let ends = ["0 0", "0.0000000000000000000001 0", "96 96", "-96 -96", "96-96", "0.5 0", "0 -0.000000000000000000001"]
        let angles = ["0", "45", "90", "-360", "360", "359.999", "0.0000000000000000000001"]
        var count = 0
        for rx in radii {
            for ry in radii {
                for angle in angles {
                    for flags in ["0 0", "0 1", "1 0", "1 1"] {
                        for end in ends {
                            let text = "M0 0a\(rx) \(ry) \(angle) \(flags) \(end)A\(rx) \(ry) \(angle) \(flags) \(end)z"
                            guard (try? IconPath.check(text)) != nil else { Issue.record("refused: \(text)"); continue }
                            let path = try #require(SVGPath.path(text), "\(text)")
                            var finite = true
                            path.applyWithBlock { element in
                                let n = [CGPathElementType.addQuadCurveToPoint: 2, .addCurveToPoint: 3, .closeSubpath: 0][element.pointee.type] ?? 1
                                for i in 0..<n where !(element.pointee.points[i].x.isFinite && element.pointee.points[i].y.isFinite) { finite = false }
                            }
                            #expect(finite, "\(text)")
                            #expect(path.boundingBoxOfPath.width.isFinite, "\(text)")
                            count += 1
                        }
                    }
                }
            }
        }
        #expect(count == 9 * 9 * 7 * 4 * 7)
    }

    /// Only `IconLibrary` makes a drawable icon out of a set's data (the built-in set's loader makes Lucide's): no other
    /// source file builds a `LineIcon` or gives one a picture key.
    @Test func onlyTheLibraryMakesADrawableIconFromASet() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.allObjects as? [URL])
            .filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        var makers: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("LineIcon(") || text.contains(".pictureKey =") { makers.append(file.lastPathComponent) }
        }
        #expect(makers.sorted() == ["IconLibrary.swift", "IconSet.swift"])
    }

    /// Drawing every icon of the largest set the file limit allows stays fast (each frame draws at most 12 keys).
    @Test func theLargestSetDrawsQuickly() throws {
        let set = try #require(try RecipeValidator.read(IconPathTests.largestSet(), source: .user).iconSet)
        let library = IconLibrary(sets: [set])
        let size = 24
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let time = ContinuousClock().measure {
            pixels.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                for icon in set.icons {
                    guard var line = library.icon(named: "big." + icon.name) else { Issue.record("big.\(icon.name)"); continue }
                    line.pictureKey = nil                     // stroked, as the first time: and no picture kept to push others out
                    IconArtist.draw(line, in: CGRect(x: 0, y: 0, width: 24, height: 24), weight: .regular,
                                    colour: CGColor(red: 1, green: 1, blue: 1, alpha: 1), context: context)
                }
            }
        }
        #expect(time < .seconds(30), "\(time)")
    }
}
