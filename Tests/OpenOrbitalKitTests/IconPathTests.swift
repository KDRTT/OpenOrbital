import Testing
import Foundation
import CoreGraphics
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing

/// The icon set's path grammar (`IconPath`, docs/history/PLAN-open-platform.md, "Path grammar"): one refusal per rule, every path
/// the app ships passes, the drawing code reads every path it passes, and the reading is linear.
struct IconPathTests {
    typealias P = IconPath.Problem

    func problem(_ text: String) -> P? {
        do { _ = try IconPath.check(text); return nil } catch { return error as? P }
    }

    @Test func pathsInEveryAllowedFormPass() throws {
        let good: [(String, Int)] = [
            ("M4 20V10a6 6 0 0 1 6-6h10", 11), ("M4.039-9.69", 2), ("M.5.5", 2), ("M3 3a1 1 0 011 1", 9),
            ("m2 2 4 4", 4), ("M1 2 3 4Z m1 1 2 2z", 8), ("M 1 , 2", 2), ("   M1 2", 2), ("M1 2 ", 2), ("M-96 96", 2), ("M0 0a96 96 -360 0 1 1 1", 9), ("M0 0A1 1 135 0 1 2 2", 9),
            ("M0 0C1 2 3 4 5 6s1 2 3 4Q1 2 3 4t5 6", 18), ("M0 0H1h2V3v4L5 6l7 8", 10), ("M0 0zM1 1", 4), ("M0 0Z", 2),
            ("M-.5-.5", 2), ("M1,2,3,4", 4), ("M0 0A1 1 0 1 0 2 2 3 3 0 0,1 4 4", 16),
            ("M" + "-0." + String(repeating: "0", count: 20) + "1 0", 2),                       // 24 characters
        ]
        for (text, count) in good {
            #expect(try IconPath.check(text) == count, "\(text)")
        }
    }

    @Test func onlyTheGrammarsCharactersAreAllowed() {
        for (text, bad) in [("M1 2e3", "e"), ("M1 +2", "+"), ("M1\t2", "\t"), ("M1 2\n", "\n"), ("M1 2;", ";"), ("M1 2B3 4", "B"),
                            ("M1 ٣", "٣"), ("M1 1\u{202E}", "\u{202E}"), ("M1 1F", "F"), ("url(#a)", "u"), ("M1 1E3", "E")] {
            #expect(problem(text) == .badCharacter(bad), "\(text)")
        }
    }

    @Test func aPathStartsWithAMove() {
        for text in ["L1 2", "1 2", ",M1 2", "", "   ", "z", "h1"] { #expect(problem(text) == .doesNotStartWithMove, "\(text)") }
    }

    @Test func numbersFollowTheirPattern() {
        #expect(problem("M1 2L5. 3") == .badNumber("."))
        #expect(problem("M-") == .badNumber("-"))
        #expect(problem("M1 2L--3 4") == .badNumber("--3"))
        #expect(problem("M1 .") == .badNumber("."))
        #expect(problem("M1 -.") == .badNumber("-."))
        let long = "0." + String(repeating: "0", count: 22) + "1"                         // 25 characters
        #expect(problem("M1 " + long) == .longNumber(long))
        #expect(problem("M1 -" + String(repeating: "0", count: 24)) == .longNumber("-" + String(repeating: "0", count: 24)))
        #expect(problem("M96.0001 0") == .outOfRange("96.0001", limit: 96))
        #expect(problem("M0 -97") == .outOfRange("-97", limit: 96))
        #expect(problem("M0 0c1 2 3 4 5 100") == .outOfRange("100", limit: 96))
        // An arc's radii are values like any other; its rotation is an angle, at most 360 degrees.
        #expect(problem("M0 0a97 1 0 0 1 2 2") == .outOfRange("97", limit: 96))
        #expect(problem("M0 0a1 97 0 0 1 2 2") == .outOfRange("97", limit: 96))
        #expect(problem("M0 0a1 1 360.5 0 1 2 2") == .outOfRange("360.5", limit: 360))
        #expect(problem("M0 0a1 1 0 0 1 97 2") == .outOfRange("97", limit: 96))
        #expect(problem("M0 0a1 1 0 0 1 2 2 1 1 -361 0 1 2 2") == .outOfRange("-361", limit: 360))
    }

    @Test func arcFlagsAreOneCharacter() {
        #expect(problem("M0 0A1 1 0 2 0 5 5") == .badFlag("2"))
        #expect(problem("M0 0a1 1 0 0 .5 5 5") == .badFlag(".5"))
        #expect(problem("M0 0a1 1 0 -1 0 5 5") == .badFlag("-1"))
        #expect(problem("M0 0a1 1 0 0 10 5 5") == .valueCount(command: "a", count: 7))   // 1 is the flag, 0 the x
    }

    @Test func aCommaStandsOnlyBetweenTwoValues() {
        for text in ["M1,,2", "M,1 2", "M1 2,L3 4", "M1 2,", "M1 2Z,M3 4", "M1 , , 2", "M1 2L,3 4"] {
            #expect(problem(text) == .misplacedComma, "\(text)")
        }
    }

    @Test func everyLetterHasWholeGroupsOfItsValues() {
        #expect(problem("M1") == .valueCount(command: "M", count: 2))
        #expect(problem("M1 2 3") == .valueCount(command: "M", count: 2))
        #expect(problem("M1 2L") == .valueCount(command: "L", count: 2))
        #expect(problem("M1 2LZ") == .valueCount(command: "L", count: 2))
        #expect(problem("M1 2C1 2 3 4 5") == .valueCount(command: "C", count: 6))
        #expect(problem("M1 2A1 1 0 0 1 5") == .valueCount(command: "A", count: 7))
        #expect(problem("M1 2S1 2 3") == .valueCount(command: "S", count: 4))
        #expect(problem("M1 2h") == .valueCount(command: "h", count: 1))
        #expect(problem("M1 2Z3 4") == .valueAfterClose("Z"))
        #expect(problem("M1 2z 3") == .valueAfterClose("z"))
    }

    @Test func aPathHasAtMost300Values() {
        #expect(problem("M0 0" + String(repeating: " 1 1", count: 149)) == nil)
        #expect(problem("M0 0" + String(repeating: " 1 1", count: 150)) == .tooManyValues)
        #expect(problem("M0 0" + String(repeating: "a1 1 0 0 1 1 1", count: 42)) == nil)
        #expect(problem("M0 0" + String(repeating: "a1 1 0 0 1 1 1", count: 43)) == .tooManyValues)   // flags count
    }

    /// The pen stays inside −96…96: relative values add up, control points count, and so do the ones `S` and `T` mirror.
    @Test func thePenStaysInsideFourGrids() {
        #expect(problem("m96 96" + String(repeating: "l96 96", count: 149)) == .pointOutside(command: "l"))
        #expect(problem("m90 0l5 0l5 0") == .pointOutside(command: "l"))
        #expect(problem("M0 0h96h1") == .pointOutside(command: "h"))
        #expect(problem("M0 -90v-7") == .pointOutside(command: "v"))
        #expect(problem("M90 90c10 0 0 0 0 0") == .pointOutside(command: "c"))
        #expect(problem("M90 90C90 90 96 96 90 90") == nil)
        #expect(problem("M90 0C80 0 80 0 90 0S90 0 90 0") == .pointOutside(command: "S"))   // mirrors to 100
        #expect(problem("M90 0Q80 0 90 0T90 0") == .pointOutside(command: "T"))
        #expect(problem("M90 0Q80 0 90 0L91 0T90 0") == nil)                                // after L, T does not mirror
        #expect(problem("M0 0a1 1 0 0 1 96 0a1 1 0 0 1 1 0") == .pointOutside(command: "a"))
        #expect(problem("m90 90zm7 0") == .pointOutside(command: "m"))                      // after z the pen is back at 90
        #expect(problem("M-96-96L96 96") == nil)
    }

    @Test func aPathHasAtMost11SubpathsAndItsDotsAreCounted() throws {
        #expect(problem(String(repeating: "M0 0h1", count: 11)) == nil)
        #expect(problem(String(repeating: "M0 0h1", count: 12)) == .tooManySubpaths)
        #expect(problem("M0 0" + String(repeating: " 1 1", count: 20)) == nil)              // pairs after M are lines, not sub-paths
        #expect(try IconPath.read("M1 1zM2 2h1M3 3L3 3m0 0") == IconPath.Summary(values: 11, subpaths: 4, zeroLength: 2))
        #expect(try IconPath.read("M12 12h.01").zeroLength == 0)                              // Lucide's dot is not zero length
        #expect(try IconPath.read("M1 1z").zeroLength == 1 && IconPath.read("M1 1").zeroLength == 0)
    }

    /// The largest numbers in the built-in set, which the caps sit a third above.
    @Test func lucidesLargestCounts() throws {
        var perPath = 0, perIcon = 0, dots = 0, values = 0
        for icon in IconSet.lucide.icons {
            let summaries = try icon.paths.map { try IconPath.read($0.hasPrefix("F") ? String($0.dropFirst()) : $0) }
            perPath = max(perPath, summaries.map(\.subpaths).max() ?? 0)
            perIcon = max(perIcon, summaries.reduce(0) { $0 + $1.subpaths })
            dots = max(dots, summaries.reduce(0) { $0 + $1.zeroLength })
            values = max(values, summaries.reduce(0) { $0 + $1.values })
        }
        #expect(perPath == 8 && perIcon == 20 && dots == 2 && values == 193)
        #expect(IconPath.maxSubpaths == 11 && RecipeValidator.maxIconSubpaths == 27 && RecipeValidator.maxIconDots == 3)
    }

    /// An arc whose radius the SVG rules scale past 400 units is drawn as a line.
    @Test func anArcScaledFarPastTheGridIsALine() throws {
        #expect(problem("M0 0a.005 96 0 1 1 1 0") == nil)
        let flat = try #require(SVGPath.path("M0 0a.005 96 0 1 1 1 0")).boundingBoxOfPath
        #expect(flat.height == 0 && flat.width == 1)
        let round = try #require(SVGPath.path("M0 0a96 96 0 1 1 1 0")).boundingBoxOfPath
        #expect(round.height > 100)
        #expect(SVGPath.maxArcRadius == 400)
    }

    @Test func everyProblemSaysWhyInOneCleanClause() {
        let problems: [P] = [.badCharacter("\u{202E}"), .doesNotStartWithMove, .badNumber(String(repeating: "9", count: 300)),
                             .longNumber("1"), .outOfRange("1", limit: 96), .badFlag("2"), .misplacedComma, .valueCount(command: "A", count: 7),
                             .valueAfterClose("Z"), .tooManyValues, .tooManySubpaths, .pointOutside(command: "c")]
        for problem in problems {
            #expect(!RecipeText.breaksRule(problem.description) && !problem.description.contains(String(repeating: "9", count: 41)))
        }
    }

    // MARK: What the app ships, and what the drawing code reads

    /// Every Lucide path the app ships passes the same grammar an added set must follow (checked 2026-12-13: 7,625
    /// paths), and `SVGPath` reads each to its end.
    @Test func everyLucidePathPassesTheIconValidator() throws {
        var count = 0
        for icon in IconSet.lucide.icons {
            for data in icon.paths {
                let path = data.hasPrefix("F") ? String(data.dropFirst()) : data
                #expect(path.unicodeScalars.count <= IconPath.maxCharacters)
                #expect(throws: Never.self, "\(icon.name): \(path)") { _ = try IconPath.check(path) }
                #expect(SVGPath.read(path).complete, "\(icon.name): \(path)")
                count += 1
            }
        }
        #expect(count == 7625)
    }

    /// A path the validator passed but `SVGPath` cannot fully read would be a bug (docs/history/DESIGN-stage-B.md 5.2): random paths
    /// in every form the grammar allows, run together without separators (`1-2`, `.5.5`, a flag touching the next number)
    /// and with numbers of 24 characters, are read to their end, and both readers read the same values in the same order.
    @Test func theDrawingCodeReadsEveryPathTheValidatorPasses() throws {
        var random = SeededRandom(seed: 9)
        let letters = Array("MmLlHhVvCcSsQqTtAaZz")
        var accepted = 0, runTogether = 0, long = 0
        for _ in 0..<10_000 {
            var text = String(repeating: " ", count: Int.random(in: 0..<3, using: &random)) + (Int.random(in: 0..<2, using: &random) == 0 ? "M" : "m")
            text += Int.random(in: 0..<2, using: &random) == 0 ? " " : ""
            text += Self.value(&random) + Self.separator(&random) + Self.value(&random)
            for _ in 0..<Int.random(in: 0..<10, using: &random) {
                let letter = letters[Int.random(in: 0..<letters.count, using: &random)]
                text += Self.spaces(&random) + String(letter) + Self.spaces(&random)
                let count = IconPath.valueCount(UInt8(ascii: letter.unicodeScalars.first!))!
                guard count > 0 else { continue }
                for group in 0..<(1 + Int.random(in: 0..<3, using: &random)) {
                    for index in 0..<count {
                        if group > 0 || index > 0 { text += Self.separator(&random) }
                        let flag = (letter == "a" || letter == "A") && (index == 3 || index == 4)
                        text += flag ? (Int.random(in: 0..<2, using: &random) == 0 ? "0" : "1") : Self.value(&random)
                    }
                }
            }
            var reads = 0
            var checked: [Double]? = []
            guard (try? IconPath.read(text, reads: &reads, values: &checked)) != nil else { continue }
            accepted += 1
            if text.range(of: "[0-9.][-.]|[01][0-9.-]", options: .regularExpression) != nil { runTogether += 1 }
            if text.range(of: "[0-9.-]{24}", options: .regularExpression) != nil { long += 1 }
            let drawn = SVGPath.read(text, recording: true)
            #expect(drawn.complete, "\(text)")
            #expect(drawn.values.map(Double.init) == checked, "\(text)")
        }
        #expect(accepted > 1500 && runTogether > 500 && long > 100, "\(accepted) \(runTogether) \(long)")
        // And the tricky forms by hand.
        for text in ["M4.039-9.69", "M.5.5.5.5", "M3 3a1 1 0 011 1", "M0 0a2 2 0 1,0 4 4", "M1 2 3 4Z m1 1 2 2z", "M-.5-.5L-0 -0",
                     "M0 0a1 1 0 01-1-1", "M0 0a1 1 0 10.5.5", "M1-1l-.5-.5-.5.5z", "M12.345678901234567890123 0"] {
            var reads = 0
            var checked: [Double]? = []
            #expect(throws: Never.self, "\(text)") { _ = try IconPath.read(text, reads: &reads, values: &checked) }
            let drawn = SVGPath.read(text, recording: true)
            #expect(drawn.complete && drawn.values.map(Double.init) == checked, "\(text)")
        }
    }

    /// A value that keeps the pen near the middle: small numbers, sometimes 24 characters long.
    static func value(_ random: inout SeededRandom) -> String {
        let sign = Int.random(in: 0..<3, using: &random) == 0 ? "-" : ""
        switch Int.random(in: 0..<6, using: &random) {
        case 0: return sign + String(Int.random(in: 0..<10, using: &random))
        case 1: return sign + String(Int.random(in: 0..<5, using: &random)) + "." + String(Int.random(in: 0..<1000, using: &random))
        case 2: return sign + "." + String(1 + Int.random(in: 0..<99, using: &random))
        case 3:                                                                       // 24 characters
            let digits = (0..<(sign.isEmpty ? 22 : 21)).map { _ in String(Int.random(in: 0..<10, using: &random)) }.joined()
            return sign + "1." + digits
        case 4: return sign + "0." + String(repeating: "0", count: sign.isEmpty ? 21 : 20) + "1"   // 24 characters, tiny
        default: return sign + String(Int.random(in: 0..<4, using: &random))
        }
    }

    /// Spaces and at most one comma, or nothing: what may stand between two values (nothing runs them together; the
    /// readers then read whatever the grammar makes of it, and must agree).
    static func separator(_ random: inout SeededRandom) -> String {
        switch Int.random(in: 0..<6, using: &random) {
        case 0: return ","
        case 1: return " , "
        case 2: return "  "
        case 3, 4: return ""
        default: return " "
        }
    }

    static func spaces(_ random: inout SeededRandom) -> String { String(repeating: " ", count: Int.random(in: 0..<2, using: &random)) }

    // MARK: Cost

    /// The reading is linear: no byte is looked at more than a few times, whatever the path holds.
    @Test func thePathTokenizerIsLinear() throws {
        let cases = [
            "M0 0" + String(repeating: " 1 1", count: 149),
            "M0 0" + String(repeating: "a1 1 0 011 1", count: 42),
            "M" + String(repeating: " ", count: 3990) + "1 1",
            "M0 0C" + String(repeating: "1.5,2.5 ", count: 147),
            "M0 0L" + String(repeating: "-.5", count: 298),
            "M0 0L" + String(repeating: "  ,  1", count: 298),
            "M1 " + String(repeating: "1", count: 3990),                        // refused: one very long number
            "M1 1" + String(repeating: ",", count: 3990),                        // refused: commas
        ]
        for text in cases {
            var reads = 0
            _ = try? IconPath.check(text, reads: &reads)
            #expect(reads <= 4 * text.utf8.count + 16, "\(reads) reads for \(text.utf8.count) bytes")
        }
    }

    /// The largest set the file limit allows (2 MB, 2,000 icons, 400,000 path values) is validated in well under the bound
    /// on any Mac (about a second in a debug build; the bound is generous so a slow machine never fails it).
    @Test func theLargestSetIsValidatedQuickly() throws {
        let data = Self.largestSet()
        #expect(data.count <= RecipeValidator.maxBytes && data.count > RecipeValidator.maxBytes * 9 / 10)
        let clock = ContinuousClock()
        var set: IconSetRecipe?
        let time = try clock.measure { set = try RecipeValidator.read(data, source: .user).iconSet }
        #expect(set?.icons.count == 2000)
        #expect(set.map { $0.icons.reduce(0) { $0 + $1.paths.count } } == 2000 * 8)
        #expect(time < .seconds(30), "\(time)")
    }

    /// 2,000 icons of 8 paths, 25 values each (400,000 values), padded with spaces to just under 2 MB.
    static func largestSet() -> Data {
        let path = "M1.25 2.5" + String(repeating: "l1.125-2.25", count: 8) + "a3 3 0 0 1 4.5 4.5"
        var icons: [String] = []
        for n in 0..<2000 {
            icons.append(#"{"name":"i\#(n)","paths":["# + Array(repeating: "\"" + path + "\"", count: 8).joined(separator: ",")
                         + #"],"tags":["edge","round"]}"#)
        }
        let head = #"{"format":"openorbital.recipe","kind":"icons","formatVersion":1,"id":"com.example.big","name":"Big","license":"MIT","prefix":"big","icons":["#
        var text = head + icons.joined(separator: ",") + "]}"
        text += String(repeating: " ", count: max(0, RecipeValidator.maxBytes - text.utf8.count - 1))
        return Data(text.utf8)
    }
}
