import Testing
import AppKit
import CoreGraphics
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit

/// The built-in icon set (Lucide, stage 4b task 1) and how its icons are drawn (task 2).
struct IconSetTests {
    let set = IconSet.lucide

    @Test func theWholeSetLoads() {
        #expect(set.version == "1.50.0")
        #expect(set.icons.count == 1858)
        #expect(set.categories.count == 42)
        #expect(Set(set.icons.map(\.name)).count == set.icons.count)
        // Every icon has a drawing, every drawing parses, and stays on (about) the 24 grid.
        for icon in set.icons {
            #expect(!icon.paths.isEmpty, "\(icon.name) has nothing to draw")
            for data in icon.paths {
                let path = SVGPath.path(data.hasPrefix("F") ? String(data.dropFirst()) : data)
                #expect(path != nil, "\(icon.name): \(data)")
                if let box = path?.boundingBoxOfPath {
                    #expect(box.minX >= -0.5 && box.minY >= -0.5 && box.maxX <= 24.5 && box.maxY <= 24.5, "\(icon.name) leaves the grid: \(box)")
                }
            }
        }
    }

    @Test func noBrandLogos() {
        // Repo rule: no brand logos in the built-in set (Lucide removed its brand icons before 1.0; the script drops any).
        #expect(!set.categories.contains { $0.id == "brands" })
        for name in ["github", "gitlab", "figma", "slack", "twitter", "youtube", "instagram", "facebook", "linkedin", "chrome",
                     "dribbble", "codepen", "trello", "twitch", "framer", "codesandbox"] {
            #expect(set.icon(named: name) == nil, "\(name) is a brand logo")
        }
    }

    @Test func theLicenceIsLucidesFileWhole() throws {
        let text = IconSet.licenseText
        #expect(text.hasPrefix("ISC License\n\nCopyright (c) 2026 Lucide Icons and Contributors"))
        #expect(text.contains("The following Lucide icons are derived from the Feather project:"))
        #expect(text.contains("The MIT License (MIT) (for the icons listed above)\n\nCopyright (c) 2013-present Cole Bemis"))
        #expect(text.hasSuffix("SOFTWARE.\n"))
        // The file shipped is the one in Resources, byte for byte (the build script copies it into the app and the pane).
        let url = try #require(Resources.url("Lucide-LICENSE", "txt"))
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
    }

    @Test func searchFindsByNameTagAndOldName() {
        #expect(set.search("hammer").first?.name == "hammer")
        #expect(set.search("home").contains { $0.name == "house" })                 // an old name
        #expect(set.icon(named: "home")?.name == "house")
        #expect(set.search("construct").contains { $0.name == "hammer" })            // a tag
        #expect(set.search("arrow up").allSatisfy { icon in
            ["arrow", "up"].allSatisfy { word in icon.name.contains(word) || icon.otherWords.contains { $0.contains(word) } } })
        #expect(set.search("").count == set.icons.count)
        #expect(set.search("", category: "arrows").allSatisfy { $0.categories.contains("arrows") })
        #expect(!set.search("", category: "arrows").isEmpty)
        #expect(set.search("zzzz-nothing").isEmpty)
        // The name itself comes first, then names that start with the word.
        let play = set.search("play").map(\.name)
        #expect(play.first == "play")
    }

    // MARK: Paths

    @Test func pathDataReadsEveryCommand() throws {
        let box = { (d: String) in SVGPath.path(d)!.boundingBoxOfPath }
        #expect(box("M5 12h14") == CGRect(x: 5, y: 12, width: 14, height: 0))
        #expect(box("M5 5V19H19v-14z") == CGRect(x: 5, y: 5, width: 14, height: 14))
        #expect(box("m2 2 4 4") == CGRect(x: 2, y: 2, width: 4, height: 4))                // pairs after m are linetos
        #expect(box("M.5.5L1-1") == CGRect(x: 0.5, y: -1, width: 0.5, height: 1.5))       // compact numbers
        #expect(box("M0 0C0 10 10 10 10 0S20-10 20 0").maxX == 20)
        #expect(box("M0 0Q5 10 10 0T20 0").minY < 0)                                      // T mirrors Q's control
        // Arcs: a half circle from (2,12) to (22,12) goes over the top with sweep 1 and under it with sweep 0 (y down).
        let over = box("M2 12a10 10 0 0 1 20 0"), under = box("M2 12a10 10 0 0 0 20 0")
        #expect(abs(over.minY - 2) < 0.01 && abs(over.maxY - 12) < 0.01)
        #expect(abs(under.maxY - 22) < 0.01 && abs(under.minY - 12) < 0.01)
        #expect(abs(box("M3 3a1 1 0 011 1").maxX - 4) < 0.01)                              // flags without separators
        #expect(abs(box("M0 0a2 1 0 1 0 4 0a2 1 0 1 0-4 0z").height - 2) < 0.01)         // an ellipse
        #expect(SVGPath.path("") == nil)
        #expect(SVGPath.path("hello") == nil)
    }

    // MARK: Drawing

    /// White icon on black, `size` pixels square; the grey value of every pixel, row 0 at the top.
    static func picture(_ name: String, size: Int, weight: LineWeight) -> [UInt8] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: size * 4, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.setFill(); NSRect(x: 0, y: 0, width: size, height: size).fill()
        IconArtist.draw(IconSet.lucide.icon(named: name)!, in: CGRect(x: 0, y: 0, width: size, height: size), weight: weight,
                        colour: NSColor.white.cgColor, context: NSGraphicsContext.current!.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        let data = rep.bitmapData!
        return (0..<size * size).map { data[$0 * 4] }
    }

    @Test func linesLandWhereTheyMust() {
        // minus: M5 12h14, 2 wide on the 24 grid: rows 11 and 12, columns 5 to 18.
        let minus = Self.picture("minus", size: 24, weight: .regular)
        func at(_ p: [UInt8], _ x: Int, _ y: Int, _ size: Int = 24) -> UInt8 { p[y * size + x] }
        #expect(at(minus, 12, 11) > 200 && at(minus, 12, 12) > 200)
        #expect(at(minus, 12, 9) < 20 && at(minus, 12, 14) < 20)
        #expect(at(minus, 2, 11) < 20 && at(minus, 21, 11) < 20)
        // circle: r 10 around (12, 12): the ring is lit at the top, bottom and sides, the middle stays dark.
        let circle = Self.picture("circle", size: 24, weight: .regular)
        #expect(at(circle, 12, 2) > 150 && at(circle, 12, 21) > 150 && at(circle, 2, 12) > 150 && at(circle, 21, 12) > 150)
        #expect(at(circle, 12, 12) < 20 && at(circle, 6, 6) < 60)
    }

    @Test func weightsMakeLinesThickerAndStayLegibleAt18() {
        func ink(_ p: [UInt8]) -> Int { p.reduce(0) { $0 + Int($1) } }
        let thin = ink(Self.picture("hammer", size: 18, weight: .thin))
        let regular = ink(Self.picture("hammer", size: 18, weight: .regular))
        let bold = ink(Self.picture("hammer", size: 18, weight: .bold))
        #expect(thin < regular && regular < bold)
        // At 18 px a thin line falls between pixels (Lucide's grid is 24) but still reads: its brightest pixels are over
        // half on; regular and bold light them fully.
        #expect(Self.picture("minus", size: 18, weight: .thin).max()! > 128)
        #expect(Self.picture("minus", size: 18, weight: .regular).max()! > 180)
        #expect(Self.picture("minus", size: 18, weight: .bold).max()! > 220)
    }

    /// Recorded 2026-12-13 on macOS 27.2 (Apple silicon), Lucide 1.50.0. If every value changes after a macOS update and
    /// nothing else changed, record them again (`FIXTURE_DUMP=1 scripts/test.sh` prints them).
    static let recorded: [String: UInt64] = [
        "hammer-18-thin": 0xfdf27872174af35c,
        "hammer-18-regular": 0x932f24f9c0ab7581,
        "hammer-18-bold": 0x36310e2682920a92,
        "hammer-24-thin": 0x2f0f1a71745404be,
        "hammer-24-regular": 0xcff19796a96749bd,
        "hammer-24-bold": 0x1ac66293bee2b10c,
        "house-18-thin": 0xd842f625defdd033,
        "house-18-regular": 0xa626b02b87af2ae4,
        "house-18-bold": 0x44fd527fba21e13c,
        "house-24-thin": 0x5a17b8ada7ee7877,
        "house-24-regular": 0x9b7945c9aca0f2bd,
        "house-24-bold": 0x44c073cc58a9df82,
        "play-18-thin": 0xecda5558ff1da211,
        "play-18-regular": 0x8ab5df5387d49ce3,
        "play-18-bold": 0xfda1ed3472f6b66b,
        "play-24-thin": 0x3f002e7635c82b89,
        "play-24-regular": 0xedb5fc12df161749,
        "play-24-bold": 0x9337110fd1209ff1,
        "settings-18-thin": 0xca6c86de73d19b0e,
        "settings-18-regular": 0x6b6b4f2e957905b2,
        "settings-18-bold": 0x47589e06fdd69e01,
        "settings-24-thin": 0xd3a068e079627108,
        "settings-24-regular": 0x68252ec26ceb2bdc,
        "settings-24-bold": 0x763feb6e57415dc5,
        "chart-scatter-18-thin": 0xdaa1957d7a421f18,
        "chart-scatter-18-regular": 0x4c966f2ba479a379,
        "chart-scatter-18-bold": 0xd771b762b3a4ca66,
        "chart-scatter-24-thin": 0xf287e9389203c522,
        "chart-scatter-24-regular": 0xea173aae891a6c6c,
        "chart-scatter-24-bold": 0x77b642c5a7b5a80,
    ]

    @Test func iconsDrawAsRecorded() {
        for name in ["hammer", "house", "play", "settings", "chart-scatter"] {
            for size in [18, 24] {
                for weight in LineWeight.allCases {
                    let key = "\(name)-\(size)-\(weight.rawValue)"
                    let value = ScreenFixtureTests.fingerprint(Self.picture(name, size: size, weight: weight).map(UInt16.init))
                    if ProcessInfo.processInfo.environment["FIXTURE_DUMP"] == "1" { print("fixture         \"\(key)\": 0x\(String(value, radix: 16)),") }
                    #expect(Self.recorded[key] == value, "\(key) changed")
                }
            }
        }
    }
}
