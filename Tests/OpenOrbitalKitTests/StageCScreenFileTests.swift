import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

/// "Open a Screen File…" (stage C): the settings button hands the chosen file to the same reader and review sheet as a
/// dropped file, aimed at the scope the user was configuring. One validator and one review for every way in; one
/// function puts a screen file into the settings, and only after Replace (SECURITY.md, "Screen files").
@MainActor
struct StageCScreenFileTests {
    static let target = "com.example.target"

    /// A screen file that names no app (a drop would put it on Any Application).
    static var xcodeFile: Data { RecipeModuleFixture.file("Tests/Fixtures/recipes/layout-1-xcode.openorbital-layout") }

    static func write(_ data: Data, _ name: String) -> URL {
        let url = SafeFolderTests.temporary().appendingPathComponent(name)
        try! data.write(to: url)
        return url
    }

    /// The app's stored settings, without the system's own keys.
    static func stored(_ g: GeneralFixture) -> NSDictionary {
        NSDictionary(dictionary: g.f.settings.defaults.dictionaryRepresentation().filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") })
    }

    /// The sheet's question: its key and the app it names.
    static func question(_ review: RecipeReview) -> ReviewPhrase? {
        for line in review.headerLines { for value in line { if case .phrase(let phrase) = value, phrase.key == .layoutQuestion || phrase.key == .layoutQuestionMode { return phrase } } }
        return nil
    }

    @Test func theButtonsFileGetsAPendingReviewAndChangesNothingBeforeApproval() async {
        let g = GeneralFixture()
        let before = Self.stored(g)
        let layouts = g.store.layouts, blocks = g.store.builtBlocks
        var atSheet: (NSDictionary, Bool, Bool)?
        g.onPresent = { atSheet = (Self.stored(g), g.store.layouts == layouts, g.store.builtBlocks == blocks) }
        await g.arrivals.receiveScreenFile(Self.write(Self.xcodeFile, "xcode.openorbital-layout"), into: .app(Self.target))
        // The same sheet as a dropped file ("Use this screen?", Replace / Cancel) …
        #expect(g.presented.map(\.title) == [.titleOpenScreen])
        #expect(g.presented.first?.buttons.buttons.map(\.key) == [.cancel, .replace])
        // … while it waited, nothing was stored; only Replace stored it.
        #expect(atSheet?.0.isEqual(to: before) == true && atSheet?.1 == true && atSheet?.2 == true)
        #expect(!Self.stored(g).isEqual(to: before) && g.store.layouts.hasScreen(.app(Self.target)))
    }

    @Test func theSheetNamesTheChosenAppNotTheOneInTheFile() async throws {
        let g = GeneralFixture()
        g.answer = .cancel
        await g.arrivals.receiveScreenFile(Self.write(Self.xcodeFile, "xcode.openorbital-layout"), into: .app(Self.target))
        let review = try #require(g.presented.first)
        let phrase = try #require(Self.question(review))
        #expect(phrase.key == .layoutQuestion)
        guard case .app(let app) = phrase.arguments["app"] else { Issue.record("no app"); return }
        #expect(app.bundleID.display == Self.target)
    }

    @Test func cancelChangesNothing() async {
        let g = GeneralFixture()
        let before = Self.stored(g)
        let layouts = g.store.layouts
        g.answer = .cancel
        await g.arrivals.receiveScreenFile(Self.write(Self.xcodeFile, "xcode.openorbital-layout"), into: .app(Self.target))
        #expect(g.presented.count == 1)
        #expect(Self.stored(g).isEqual(to: before))
        #expect(g.store.layouts == layouts && !g.store.layouts.hasScreen(.app(Self.target)))
        #expect(g.told.isEmpty)
    }

    @Test func approvalAppliesToTheChosenScopeNotTheFilesOwn() async throws {
        let g = GeneralFixture()
        let file = try LayoutValidator.read(Self.xcodeFile, device: SettingsStore.layoutDevice).file
        #expect(file.app == nil)
        let anyApp = g.store.layouts.screen(.anyApp)
        await g.arrivals.receiveScreenFile(Self.write(Self.xcodeFile, "xcode.openorbital-layout"), into: .app(Self.target))
        #expect(g.presented.count == 1)
        #expect(g.store.layouts.screen(.app(Self.target)).blocks.count == file.blocks.count)
        #expect(g.store.layouts.screen(.anyApp) == anyApp)                 // not where a drop would have put it
        #expect(g.store.builtBlocks.contains { $0.name == "Build" })     // the file's built blocks joined the library
    }

    @Test func aModeIsNamedOnTheSheetAndGetsTheScreen() async throws {
        let g = GeneralFixture()
        let mode: LayoutScope = .appContext(Self.target, context: "sketch")
        await g.arrivals.receiveScreenFile(Self.write(Self.xcodeFile, "xcode.openorbital-layout"), into: mode)
        let review = try #require(g.presented.first)
        let phrase = try #require(Self.question(review))
        #expect(phrase.key == .layoutQuestionMode)
        #expect(phrase.arguments["mode"] == .system(.make("sketch")))
        #expect(g.store.layouts.hasScreen(mode))
        #expect(!g.store.layouts.hasScreen(.app(Self.target)))           // the app's own screen stays as it was
    }

    @Test func aRefusedFileShowsTheRefusalAndChangesNothing() async {
        let g = GeneralFixture()
        let before = Self.stored(g)
        await g.arrivals.receiveScreenFile(Self.write(Data("{}".utf8), "broken.json"), into: .app(Self.target))
        #expect(g.presented.count == 1 && g.presented[0].buttons.buttons.allSatisfy { $0.role != .confirm })
        #expect(Self.stored(g).isEqual(to: before))
    }

    @Test func readOnlySettingsHideTheButtonAndTakeNoFile() async {
        let g = GeneralFixture()
        g.store.screenFileReceiver = { _, _ in }
        #expect(g.store.canOpenScreenFiles)
        g.f.settings.defaults.set(SettingsFormat.current + 1, forKey: "settings.formatVersion")
        #expect(!g.store.canOpenScreenFiles)
        let before = Self.stored(g)
        await g.arrivals.receiveScreenFile(Self.write(Self.xcodeFile, "xcode.openorbital-layout"), into: .app(Self.target))
        #expect(g.presented.isEmpty && Self.stored(g).isEqual(to: before))
        #expect(g.told == [StageBText.text("arrival.approveFailed")])
    }

    @Test func thePaneHasNoReceiverSoNoButton() {
        let g = GeneralFixture()
        #expect(g.store.screenFileReceiver == nil && !g.store.canOpenScreenFiles)
    }

    // MARK: The sources

    static func sources() -> [(path: String, text: String)] {
        let root = StageBTextTests.repo.appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        return files.map { (String($0.path.dropFirst(StageBTextTests.repo.path.count + 1)), try! String(contentsOf: $0, encoding: .utf8)) }
            .sorted { $0.path < $1.path }
    }

    static func lines(_ text: String, containing needle: String) -> [String] {
        text.components(separatedBy: "\n").filter { $0.contains(needle) && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
    }

    /// No caller puts a `LayoutFile` from outside into the settings without the review: `importFile` (the one merge) is
    /// called only by `SettingsStore.importApprovedLayout`; that takes only an `ApprovedScreenFile`, made only in
    /// `FileArrivals` after the sheet's answer is `.approved`; and the old direct import is gone.
    @Test func noCallerAppliesAScreenFileWithoutTheReview() throws {
        let all = Self.sources()
        #expect(all.count > 50)
        var merges: [String] = [], applies: [String] = [], tokens: [String] = []
        var setMerges: [String] = [], setApplies: [String] = [], setTokens: [String] = []
        for (path, text) in all {
            #expect(Self.lines(text, containing: "importLayout(").isEmpty, "\(path): the direct import is back")
            merges += Self.lines(text, containing: ".importFile(").map { "\(path): \($0)" }
            applies += Self.lines(text, containing: "importApprovedLayout(").map { "\(path): \($0)" }
            tokens += Self.lines(text, containing: "ApprovedScreenFile(").map { "\(path): \($0)" }
            // The same for a version 2 file (2026-12-20): one merge, one apply function, its token made only after the sheet.
            setMerges += Self.lines(text, containing: ".importScreenSet(").map { "\(path): \($0)" }
            setApplies += Self.lines(text, containing: "importApprovedScreenSet(").map { "\(path): \($0)" }
            setTokens += Self.lines(text, containing: "(ApprovedScreenSet(").map { "\(path): \($0)" }
        }
        #expect(setMerges.count == 1 && setMerges[0].hasPrefix("Sources/OpenOrbitalSettingsUI/SettingsStore.swift:"), "\(setMerges)")
        #expect(setApplies.count == 3 && setApplies.contains { $0.contains("func importApprovedScreenSet(_ approved: ApprovedScreenSet)") }, "\(setApplies)")
        #expect(!setApplies.contains { $0.contains("public func importApprovedScreenSet") })
        #expect(setTokens.count == 2 && setTokens.allSatisfy { $0.hasPrefix("Sources/OpenOrbitalSettingsUI/FileArrivals.swift:") }, "\(setTokens)")
        #expect(merges.count == 1 && merges[0].hasPrefix("Sources/OpenOrbitalSettingsUI/SettingsStore.swift:"), "\(merges)")
        // The function, a file's way in, and (stage E, added on purpose) an assistant's proposal's: both through the sheet.
        #expect(applies.count == 3, "\(applies)")
        #expect(applies.contains { $0.hasPrefix("Sources/OpenOrbitalSettingsUI/SettingsStore.swift:") && $0.contains("func importApprovedLayout(_ approved: ApprovedScreenFile)") })
        #expect(!applies.contains { $0.contains("public func importApprovedLayout") })
        #expect(applies.contains { $0.hasPrefix("Sources/OpenOrbitalSettingsUI/FileArrivals.swift:") && $0.contains("settings.importApprovedLayout(ApprovedScreenFile(") })
        #expect(tokens.count == 2 && tokens.allSatisfy { $0.hasPrefix("Sources/OpenOrbitalSettingsUI/FileArrivals.swift:") }, "\(tokens)")
        // The merge sits inside the apply function; the token's initializer is file-private.
        let store = try #require(all.first { $0.path == "Sources/OpenOrbitalSettingsUI/SettingsStore.swift" }).text
        let function = try #require(store.range(of: "func importApprovedLayout(_ approved: ApprovedScreenFile)"))
        let merge = try #require(store.range(of: ".importFile("))
        let next = store.range(of: "\n    }\n", range: function.upperBound..<store.endIndex)
        #expect(function.upperBound < merge.lowerBound && merge.upperBound < (next?.lowerBound ?? store.startIndex))
        let arrivals = try #require(all.first { $0.path == "Sources/OpenOrbitalSettingsUI/FileArrivals.swift" }).text
        #expect(arrivals.contains("fileprivate init(file: LayoutFile, scope: LayoutScope)"))
        #expect(arrivals.contains("fileprivate init(file: ScreenSetFile)"))
        // In FileArrivals both applies come after the guard on the sheet's answer.
        let approved = try #require(arrivals.range(of: "answer == .approved else { return }"))
        let apply = try #require(arrivals.range(of: "settings.importApprovedLayout("))
        let applySet = try #require(arrivals.range(of: "settings.importApprovedScreenSet("))
        #expect(approved.upperBound < apply.lowerBound && approved.upperBound < applySet.lowerBound)
        // The same for a proposal: the sheet's answer first, every answer but `.approved` leaves, then the one call.
        let proposal = try #require(arrivals.range(of: "private func proposal("))
        let body = arrivals[proposal.upperBound...]
        let order = try ["await inbox.review(subject, source: source)", "case .cancelled: return", "case .declined(let reply): return", "case .approved: break",
                         "approvals.approve(bytes, from: .assistant)", "try backUp()", "settings.importApprovedLayout("].map { try #require(body.range(of: $0), "\($0)").lowerBound }
        #expect(order == order.sorted())
    }
}
