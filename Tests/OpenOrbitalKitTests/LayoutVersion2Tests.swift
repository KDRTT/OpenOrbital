import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Screen files of format version 2 (docs/recipes/screen.md, "Version 2"): every screen of one app in one file, read by the
/// same rules as a version 1 file for each screen, on one review sheet, added all together.
struct LayoutVersion2Tests {
    static let device = "spaceMouseEnterprise"
    static let app = "com.example.robotarm"
    static let folder = RecipeGuidesTests.root.appendingPathComponent("Tests/Fixtures/recipes")
    static func example() throws -> Data { try Data(contentsOf: folder.appendingPathComponent("layout-2-example.openorbital-layout")) }
    static let none = LayoutValidator.KnownNames(commands: [], layers: [], blockKinds: [])

    static func read(_ data: Data) throws -> ValidatedScreenFile { try LayoutValidator.readFile(data, device: device, known: none) }

    static func set(_ data: Data) throws -> ValidatedScreenSet {
        guard case .set(let set) = try read(data) else { throw RecipeError.notJSON }
        return set
    }

    /// A version 2 file from its screens, as JSON text.
    static func file(_ screens: [String], app: String? = LayoutVersion2Tests.app, library: String = "[]", extra: String = "") -> Data {
        let named = app.map { #","app":"\#($0)""# } ?? ""
        return Data(#"{"format":"openorbital.layout","version":2,"device":"spaceMouseEnterprise"\#(named),"screens":[\#(screens.joined(separator: ","))],"builtBlocks":\#(library)\#(extra)}"#.utf8)
    }

    static func error(_ data: Data) -> LayoutFile.ReadError? {
        do { _ = try read(data); return nil } catch { return error as? LayoutFile.ReadError }
    }

    static let pulsing = #"{"id":"b-p","name":"Go","size":1,"tile":{"pulse":true},"behaviour":{"action":"none"}}"#

    @Test func theExampleHoldsThreeScreensEachWithItsPoints() throws {
        let set = try Self.set(Self.example())
        #expect(set.file.app == Self.app && set.file.name == "Robot Arm" && set.file.device == Self.device)
        #expect(set.file.screens.map(\.context) == [nil, "teach", "run"])
        #expect(set.file.screens.allSatisfy { $0.app == Self.app && $0.builtBlocks.isEmpty })
        #expect(set.file.builtBlocks.map(\.id) == ["b-grip"] && set.file.builtBlocks[0].pulse)
        #expect(set.screens[1].file.blocks[1].built?.pulse == true)
        // Each point names its screen (one collector for the whole file).
        #expect(set.screens.map { $0.sensitivePoints.map(\.description) } == [
            ["own screen: key 6 opens a web page on example.com.", "own screen: key esc sends ⎋ to com.example.robotarm."],
            ["screen teach: key enter sends ↩ to com.example.robotarm.", "screen teach: key esc sends ⎋ to com.example.robotarm."],
            ["screen run: key 12 runs “Lock the Mac”."],
        ])
        #expect(set.points.map(\.screens) == [[0], [0], [1], [1], [2]] && set.points.allSatisfy { !$0.library })
        #expect(set.libraryPoints.isEmpty, "the library's block runs on the teach screen")
        #expect(set.sensitivePoints.count == 5)
        // No recipe is loaded: the recipe's block and commands load and are unavailable, with the screen in their path.
        #expect(set.unavailable.map(\.path).contains("screens[0].blocks[0].kind") && set.unavailable.map(\.path).contains("screens[1].blocks[1].built.behaviour.action"))
        #expect(set.unavailable.allSatisfy { $0.path.hasPrefix("screens[") })
    }

    @Test func versionOneFilesAreReadExactlyAsBefore() throws {
        for name in ["layout-1-example", "layout-1-xcode"] {
            let data = try Data(contentsOf: Self.folder.appendingPathComponent(name + ".openorbital-layout"))
            let one = try LayoutValidator.read(data, device: Self.device, known: Self.none)
            #expect(try Self.read(data) == .one(one), "\(name)")
            // Nothing a version 1 file writes has changed: no pulse field unless a tile pulses.
            let text = String(decoding: try one.file.encoded(), as: UTF8.self)
            #expect(!text.contains("pulse") && text.contains(#""version" : 1"#), "\(name)")
        }
        // The single-screen reader of version 1 does not take a version 2 file: every way in reads either (`readFile`).
        #expect(throws: LayoutFile.ReadError.newerVersion(2)) { try LayoutValidator.read(Self.example(), device: Self.device, known: Self.none) }
    }

    @Test func everyRefusalNamesItsScreen() {
        let own = #"{"blocks":[{"kind":"action","keys":[1]}]}"#
        func refused(_ data: Data) -> (String, String?)? { Self.error(data).map { ($0.code, $0.path) } }
        #expect(refused(Self.file([own, #"{"context":"teach","blocks":[{"kind":"action","keys":[1]}]}"#, #"{"context":"run","blocks":[{"kind":"action","keys":[1,5]}]}"#]))!
                == ("bad-block-keys", "screens[2].blocks[0].keys"))
        #expect(refused(Self.file([own, #"{"context":"teach","keys":{"esc":"shell:rm"}}"#]))! == ("bad-run", "screens[1].keys.esc"))
        #expect(refused(Self.file([own, own]))! == ("missing", "screens[1].context"))
        #expect(refused(Self.file([#"{"context":"teach"}"#, #"{"context":"teach"}"#]))! == ("duplicate", "screens[1].context"))
        #expect(refused(Self.file([#"{"context":"Teach"}"#]))! == ("bad-value", "screens[0].context"))
        #expect(refused(Self.file([]))! == ("missing", "screens[0]"))
        #expect(refused(Self.file([own], app: nil))! == ("missing", "app"))
        #expect(refused(Self.file([own], extra: #","screens2":1"#)) == nil, "an unknown field is ignored")
        #expect(refused(Data(#"{"format":"openorbital.layout","version":2,"device":"spaceMouseEnterprise","app":"a.b","screens":{}}"#.utf8))! == ("wrong-type", "screens"))
        #expect(refused(Self.file(["7"]))! == ("wrong-type", "screens[0]"))
        // The limits: 33 screens (32 modes and the app's own), 64 blocks a screen, 2 pulsing tiles a screen.
        let modes = (0..<32).map { #"{"context":"m\#($0)"}"# }
        #expect(refused(Self.file([own] + modes)) == nil)
        #expect(refused(Self.file([own] + modes + [#"{"context":"m99"}"#]))! == ("too-many", "screens"))
        let many = (0..<65).map { _ in #"{"kind":"x.y","keys":[1]}"# }.joined(separator: ",")
        #expect(refused(Self.file([own, #"{"context":"teach","blocks":[\#(many)]}"#]))! == ("too-many", "screens[1].blocks"))
        let three = (1...3).map { #"{"kind":"built","keys":[\#($0)],"built":\#(Self.pulsing.replacingOccurrences(of: "b-p", with: "b-p\($0)"))}"# }
        #expect(refused(Self.file([own, #"{"context":"teach","blocks":[\#(three.prefix(2).joined(separator: ","))]}"#])) == nil)
        #expect(refused(Self.file([own, #"{"context":"teach","blocks":[\#(three.joined(separator: ","))]}"#]))! == ("too-many", "screens[1].blocks[2].built.tile.pulse"))
        #expect(refused(Self.file([own], library: "[" + Array(repeating: Self.pulsing, count: 2).joined(separator: ",") + "]"))! == ("duplicate", "builtBlocks[1].id"))
        // The whole file stays under 256 KB.
        let big = String(repeating: " ", count: LayoutValidator.maxBytes)
        #expect(refused(Self.file([own], extra: #","pad":"\#(big)""#))?.0 == "too-big")
        #expect(refused(Data(#"{"format":"openorbital.layout","version":3,"device":"spaceMouseEnterprise"}"#.utf8))! == ("newer-version", "version"))
    }

    @Test func pulseIsATileFieldOfBothVersions() throws {
        // Version 1: the third pulsing tile is refused with its path, and a pulse that is not a boolean.
        func one(_ blocks: String) -> LayoutFile.ReadError? {
            Self.error(Data(#"{"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise","blocks":[\#(blocks)]}"#.utf8))
        }
        let tiles = (1...3).map { #"{"kind":"built","keys":[\#($0 + 6)],"built":\#(Self.pulsing.replacingOccurrences(of: "b-p", with: "b-q\($0)"))}"# }
        #expect(one(tiles.prefix(2).joined(separator: ",")) == nil)
        #expect(one(tiles.joined(separator: ","))?.path == "blocks[2].built.tile.pulse")
        #expect(one(tiles.joined(separator: ","))?.code == "too-many")
        #expect(one(#"{"kind":"built","keys":[1],"built":{"id":"b-a","tile":{"pulse":"yes"}}}"#) == .refused(.wrongType("blocks[0].built.tile.pulse")))
        // Stored and written only when on.
        var block = BuiltBlock(id: "b-z")
        #expect(!String(decoding: try JSONEncoder().encode(block), as: UTF8.self).contains("pulse"))
        block.pulse = true
        let data = try JSONEncoder().encode(block)
        #expect(String(decoding: data, as: UTF8.self).contains(#""pulse":true"#))
        #expect(try JSONDecoder().decode(BuiltBlock.self, from: data) == block)
        // A library in a list of tiles does not count: only the blocks on a screen do.
        let library = "[" + (1...3).map { Self.pulsing.replacingOccurrences(of: "b-p", with: "b-l\($0)") }.joined(separator: ",") + "]"
        #expect(Self.error(Self.file([#"{"blocks":[]}"#], library: library)) == nil)
    }

    // MARK: The review

    static func context(current: [LayoutScope: ReviewScreen]) -> ReviewContext {
        var context = ReviewSamples.context()
        context.currentScreen = { _, scope in current[scope] }
        return context
    }

    @Test func theSheetNamesEveryScreenWhatItReplacesAndItsPoints() throws {
        let teach = #"{"context":"teach","blocks":[{"kind":"action","keys":[2],"actions":{"2":"key:cmd+v@com.apple.Terminal"},"labels":{"2":"Paste"}}],"keys":{"esc":"key:escape@com.example.robotarm"}}"#
        let run = #"{"context":"run","blocks":[{"kind":"action","keys":[12],"actions":{"12":"system:lockMac"},"labels":{"12":"Lock"}}]}"#
        let own = #"{"blocks":[{"kind":"action","keys":[1],"actions":{"1":"media:mute"}}]}"#
        let library = #"[{"id":"b-web","name":"Docs","behaviour":{"action":"open:https://example.com/docs"}}]"#
        let set = try Self.set(Self.file([own, teach, run], library: library))
        // The user has the app's own screen and its teach screen; not one for run.
        let current: [LayoutScope: ReviewScreen] = [.app(Self.app): ReviewScreen(blocks: [Block(kind: "action", keys: [1], actions: [1: .media(.mute)])], keys: [:]),
                                                    .appContext(Self.app, context: "teach"): ReviewScreen(blocks: [], keys: ["esc": .media(.mute)])]
        let review = RecipeReview.make(.screens(set, device: Self.device), source: ReviewSamples.file, context: Self.context(current: current))
        #expect(review.title == .titleOpenScreens && review.symbol == .recipe)
        #expect(review.buttons.buttons.map(\.key) == [.cancel, .replace] && review.buttons.defaultButton == nil && review.buttons.confirmDelay == 2)
        let text = ReviewSamples.lines(review)
        for line in ["Use these screens for Robot Arm on SpaceMouse Enterprise?",
                     "The app's own screen: replaces yours", "No key changes",
                     "The teach screen: replaces yours", "Display key 2, shown as “Paste”: was nothing, now ⌘V to Terminal",
                     "Esc: was the media key Mute, now Escape to Robot Arm",
                     "The run screen: new", "Display key 12, shown as “Lock”: was nothing, now the action Lock the Mac",
                     "On the teach screen", "Sends Escape to Robot Arm", "Locks the Mac",
                     "Blocks it adds to your library", "Block “Docs”: opening a web page on example.com", "Opens a web page on example.com"] {
            #expect(text.contains(line), "\(line)\n---\n\(text)")
        }
        // Red rows first, each saying where it sits; then one part per screen, in the file's order; then the library.
        let groups = review.groups
        #expect(groups.map(\.kind) == [.danger, .part, .part, .part, .library])
        #expect(groups[0].rows.count == 1 && groups[0].rows[0].details.last == [.phrase(ReviewPhrase(.layoutSetWhereMode, ["mode": .system(.make("teach"))]))])
        #expect(groups[1].header == ReviewPhrase(.layoutSetOwnReplaces) && groups[1].rows.map(\.kind) == [.nothingNew])
        #expect(groups[2].header == ReviewPhrase(.layoutSetModeReplaces, ["mode": .system(.make("teach"))]))
        #expect(groups[2].rows.map(\.kind) == [.displayKeyChange, .sideKeyChange, .keystrokeToOtherApp], "\(groups[2].rows)")
        #expect(groups[3].header == ReviewPhrase(.layoutSetModeAdds, ["mode": .system(.make("run"))]))
        #expect(groups[3].rows.map(\.kind) == [.displayKeyChange, .systemAction])
        // The library's block runs on no screen: its link is a point of the library, and the block joins it.
        #expect(groups[4].rows.map(\.kind) == [.libraryBlock, .opensLink])
        // The points on the sheet are the file's, every one of them.
        #expect(set.sensitivePoints.count == 1 + 1 + 1 + 1, "\(set.sensitivePoints)")
    }

    @Test func anAssistantsSetIsTheSameSheetWithItsReply() throws {
        let set = try Self.set(Self.example())
        let review = RecipeReview.make(.screens(set, device: Self.device), source: ReviewSamples.proposal, context: Self.context(current: [:]))
        #expect(review.title == .titleScreensFromAssistant && review.symbol == .assistant)
        #expect(review.buttons.buttons.map(\.key) == [.dontReplace, .replace] && review.buttons.confirmDelay == 1)
        #expect(review.regions.contains { if case .reply = $0 { true } else { false } })
        #expect(review.groups.filter { $0.kind == .part }.map(\.header) == [ReviewPhrase(.layoutSetOwnAdds),
                                                                             ReviewPhrase(.layoutSetModeAdds, ["mode": .system(.make("teach"))]),
                                                                             ReviewPhrase(.layoutSetModeAdds, ["mode": .system(.make("run"))])])
        // A decline blocks a new proposal for the same app's screens, as for one screen.
        #expect(DeclineMemory.Key(.screens(set, device: Self.device)) == .screen(Self.device, Self.app))
    }

    // MARK: Adding and saving

    @Test func addingPutsEveryScreenInItsPlaceAtOnce() throws {
        let set = try Self.set(Self.example())
        let other = Layout(id: "com.example.other", name: "Other", device: Self.device, app: "com.example.other",
                           blocks: [Block(kind: "action", keys: [3], actions: [3: .media(.next)])])
        let kept = Layout(id: Self.app + "@weld", name: "Arm", device: Self.device, app: Self.app, context: "weld",
                          blocks: [Block(kind: "action", keys: [9], actions: [9: .media(.mute)])])
        var layouts = DeviceLayouts(device: Self.device, layouts: [other], contextLayouts: [kept])
        var library = [BuiltBlock(id: "b-grip", name: "Someone else's")]
        let before = layouts
        let left = layouts.importScreenSet(set.file, library: &library)
        #expect(left == 0)
        #expect(layouts.screen(.app(Self.app)).blocks.map(\.keys) == [[1, 2, 3], [4], [6]])
        #expect(layouts.screen(.appContext(Self.app, context: "teach")).blocks.map(\.keys) == [[1, 2, 3], [4, 5], [6]])
        #expect(layouts.screen(.appContext(Self.app, context: "run")).blocks.map(\.keys) == [[1, 2], [12]])
        #expect(layouts.sideKey("esc", in: .appContext(Self.app, context: "teach")) == .keystroke("escape", .app(Self.app)))
        #expect(layouts.sideKey("fit", in: .app(Self.app)) == .command("robotarm.home"))
        // What the file does not name stays: another app, and a mode the file has no screen for.
        #expect(layouts.screen(.app("com.example.other")) == before.screen(.app("com.example.other")))
        #expect(layouts.screen(.appContext(Self.app, context: "weld")).blocks == kept.blocks)
        // The library takes the file's block once, under a new id because the user's own block has its id; the screen follows.
        #expect(library.count == 2 && library[0].name == "Someone else's" && library[1].name == "Grip" && library[1].pulse)
        let placed = layouts.screen(.appContext(Self.app, context: "teach")).blocks[1].built
        #expect(placed?.id == library[1].id && placed?.id != "b-grip" && placed?.pulse == true)
    }

    @Test func savingAllOfAnAppsScreensReadsBackTheSame() throws {
        let set = try Self.set(Self.example())
        var layouts = DeviceLayouts(device: Self.device)
        var library: [BuiltBlock] = []
        layouts.importScreenSet(set.file, library: &library)
        let (saved, leftOut) = layouts.exportScreenSet(app: Self.app, name: "Robot Arm")
        #expect(leftOut.isEmpty)
        // Its own screen first, then the modes by their ids.
        #expect(saved.screens.map(\.context) == [nil, "run", "teach"])
        #expect(saved.builtBlocks.map(\.id) == ["b-grip"])
        let text = String(decoding: try saved.encoded(), as: UTF8.self)
        #expect(text.contains(#""version" : 2"#) && text.contains(#""screens" : ["#))
        let again = try Self.set(try saved.encoded())
        #expect(again.file == saved)
        var other = DeviceLayouts(device: Self.device)
        var otherLibrary: [BuiltBlock] = []
        other.importScreenSet(again.file, library: &otherLibrary)
        for scope in [LayoutScope.app(Self.app), .appContext(Self.app, context: "teach"), .appContext(Self.app, context: "run")] {
            #expect(other.screen(scope).blocks == layouts.screen(scope).blocks, "\(scope)")
            #expect(other.layout(other.keysLayoutID(scope))?.keys == layouts.layout(layouts.keysLayoutID(scope))?.keys, "\(scope)")
        }
    }

    // MARK: The validator's command line

    @Test func theCommandLineNamesEachScreen() throws {
        let files = ["good.openorbital-layout": try Self.example(),
                     "bad.openorbital-layout": Self.file([#"{"blocks":[]}"#, #"{"context":"teach","blocks":[{"kind":"action","keys":[13]}]}"#])]
        let report = RecipeCheck.run(paths: ["good.openorbital-layout", "bad.openorbital-layout"]) { files[$0] }
        #expect(report.status == 1)
        #expect(Array(report.lines.prefix(4)) == [
            "good.openorbital-layout: ok (kind layout, version 2, device spaceMouseEnterprise, 3 screens, 5 sensitive points)",
            "    screen own: 2 sensitive points",
            "        own screen: key 6 opens a web page on example.com.",
            "        own screen: key esc sends ⎋ to com.example.robotarm.",
        ])
        #expect(report.lines.contains("    screen run: 1 sensitive point"))
        #expect(report.lines.last?.hasPrefix("bad.openorbital-layout: refused (code bad-value, path screens[1].blocks[0].keys[0]): ") == true, "\(report.lines)")
    }

    // MARK: An assistant's proposal

    @Test func anAssistantProposesEveryScreenOfAnApp() async throws {
        let host = ProposalTests.Host()
        let layout = try JSONParser.parse(String(decoding: try Self.example(), as: UTF8.self), maxDepth: 64)
        let answer = try await host.screen(Self.app, layout).get()
        #expect(answer["state"] == "waiting")
        let waiting = try #require(host.queue.waiting.first)
        guard case .screens(let set, let device) = waiting.content else { Issue.record("not a set: \(waiting.content)"); return }
        #expect(device == Self.device && set.file.screens.count == 3 && set.file.app == Self.app)
        #expect(ProposalLine(waiting, appName: { _ in "Robot Arm" }).title == "Review New Robot Arm Screens from Your Assistant…")
        // The file must be for the app the call names.
        var other = try #require(layout.objectValue)
        other["app"] = "com.example.other"
        if case .failure(let error) = await host.screen(Self.app, .object(other)) { #expect(error.code == "appMismatch") } else { Issue.record("taken") }
    }

    @Test func thePreviewDrawsTheScreenAsked() async throws {
        let services = HostServicesTests.services(ApprovalFixture(registry: HostServicesTests.builtIn()))
        let layout = try JSONParser.parse(String(decoding: try Self.example(), as: UTF8.self), maxDepth: 64)
        func png(_ args: JSONObject) async -> Result<String?, BridgeError> {
            await services.answer(MCPCall(op: .previewRender, args: args)).map { $0["png"]?.stringValue }
        }
        let first = try await png(["layout": layout]).get()
        #expect(try await png(["layout": layout, "screen": 0]).get() == first)
        let teach = try await png(["layout": layout, "screen": 1]).get()
        #expect(first != nil && teach != nil && teach != first)
        for args: JSONObject in [["layout": layout, "screen": 3], ["layout": layout, "screen": -1]] {
            if case .failure(let error) = await png(args) { #expect(error.code == "badArguments") } else { Issue.record("drawn: \(args)") }
        }
        // A version 1 file has only its screen 0.
        let one = try JSONParser.parse(String(decoding: try Data(contentsOf: Self.folder.appendingPathComponent("layout-1-example.openorbital-layout")), as: UTF8.self), maxDepth: 64)
        if case .failure(let error) = await png(["layout": one, "screen": 1]) { #expect(error.code == "badArguments") } else { Issue.record("drawn") }
    }

    // MARK: The security review of 2026-12-20 (Tests/Fixtures/layout-2-review/)

    static let review = RecipeGuidesTests.root.appendingPathComponent("Tests/Fixtures/layout-2-review")
    static func reviewFile(_ name: String) throws -> Data { try Data(contentsOf: review.appendingPathComponent(name + ".openorbital-layout")) }

    /// Finding 1: a key labelled "Save" that quits is spelled out on the version 2 sheet exactly as on the version 1 sheet.
    @Test func aVersion2SheetSaysWhatEveryChangedKeyDoes() throws {
        let set = try Self.set(try Self.reviewFile("quit"))
        let two = ReviewSamples.lines(RecipeReview.make(.screens(set, device: Self.device), source: ReviewSamples.file, context: Self.context(current: [:])))
        let one = try LayoutValidator.read(Data(#"{"format":"openorbital.layout","version":1,"app":"com.example.robotarm","device":"spaceMouseEnterprise","blocks":[{"kind":"action","keys":[1],"actions":{"1":"key:cmd+q"},"labels":{"1":"Save"}}]}"#.utf8),
                                           device: Self.device, known: Self.none)
        let v1 = ReviewSamples.lines(RecipeReview.make(.layout(one, device: Self.device, scope: .app(Self.app)), source: ReviewSamples.file, context: Self.context(current: [:])))
        let line = "Display key 1, shown as “Save”: was nothing, now ⌘Q to the app in front"
        #expect(two.contains(line) && v1.contains(line), "\(two)")
        // A side key: its name, what it did and what it does now; a link of the user's that goes is named.
        let mine = Action.open("https://mine.example/hook")
        let file = Self.file([#"{"context":"teach","blocks":[{"kind":"action","keys":[1],"actions":{"1":"media:mute"}}],"keys":{"esc":"key:escape@com.example.robotarm"}}"#])
        let current: [LayoutScope: ReviewScreen] = [.appContext(Self.app, context: "teach"): ReviewScreen(blocks: [Block(kind: "action", keys: [1], actions: [1: mine])], keys: ["esc": .media(.next)])]
        let review = RecipeReview.make(.screens(try Self.set(file), device: Self.device), source: ReviewSamples.file, context: Self.context(current: current))
        let part = try #require(review.groups.first { $0.kind == .part })
        #expect(part.rows.map(\.kind) == [.displayKeyChange, .sideKeyChange, .keystrokeToOtherApp])
        #expect(part.rows[0].details == [[.phrase(ReviewPhrase(.layoutLinkGoes, ["link": .file(.link("https://mine.example/hook"))]))]])
        #expect(ReviewSamples.lines(review).contains("Esc: was the media key Next track, now Escape to Robot Arm"), "\(ReviewSamples.lines(review))")
    }

    /// Finding 2: one collector over the whole file. Terminal opened on the app's own screen, paste and Return on the teach
    /// screen: the same red row as the same keys in one version 1 file, naming both screens, and the same delay.
    @Test func aChainSplitAcrossScreensIsStillRed() throws {
        let one = try LayoutValidator.read(try Self.reviewFile("chain1"), device: Self.device, known: Self.none)
        let set = try Self.set(try Self.reviewFile("chain"))
        guard case .canPasteAndRun(let target, let steps) = one.sensitivePoints.first else { Issue.record("v1: \(one.sensitivePoints)"); return }
        #expect(target == "com.apple.Terminal" && steps.map(\.keys) == ["cmd+v", "return"])
        guard case .canPasteAndRun(let target2, let steps2) = set.points.first?.point else { Issue.record("v2: \(set.points)"); return }
        #expect(target2 == target && steps2.map(\.keys) == ["cmd+v", "return"] && steps2.map(\.command) == ["screen teach: key 2", "screen teach: key 3"])
        #expect(set.points.first?.screens == [1])
        #expect(set.points.map(\.point.severity) == one.sensitivePoints.map(\.severity))
        let v1 = RecipeReview.make(.layout(one, device: Self.device, scope: .app(Self.app)), source: ReviewSamples.file, context: Self.context(current: [:]))
        let v2 = RecipeReview.make(.screens(set, device: Self.device), source: ReviewSamples.file, context: Self.context(current: [:]))
        #expect(v1.buttons.confirmDelay == 2 && v2.buttons.confirmDelay == 2 && v2.buttons.defaultButton == nil)
        #expect(v2.groups.first?.kind == .danger && v2.groups.first?.rows.map(\.kind) == [.pasteAndRun])
        #expect(ReviewSamples.lines(v2).contains("On the teach screen"))
        // Paste on one screen, Return on another, open on a third: one chain that names the screens it spans.
        let spread = try Self.set(Self.file([#"{"blocks":[{"kind":"action","keys":[1],"actions":{"1":"open:com.apple.Terminal"}}]}"#,
                                             #"{"context":"a","blocks":[{"kind":"action","keys":[2],"actions":{"2":"key:cmd+v"}}]}"#,
                                             #"{"context":"b","blocks":[{"kind":"action","keys":[3],"actions":{"3":"key:return"}}]}"#]))
        let chain = try #require(spread.points.first)
        guard case .canPasteAndRun = chain.point else { Issue.record("\(spread.points)"); return }
        #expect(chain.screens == [1, 2] && spread.risky.count == 1)
        let sheet = RecipeReview.make(.screens(spread, device: Self.device), source: ReviewSamples.file, context: Self.context(current: [:]))
        let red = try #require(sheet.groups.first { $0.kind == .danger }?.rows.first)
        #expect(red.details.suffix(2) == [[.phrase(ReviewPhrase(.layoutSetWhereMode, ["mode": .system(.make("a"))]))],
                                          [.phrase(ReviewPhrase(.layoutSetWhereMode, ["mode": .system(.make("b"))]))]])
        // Without the open, the two keys to the app in front are still one note across the screens.
        let front = try Self.set(Self.file([#"{"context":"a","blocks":[{"kind":"action","keys":[2],"actions":{"2":"key:cmd+v"}}]}"#,
                                            #"{"context":"b","blocks":[{"kind":"action","keys":[3],"actions":{"3":"key:return"}}]}"#]))
        guard case .pasteAndRunInFront? = front.points.first?.point else { Issue.record("\(front.points)"); return }
        #expect(front.points.first?.screens == [0, 1])
        let notes = RecipeReview.make(.screens(front, device: Self.device), source: ReviewSamples.file, context: Self.context(current: [:]))
        #expect(notes.groups.last?.kind == .notes && notes.groups.last?.rows.map(\.kind) == [.pasteAndRunInFront])
    }

    /// Finding 2, last part: the sheet shows every point the check reports, notes of the library included, each once.
    @Test func theSheetShowsEveryPointOfTheFileOnce() throws {
        let library = #"[{"id":"b-p","name":"P","behaviour":{"action":"key:cmd+v"}},{"id":"b-r","name":"R","behaviour":{"action":"key:return"}},{"id":"b-w","name":"W","behaviour":{"action":"open:https://example.com"}}]"#
        let set = try Self.set(Self.file([#"{"blocks":[{"kind":"action","keys":[1],"actions":{"1":"system:lockMac"}}]}"#], library: library))
        #expect(set.points.map(\.library) == [false, true, true] || set.points.map(\.library) == [true, false, true], "\(set.points)")
        #expect(set.libraryPoints.count == 2 && set.points.contains { if case .pasteAndRunInFront = $0.point { $0.library && $0.screens.isEmpty } else { false } })
        let review = RecipeReview.make(.screens(set, device: Self.device), source: ReviewSamples.file, context: Self.context(current: [:]))
        let pointKinds: Set<ReviewRow.Kind> = [.systemAction, .opensLink, .pasteAndRunInFront, .pasteAndRun, .typesIntoRiskyApp, .keystrokeToOtherApp, .opensApp, .startsEmail]
        let shown = review.groups.flatMap(\.rows).filter { pointKinds.contains($0.kind) }
        #expect(shown.count == set.points.count, "\(shown.map(\.kind))")
    }

    /// Finding 3: saving keeps the pulse of the tiles the device animates only, so the file always opens again.
    @Test func savingKeepsThePulseOfTheTwoTilesThatPulse() throws {
        let tiles = (1...3).map { i -> Block in
            var block = BuiltBlock(id: "b-p\(i)", name: "P\(i)", action: .nothing); block.pulse = true
            return Block.built(block, keys: [i])
        }
        var layouts = DeviceLayouts(device: Self.device)
        _ = layouts.addApp(Self.app, name: "Arm")
        layouts.update(layouts.screenLayoutID(.app(Self.app)), made: layouts.screen(.app(Self.app))) { $0.blocks = tiles }
        _ = layouts.addContext("teach", forApp: Self.app)
        // The renderer's own list: the first two in the screen's order.
        let shown = LayoutValidator.pulsingBlocks(layouts.screen(.app(Self.app)).blocks).map(\.built?.id)
        #expect(shown == ["b-p1", "b-p2"])
        var state = ScreenState(); state.layout = layouts.screen(.app(Self.app))
        #expect(tiles.map { ScreenRenderer.pulses($0, in: state.screenLayout) } == [true, true, false])
        // Before the fix the file wrote all three and opening it refused the third (`too-many`).
        let one = try LayoutValidator.read(try layouts.exportFile(.app(Self.app), name: "Arm").encoded(), device: Self.device, known: Self.none)
        #expect(one.file.blocks.filter { $0.built?.pulse == true }.map(\.built?.id) == shown)
        #expect(one.file.builtBlocks.first { $0.id == "b-p3" }?.pulse == false)
        let set = try Self.set(try layouts.exportScreenSet(app: Self.app, name: "Arm").file.encoded())
        for screen in set.file.screens { #expect(screen.blocks.filter { $0.built?.pulse == true }.map(\.built?.id) == shown) }
    }

    /// The export holds at most 33 screens: the app's own and the first 32 modes by id; the rest are named.
    @Test func savingAnAppWithMoreModesThanAFileHoldsNamesTheRest() throws {
        var layouts = DeviceLayouts(device: Self.device)
        _ = layouts.addApp(Self.app, name: "Arm")
        let modes = (0..<34).map { String(format: "m%02d", $0) }
        for mode in modes { let added = layouts.addContext(mode, forApp: Self.app); #expect(added) }
        let (file, leftOut) = layouts.exportScreenSet(app: Self.app, name: "Arm")
        #expect(file.screens.count == ScreenSetFile.maxScreens && leftOut == ["m32", "m33"])
        #expect(try Self.set(try file.encoded()).file.screens.count == 33)
    }
}

