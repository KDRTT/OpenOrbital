import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// The independent review of steps B5a and B5b (2026-12-13): one test per finding, built from the inputs it named.
@MainActor
struct LayoutReviewFixTests {
    typealias L = LayoutFixture
    typealias F = RecipeFixture
    static let terminal = "com.apple.Terminal"

    func layout(json: String) throws -> ValidatedLayout { try L.read(json: json) }

    /// Finding 1: a built block's action runs on every key without its own action, so it counts even when its first key
    /// is overridden. The review's exact file.
    @Test func aBuiltActionCannotHideBehindAnOverriddenFirstKey() throws {
        let read = try layout(json: #"""
        {"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise","blocks":[
         {"kind":"built","keys":[1,2,3],"actions":{"1":"none"},"built":{"id":"b-x","behaviour":{"action":"key:cmd+v@com.apple.Terminal"}}},
         {"kind":"built","keys":[4,5,6],"actions":{"4":"none"},"built":{"id":"b-y","behaviour":{"action":"key:return@com.apple.Terminal"}}}]}
        """#)
        #expect(read.sensitivePoints == [.canPasteAndRun(target: Self.terminal, steps: [.init(command: "key 2", keys: "cmd+v"),
                                                                                           .init(command: "key 5", keys: "return")])])
        #expect(read.risky.count == 1)
        // What the review counts is what the controller runs: every key's `block.action(for:)`.
        let keys = read.file.blocks.flatMap { block in block.keys.map { block.action(for: $0) } }
        #expect(keys.filter { $0 == .keystroke("cmd+v", .app(Self.terminal)) }.count == 2)
        // Every key overridden: the built action runs nowhere on the screen, but the copy in the list still counts.
        let hidden = try layout(json: #"""
        {"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise","blocks":[
         {"kind":"built","keys":[1],"actions":{"1":"none"},"built":{"id":"b-x","behaviour":{"action":"system:lockMac"}}}],
         "builtBlocks":[{"id":"b-x","behaviour":{"action":"system:lockMac"}}]}
        """#)
        #expect(hidden.sensitivePoints == [.systemAction(command: "block b-x", action: .lockMac)])
    }

    // MARK: Finding 2: a stored action the validator would refuse never runs

    final class Spy { var opened: [String] = [] }

    func controller(_ spy: Spy) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(
            send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }, pid: { _ in nil },
            media: { _ in true }, open: { spy.opened.append($0); return true }),
            media: FakeMediaPlayer(), settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
    }

    func press(_ c: StandaloneController, display key: Int) {
        c.handle(.key(code: BuiltInLayoutAgreementTests.code(forDisplayKey: key), down: true))
        c.handle(.key(code: 0, down: false))
    }

    @Test func theControllerDoesNotRunARefusedStoredAction() {
        let spy = Spy(), c = controller(spy)
        let refused = ["shortcuts://run-shortcut?name=x", "file:///etc/passwd", "x-apple.systempreferences:com.apple.preference.security",
                       "https://example.com@evil.example", "HTTPS://example.com"]
        for thing in refused {
            c.pinned = [.action(.open(thing), key: 1)]
            press(c, display: 1)
            #expect(c.screenState.note == StandaloneController.unavailableActionNote, "\(thing)")
            #expect(ScreenRenderer.face(of: .open(thing), state: c.screenState).label == "Unavailable")
        }
        #expect(spy.opened.isEmpty)
        // An allowed one still runs.
        c.pinned = [.action(.open("https://example.com/help"), key: 1)]
        press(c, display: 1)
        #expect(spy.opened == ["https://example.com/help"])
    }

    @Test func theOpenerOpensOnlyWhatALayoutMayHold() {
        for bad in ["shortcuts://run-shortcut?name=x", "file:///etc/passwd", "x-apple.systempreferences:com.apple.preference.security",
                    "javascript:alert(1)", "claude://code/continue", "ftp://example.com", "com.example_app", "https://a\\b.com"] {
            #expect(!Opener.isAllowed(bad), "\(bad)")
            #expect(!Opener.open(bad), "\(bad)")
        }
        for good in ["https://example.com", "http://example.com", "mailto:someone@example.com", "com.apple.Music"] {
            #expect(Opener.isAllowed(good), "\(good)")
        }
    }

    /// Finding 3: ⌘T and ⌘N open a browser's address bar too.
    @Test func theBrowserChainCannotBeDodgedWithANewTab() throws {
        for focus in ["cmd+t", "cmd+n", "cmd+shift+n", "cmd+l"] {
            let read = try L.read(L.base.merging(["blocks": [], "builtBlocks": [], "keys": [
                "k0": "key:\(focus)@com.google.Chrome", "k1": "key:cmd+v@com.google.Chrome", "k2": "key:return@com.google.Chrome"]]) { $1 })
            #expect(read.risky.count == 1, "\(focus)")
            if case .canPasteAndRun(let target, let steps) = read.sensitivePoints.first {
                #expect(target == "com.google.Chrome" && steps.count == 3)
            } else { Issue.record("\(focus): no chain") }
        }
    }

    /// Finding 4: a file that opens a risky app types into it when its keys go to the app in front.
    @Test func openingARiskyAppMakesFrontKeysRisky() throws {
        var object = L.base
        object["app"] = nil; object["blocks"] = []; object["builtBlocks"] = []
        object["keys"] = ["k0": "open:com.apple.Terminal", "k1": "key:cmd+v@front", "k2": "key:return@front"]
        let read = try L.read(object)
        #expect(read.sensitivePoints.first == .canPasteAndRun(target: Self.terminal, steps: [.init(command: "key k1", keys: "cmd+v"),
                                                                                              .init(command: "key k2", keys: "return")]))
        #expect(read.sensitivePoints.contains(.opens(command: "key k0", thing: Self.terminal)))
        #expect(!read.sensitivePoints.contains { $0.severity == .note })
        // An app recipe the same way, with the open after the keystrokes.
        var recipe = F.base
        recipe["blocks"] = []
        recipe["commands"] = [["id": "robot.p", "label": "P", "symbol": "star", "run": "key:cmd+v@front"],
                              ["id": "robot.r", "label": "R", "symbol": "star", "run": "key:return@front"],
                              ["id": "robot.t", "label": "T", "symbol": "star", "run": "open:com.apple.Terminal"]]
        #expect(try F.read(recipe).risky.count == 1)
    }

    /// Finding 5: links are refused with user information, a backslash, or more than one mail address; the sheet's host is
    /// the parsed one.
    @Test func linksWithUserInformationOrBackslashesAreRefused() throws {
        func layoutRefuses(_ link: String) -> Bool { L.error(L.sideKey("open:" + link))?.code == "bad-open" }
        func recipeRefuses(_ link: String) -> Bool { F.error(F.command(["run": "open:" + link]))?.code == "bad-open" }
        for bad in ["https://example.com@evil.example", "https://user:pass@example.com/", "https://example.com\\@evil.example",
                    "https://example.com/a\\b", "http://@example.com"] {
            #expect(layoutRefuses(bad), "\(bad)")
            #expect(recipeRefuses(bad), "\(bad)")
        }
        for bad in ["mailto:a@example.com?body=hi", "mailto:a@example.com&cc=b@example.com", "mailto:a@example.com,b@example.com",
                    "mailto:a@example.com;b@example.com", "mailto:example.com", "mailto:a@b@example.com"] {
            #expect(layoutRefuses(bad), "\(bad)")
        }
        // A host that only looks like another site is accepted and shown whole.
        #expect(!layoutRefuses("https://accounts.google.com.evil.example/") && !recipeRefuses("https://accounts.google.com.evil.example/"))
        let link = try #require(RecipeValidator.parseLink("https://accounts.google.com.evil.example/", schemes: ["https"]))
        #expect(link.place == .web(host: "accounts.google.com.evil.example", encrypted: true))
        #expect(RecipeValidator.parseLink("https://xn--exmple-cua.com", schemes: ["https"])?.place == .web(host: "xn--exmple-cua.com", encrypted: true))
    }

    /// Finding 6: a stored value reaches a description cut and cleaned.
    @Test func storedValuesAreCleanedInDescriptions() {
        let long = "evil\u{202E}" + String(repeating: "Z", count: 500)
        let layout = Layout(id: "any", name: "", device: L.device, blocks: [.action(.command(long), key: 1)],
                            keys: [long: .open("file:///" + long)])
        for entry in LayoutValidator.stored(layout, known: L.known) {
            #expect(!RecipeText.breaksRule(entry.description), "\(entry.path)")
            #expect(!entry.description.contains(String(repeating: "Z", count: RecipeText.quoteLimit)))
        }
        let point = SensitivePoint.keystrokeToOtherApp(command: long, keys: "cmd+k", target: long)
        #expect(!RecipeText.breaksRule(point.description) && point.description.count < 120)
    }

    /// Finding 7: what the editor drops or cuts, it says.
    @Test func theEditorSaysWhatItChanged() {
        #expect(RecipeText.fit("Build", limit: 24) == ("Build", nil))
        #expect(RecipeText.fit("Bu\u{200B}ild", limit: 24) == ("Build", "Some characters can't be used here."))
        #expect(RecipeText.fit(String(repeating: "x", count: 30), limit: 24) == (String(repeating: "x", count: 24), "At most 24 characters."))
        // Counted in Unicode scalars, never cut inside a character: a family emoji is 5 scalars.
        #expect(RecipeText.fit("👩‍👩‍👧👩‍👩‍👧", limit: 7).text == "👩‍👩‍👧")
        #expect(DeviceLayouts.cleanLabel(String(repeating: "é", count: 30))?.unicodeScalars.count == 24)
        #expect(!LayoutValidator.isAllowedBundleID("com.example_app") && LayoutValidator.isAllowedBundleID("com.example.app"))
        #expect(LayoutValidator.linkForField("https://exämple.com") == nil)
    }

    // MARK: Addendum: variation selectors and invisible fillers

    static let hidden: [Unicode.Scalar] = ([0xFE00, 0xFE0D, 0xE0100, 0xE01EF, 0x3164, 0x115F, 0x1160, 0x034F, 0x17B4, 0x17B5] as [UInt32]).map { Unicode.Scalar($0)! }

    @Test func variationSelectorsAndFillersAreRefused() throws {
        for scalar in Self.hidden {
            let bad = "Robot" + String(scalar) + "arm"
            #expect(F.error { $0["name"] = bad } == .badCharacter("name"), "\(scalar.value)")
            #expect(F.error(F.command(["label": bad])) == .badCharacter("commands[0].label"), "\(scalar.value)")
            #expect(L.error { $0["name"] = bad } == .refused(.badCharacter("name")), "\(scalar.value)")
            #expect(L.error(L.block { $0["labels"] = ["1": bad] }) == .refused(.badCharacter("blocks[0].labels.1")), "\(scalar.value)")
            #expect(RecipeText.fitted(bad, limit: 40) == "Robotarm")
        }
        // Emoji keep U+FE0F (and U+FE0E).
        #expect(F.error { $0["name"] = "Robot ❤\u{FE0F} \u{2764}\u{FE0E}" } == nil)
        #expect(L.error(L.block { $0["labels"] = ["1": "❤\u{FE0F}"] }) == nil)
        // A name followed by 40 characters of the ideographic variation selectors.
        let tail = String(String.UnicodeScalarView((UInt32(0)..<40).map { Unicode.Scalar(0xE0100 + $0)! }))
        #expect(F.error { $0["name"] = "Robot" + tail } == .badCharacter("name"))
        #expect(L.error { $0["name"] = "Robot" + tail } == .refused(.badCharacter("name")))
    }

    @Test func builtInRecipesAndFixturesStillPass() throws {
        let builtIn = RecipeRegistry.builtInRecipes()
        #expect(builtIn.problems.isEmpty && builtIn.recipes.count == 6)
    }
}
