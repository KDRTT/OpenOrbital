import Foundation
import Testing
@testable import OpenOrbitalCore

/// Release review (2026-12-20), findings 6 and 7: what docs/motion-stream.md and docs/REVIEWING-RECIPES.md promise is what
/// the code does. The "Details" list of the stream's guide, each fact against the code; no `too-long` notice is promised
/// (the line framer closes before the line is read).
struct StreamDetailsTests {
    static let root = RecipeGuidesTests.root

    static func text(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    static func details() throws -> String {
        let guide = try text("docs/motion-stream.md")
        let start = try #require(guide.range(of: "\n## Details\n"))
        let end = try #require(guide.range(of: "\n## Versions\n"))
        // One line: the guide wraps its lines anywhere.
        return guide[start.upperBound..<end.lowerBound].split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test func noTooLongNoticeIsPromised() throws {
        let guide = try Self.text("docs/motion-stream.md")
        #expect(!guide.contains("`too-long`"))
        #expect(guide.contains("A line longer than 4,096 bytes closes the\nconnection at once, **without** a notice"))
        #expect(StreamLimits.maxLine == 4096)
    }

    @Test func aHigherVersionIsAnsweredWithOursSilently() throws {
        var session = StreamSession(recipe: try StreamSessionTests.app())
        guard case .hello(let hello, _) = session.receive(StreamSessionTests.hello(3), now: 0) else { Issue.record("no hello"); return }
        #expect(hello.stream == 3 && hello.version == StreamLimits.version && StreamLimits.version == 2)
        #expect(try Self.details().contains(#"a hello with `"stream":3` is answered with `"stream":2`"#))
    }

    @Test func aFirstLineThatIsNoHelloClosesWithoutAWord() throws {
        for line in [#"{"t":"show","kind":"robotarm.status"}"#, #"{"x":1}"#, "nope", #"{"t":"pause"}"#] {
            var session = StreamSession(recipe: try StreamSessionTests.app())
            #expect(session.receive(Data(line.utf8), now: 0) == .close(nil), "\(line)")
        }
        #expect(StreamLimits.helloTimeout == 2)
        #expect(try Self.details().contains("within 2 seconds"))
    }

    @Test func seqStartsAtOneAndCountsTheRestMessage() {
        var writer = StreamMotionWriter(axes: [.x])
        #expect(writer.message([1], now: 0) == .motion(seq: 1, dt: 0, v: [1]))
        #expect(writer.rest(now: 0.01) == .motion(seq: 2, dt: 0.01, v: [0]))
        writer.use(axes: [.y])
        if case .motion(let seq, _, _) = writer.message([0, 1], now: 0.02) { #expect(seq == 3) } else { Issue.record("no motion") }
        var device = StreamMotionWriter(axes: [.x], device: "spaceMouseWireless")
        #expect(device.message([1], now: 0) == .deviceMotion(device: "spaceMouseWireless", seq: 1, dt: 0, v: [1]))
    }

    @Test func theNumbersOfTheDetailsAreTheCodes() throws {
        let details = try Self.details()
        #expect(CapDeflection.deadZone == 20 && CapDeflection.full == 350)
        #expect(details.contains("Below 20 counts") && details.contains("1 at 350 counts"))
        #expect(StreamLimits.maxUnsent == 64 * 1024 && details.contains("64 KB"))
        #expect(StreamLimits.maxWaitingEvents == 32 && details.contains("32 events"))
        #expect(details.contains("`^" + StreamDecoder.commandPattern + "$`"))
        #expect(details.contains("Unicode scalars"))
        #expect(details.contains("reserved for SolidCraft") && details.contains("private and may change"))
        // Text lengths count Unicode scalars: "é" as e and a combining accent is 2 of a title's 24.
        let decomposed = "e\u{0301}"
        let title = String(repeating: decomposed, count: 12)
        let tooLong = title + "x"
        #expect(throws: Never.self) { try StreamDecoder.read(Data(#"{"t":"show","kind":"a.b","title":"\#(title)"}"#.utf8)) }
        #expect(throws: StreamRefusal(code: "text-length", field: "title")) {
            try StreamDecoder.read(Data(#"{"t":"show","kind":"a.b","title":"\#(tooLong)"}"#.utf8))
        }
    }

    @Test func unavailableTakesMoreAndRefusesABadId() throws {
        #expect(try StreamDecoder.read(Data(#"{"t":"unavailable","commands":["sketch.line","plugin:x/y"],"more":true}"#.utf8))
                == .unavailable(["sketch.line", "plugin:x/y"], more: true))
        #expect(throws: StreamRefusal(code: "wrong-type", field: "more")) {
            try StreamDecoder.read(Data(#"{"t":"unavailable","commands":[],"more":"yes"}"#.utf8))
        }
        #expect(throws: StreamRefusal(code: "bad-value", field: "commands")) {
            try StreamDecoder.read(Data(#"{"t":"unavailable","commands":["a b"]}"#.utf8))
        }
    }

    /// docs/REVIEWING-RECIPES.md: a shipped language file words the sheets, so its guarded keys are read word by word.
    @Test func theReviewersGuideSaysShippedLanguageFilesWordTheSheets() throws {
        let guide = try Self.text("docs/REVIEWING-RECIPES.md")
        #expect(!guide.contains("The app never lets a language file word a sheet"))
        #expect(guide.contains("**A pull request that touches `Resources/Languages/`**"))
        #expect(guide.contains("`Sources/OpenOrbitalCore/GuardedTexts.swift`"))
        #expect(guide.contains("word by word"))
        #expect(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent("Sources/OpenOrbitalCore/GuardedTexts.swift").path))
    }

    /// The two sets of axis names (maintainer's decision, 2026-12-20: both stay): the guides' table is `StreamFrame.user`.
    @Test func theAxisNamesTableIsTheFramesSigns() throws {
        #expect(StreamFrame.user([1, 1, 1, 1, 1, 1]) == [1, -1, -1, 1, -1, -1])
        let rows = ["| `x`: pushed right | `x` = `x` |", "| `y`: pulled towards the user | `y` = −`y` (pushed away) |",
                    "| `z`: pushed down | `z` = −`z` (lifted) |", "| `pitch`: turned about `x` | `rx` = `pitch` |",
                    "| `roll`: turned about `y` | `ry` = −`roll` |", "| `yaw`: turned about `z` | `rz` = −`yaw` |"]
        for guide in ["docs/recipes/device.md", "docs/motion-stream.md"] {
            let text = try Self.text(guide)
            for row in rows { #expect(text.contains(row), "\(guide): \(row)") }
        }
        #expect(try Self.text("docs/recipes/app.md").contains("are `rx`, −`ry` and −`rz`"))
    }
}

/// The maintainer's format decisions of 2026-12-20, as the guides state them: the version policy in each guide's
/// "Versions", the stable names, the built-in icons without a prefix.
struct FormatPolicyDocsTests {
    static func text(_ path: String) throws -> String { try StreamDetailsTests.text(path) }

    @Test func everyGuideStatesTheVersionPolicy() throws {
        for guide in ["app", "backup", "device", "icons", "language", "screen"] {
            let text = try Self.text("docs/recipes/\(guide).md")
            let start = try #require(text.range(of: "\n## Versions\n"), "\(guide)")
            let section = text[start.upperBound...]
            #expect(section.contains("**An optional field may be added within a released version**"), "\(guide)")
            #expect(section.contains("**Anything else gets a new version number**"), "\(guide)")
            #expect(section.contains("`tile.pulse`"), "\(guide)")
        }
        #expect(try Self.text("docs/history/PLAN-open-platform.md").contains("**Version policy for released formats"))
        #expect(try Self.text("docs/motion-stream.md").contains("gets a new version number"))
    }

    @Test func theStableNamesAndTheIconNamesAreSaid() throws {
        let readme = try Self.text("docs/recipes/README.md")
        #expect(readme.contains("## Stable names") && readme.contains("`releasedIdentifiersNeverChange`"))
        #expect(try Self.text("docs/recipes/icons.md").contains("The built-in icons keep\n  their names without a prefix"))
    }
}
