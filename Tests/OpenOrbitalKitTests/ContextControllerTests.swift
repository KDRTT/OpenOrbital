import Testing
import Foundation
import OpenOrbitalProviders
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Contexts on the device: which screen and side keys are used (`StandaloneController.setContext`).
@MainActor
struct ContextControllerTests {
    static let pages = FocusResolverTests.pages, finder = FocusResolverTests.finder, claude = FocusResolverTests.claude
    static let music = FocusResolverTests.music
    static let device = "spaceMouseEnterprise"
    typealias Spy = DefaultFocusTests.Spy

    static func screen(_ id: String, app: String, context: String?, key1 shortcut: String, keys: [String: Action] = [:]) -> Layout {
        Layout(id: context.map { LayoutContext.layoutID(appLayoutID: id, context: $0) } ?? id, name: id, device: device, app: app,
               context: context, blocks: [.action(.keystroke(shortcut, .frontApp), key: 1)], keys: keys)
    }

    static let pagesOwn = screen("pages", app: pages, context: nil, key1: "cmd+b")
    static let sketch = screen("pages", app: pages, context: "sketch", key1: "cmd+k")
    static let sheetmetal = screen("pages", app: pages, context: "sheetmetal", key1: "cmd+m")
    /// A context with side keys only: no screen of its own.
    static let design = Layout(id: "pages@design", name: "Pages", device: device, app: pages, context: "design", keys: ["tab": .nothing])

    func make(_ spy: Spy) -> StandaloneController {
        let c = DefaultFocusTests().make(spy)
        c.layouts = [Self.pagesOwn]
        c.contextLayouts = [Self.sketch, Self.sheetmetal, Self.design]
        front(c, Self.finder)
        press(c, 103)                                                        // V1 again: the screen follows the apps
        return c
    }
    func press(_ c: StandaloneController, _ code: Int) { c.handle(.key(code: code, down: true)); c.handle(.key(code: 0, down: false)) }
    func front(_ c: StandaloneController, _ app: String) { c.frontmostChanged(bundleID: app, pid: app == Self.claude ? 42 : 5) }
    func key1(_ c: StandaloneController, _ spy: Spy) -> String? { spy.sent.removeAll(); press(c, 13); return spy.sent.last?.0 }

    @Test func theScreenOfTheFirstContextWithAScreenIsShown() {
        let spy = Spy(), c = make(spy)
        front(c, Self.pages)
        #expect(c.screenState.layout == Self.pagesOwn && key1(c, spy) == "cmd+b")
        #expect(c.setContext(["sketch"], forApp: Self.pages))
        #expect(c.screenState.layout == Self.sketch && key1(c, spy) == "cmd+k")
        // Several ids, most specific first: the first one with a screen.
        #expect(c.setContext(["unknown", "sheetmetal", "sketch"], forApp: Self.pages))
        #expect(c.screenState.layout == Self.sheetmetal && key1(c, spy) == "cmd+m")
        // A context without a screen falls through: to the next id, else the app's own screen.
        #expect(c.setContext(["design", "sketch"], forApp: Self.pages))
        #expect(c.screenState.layout == Self.sketch)
        #expect(c.setContext(["design", "other"], forApp: Self.pages))
        #expect(c.screenState.layout == Self.pagesOwn && key1(c, spy) == "cmd+b")
        #expect(c.setContext([], forApp: Self.pages) && c.context(ofApp: Self.pages).isEmpty)
        #expect(c.screenState.layout == Self.pagesOwn)
    }

    @Test func sideKeysTakeTheFirstContextThatSetsThemThenTheAppThenAnyApplication() {
        let spy = Spy(), c = make(spy)
        c.layouts = [Layout(id: "any", name: "Any Application", device: Self.device,
                            keys: ["esc": .keystroke("cmd+e", .frontApp), "menu": .keystroke("cmd+s", .frontApp)]),
                     Self.screen("pages", app: Self.pages, context: nil, key1: "cmd+b",
                                 keys: ["menu": .keystroke("cmd+p", .frontApp), "tab": .keystroke("cmd+t", .frontApp)])]
        c.contextLayouts = [Self.screen("pages", app: Self.pages, context: "sketch", key1: "cmd+k", keys: ["menu": .keystroke("cmd+1", .frontApp)]),
                            Self.screen("pages", app: Self.pages, context: "sheetmetal", key1: "cmd+m",
                                        keys: ["menu": .keystroke("cmd+3", .frontApp), "tab": .keystroke("cmd+2", .frontApp)])]
        front(c, Self.pages)
        func side(_ code: Int) -> String? { spy.sent.removeAll(); press(c, code); return spy.sent.last?.0 }
        let menu = 1, tab = 175, esc = 23
        #expect(side(menu) == "cmd+p" && side(tab) == "cmd+t" && side(esc) == "cmd+e")
        c.setContext(["sketch", "sheetmetal"], forApp: Self.pages)
        #expect(side(menu) == "cmd+1" && side(tab) == "cmd+2" && side(esc) == "cmd+e")
        c.setContext(["sketch"], forApp: Self.pages)
        #expect(side(menu) == "cmd+1" && side(tab) == "cmd+t" && side(esc) == "cmd+e")
        // Finder in front has no side keys of its own (ignored): the keys stay Pages', in its current context.
        front(c, Self.finder)
        #expect(side(menu) == "cmd+1")
        c.setContext([], forApp: Self.pages)
        #expect(side(menu) == "cmd+p")
    }

    @Test func aLayerShownWithAVKeyWinsOverTheContext() {
        let spy = Spy(), c = make(spy)
        front(c, Self.pages)
        c.setContext(["sketch"], forApp: Self.pages)
        press(c, 104)                                                        // V2: the Music screen as a layer
        #expect(c.displayFocus == .layer("music") && c.screenState.page == "music" && c.screenState.layout?.context == nil)
        c.setContext(["sheetmetal"], forApp: Self.pages)                     // the layer stays on top
        #expect(c.displayFocus == .layer("music") && c.screenState.layout?.context == nil)
        press(c, 104)                                                        // leaving it shows the current context's screen
        #expect(c.screenState.layout == Self.sheetmetal)
    }

    @Test func theLockKeepsTheLockedAppsContext() {
        let spy = Spy(), c = make(spy)
        front(c, Self.pages)
        c.setContext(["sketch"], forApp: Self.pages)
        #expect(c.toggleLock())
        front(c, Self.finder)
        #expect(c.screenState.layout == Self.sketch && key1(c, spy) == "cmd+k")
        c.setContext(["sheetmetal"], forApp: Self.pages)                     // the locked app's mode still changes the screen
        #expect(c.screenState.layout == Self.sheetmetal)
        #expect(!c.toggleLock())
        #expect(c.screenState.layout == Self.sheetmetal)                    // after unlocking it keeps Pages until a magnetic app
    }

    @Test func theAttentionSnapShowsTheCallingAppsContext() {
        let env = AttentionSnapTests.Env(), c = AttentionSnapTests().make(env, snap: true)
        let compose = Layout(id: "claude@compose", name: "Claude", device: Self.device, app: Self.claude, context: "compose",
                             blocks: [.action(.nothing, key: 5)])
        c.contextLayouts = [compose]
        #expect(c.setContext(["compose"], forApp: Self.claude))             // Claude is in the back: kept for later
        #expect(c.screenState.page == "music" && c.screenState.layout == nil)
        env.waiting = ["cli_a"]
        c.refreshSessions(); c.redrawIfNeeded()
        #expect(c.snapped && c.screenState.layout == compose)
        env.waiting = []
        c.refreshSessions(); c.redrawIfNeeded()
        #expect(!c.snapped && c.screenState.page == "music" && c.screenState.layout == nil)
    }

    @Test func aContextChangeWhileAKeyIsDownLetsTheKeyGo() {
        let spy = Spy(), c = make(spy)
        front(c, Self.pages)
        c.setContext(["sketch"], forApp: Self.pages)
        spy.sent.removeAll()
        c.handle(.key(code: 13, down: true))                                 // key 1 down: cmd+k at once
        #expect(spy.sent.map(\.0) == ["cmd+k"] && c.screenState.pressed == [1])
        c.setContext(["sheetmetal"], forApp: Self.pages)                     // the screen changes under the finger
        #expect(c.screenState.layout == Self.sheetmetal && c.screenState.pressed.isEmpty)
        c.handle(.key(code: 0, down: false))                                 // its release runs nothing
        #expect(spy.sent.map(\.0) == ["cmd+k"] && c.screenState.pressed.isEmpty)
        #expect(key1(c, spy) == "cmd+m")                                     // the next press is the new screen's
        // A context change that keeps the screen keeps the held key.
        c.handle(.key(code: 13, down: true))
        c.setContext(["design", "sheetmetal"], forApp: Self.pages)
        #expect(c.screenState.pressed == [1])
        c.handle(.key(code: 0, down: false))
    }

    @Test func aContextForAnAppInTheBackAppliesWhenItComesToTheFront() {
        let spy = Spy(), c = make(spy)
        front(c, Self.pages)
        front(c, Self.finder)                                                // ignored: Pages' screen stays
        #expect(c.screenState.layout == Self.pagesOwn)
        #expect(c.setContext(["sketch"], forApp: Self.pages))
        #expect(c.context(ofApp: Self.pages) == ["sketch"])
        front(c, Self.music)
        #expect(c.screenState.page == "music" && c.screenState.layout == nil)
        front(c, Self.pages)
        #expect(c.screenState.layout == Self.sketch)
    }

    @Test func badIdsAndUnknownAppsAreRefused() {
        let spy = Spy(), c = make(spy)
        front(c, Self.pages)
        c.setContext(["sketch"], forApp: Self.pages)
        #expect(!c.setContext(["Sketch"], forApp: Self.pages) && !c.setContext(["sketch", "a b"], forApp: Self.pages))
        #expect(!c.setContext((1...9).map { "m\($0)" }, forApp: Self.pages))
        #expect(!c.setContext(["sketch"], forApp: "com.example.unknown"))
        #expect(c.context(ofApp: Self.pages) == ["sketch"] && c.context(ofApp: "com.example.unknown").isEmpty)
        #expect(c.screenState.layout == Self.sketch)
        // A recipe in use makes its app known, with or without layouts.
        #expect(c.setContext(["compose"], forApp: Self.claude) && c.context(ofApp: Self.claude) == ["compose"])
    }

    @Test func withoutContextLayoutsAContextChangesNothing() {
        let spy = Spy(), c = DefaultFocusTests().make(spy)
        c.layouts = [Self.pagesOwn]
        front(c, Self.finder)
        press(c, 103)
        front(c, Self.pages)
        let shown = c.screenState, focus = c.displayFocus
        #expect(c.setContext(["sketch", "design"], forApp: Self.pages))
        #expect(c.screenState == shown && c.displayFocus == focus)
        front(c, Self.claude)
        #expect(c.setContext(["compose"], forApp: Self.claude))
        #expect(c.screenState.page == "claude" && c.screenState.layout == nil)
    }

    @Test func anAppWithOnlyAContextScreenShowsItWhileTheContextIsCurrent() {
        let spy = Spy(), c = DefaultFocusTests().make(spy)
        let any = Layout(id: "any", name: "Any Application", device: Self.device, blocks: [.action(.nothing, key: 6)])
        c.layouts = [any]
        c.contextLayouts = [Self.sketch]
        front(c, Self.finder)
        press(c, 103)
        front(c, Self.pages)                                                 // no screen of its own: ignored
        #expect(c.screenState.layout == nil && c.displayFocus == .app(Self.claude))
        c.setContext(["sketch"], forApp: Self.pages)                         // now it has one: magnetic
        #expect(c.screenState.layout == Self.sketch && c.displayFocus == .app(Self.pages))
        c.setContext([], forApp: Self.pages)                                 // the context's screen goes: Any Application's
        #expect(c.screenState.layout == any)
    }

    /// A module whose app calls for the user (as Claude's does when a chat waits).
    final class CallingModule: OwnModule {
        let app: String
        var calling = false
        init(app: String) { self.app = app }
        var appBundleID: String? { app }
        var callsForUser: Bool { calling }
    }

    /// Review D: a context screen counts for the attention snap as the app's own screen does, also over a V-key layer.
    @Test func aContextScreenLetsACallingAppSnapLikeItsOwnScreen() {
        let spy = Spy(), c = DefaultFocusTests().make(spy)
        let module = CallingModule(app: Self.pages)
        c.modules.append(module)
        c.contextLayouts = [Self.sketch]
        c.focusSettings = FocusSettings(apps: [Self.pages: AppFocus(attentionSnap: true)])
        press(c, 104)                                                        // V2: the Music layer
        module.calling = true
        c.redrawIfNeeded()
        #expect(!c.snapped && c.displayFocus == .layer("music"))             // Pages has nothing to show: no snap
        c.setContext(["sketch"], forApp: Self.pages)
        c.redrawIfNeeded()
        #expect(c.snapped && c.screenState.layout == Self.sketch)            // now it has: the snap takes the display
        module.calling = false
        c.redrawIfNeeded()
        #expect(!c.snapped && c.displayFocus == .layer("music") && c.screenState.layout?.context == nil)
    }

    /// Review E: an app that quits loses its context; a relaunch starts in no mode.
    @Test func anAppThatQuitsLosesItsContext() {
        let spy = Spy(), c = make(spy)
        front(c, Self.pages)
        c.setContext(["sketch"], forApp: Self.pages)
        c.setContext(["compose"], forApp: Self.claude)
        c.handle(.key(code: 13, down: true))
        c.appTerminated(bundleID: Self.pages)
        #expect(c.context(ofApp: Self.pages).isEmpty && c.context(ofApp: Self.claude) == ["compose"])
        #expect(c.screenState.layout == Self.pagesOwn && c.screenState.pressed.isEmpty)
        c.handle(.key(code: 0, down: false))
        c.appTerminated(bundleID: "com.example.never-set")                   // nothing to clear: nothing changes
        #expect(c.screenState.layout == Self.pagesOwn)
    }

    /// Review B: `setContext` checks the app id and the size of the list itself, before any work.
    @Test func setContextRefusesHugeListsAndBadAppIdsAtOnce() {
        let spy = Spy(), c = make(spy)
        let many = (0..<50_000).map { "m\($0)" }
        let start = Date()
        #expect(!c.setContext(many, forApp: Self.pages))
        #expect(Date().timeIntervalSince(start) < 0.05)
        #expect(!c.setContext(["sketch"], forApp: String(repeating: "a", count: 1_000_000)))
        #expect(!c.setContext(["sketch"], forApp: "com.apple iWork") && !c.setContext(["sketch"], forApp: ""))
        #expect(c.context(ofApp: Self.pages).isEmpty)
    }
}
