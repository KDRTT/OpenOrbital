import Testing
import Foundation
@testable import OpenOrbitalKit

struct FocusSettingsTests {
    private func freshDefaults() -> (UserDefaults, String) {
        let name = "test.focus.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func defaultsAreMagneticNoSnapFollowAndLockEverything() {
        let settings = FocusSettings()
        #expect(settings.app("com.example.any") == AppFocus(behaviour: .magnetic, attentionSnap: false))
        #expect(FocusPart.allCases.allSatisfy { settings.part($0) == .follow })
        #expect(settings.lockParts == Set(FocusPart.allCases))
    }

    @Test func roundTripsThroughTheSettings() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = FocusSettings(apps: ["com.apple.Music": AppFocus(behaviour: .onRequest),
                                            "com.anthropic.claudefordesktop": AppFocus(attentionSnap: true)],
                                     parts: [.cap: .app("io.tangencylabs.solidcraft"), .display: .follow],
                                     lockParts: [.display])
        settings.save(to: defaults, device: "spaceMouseEnterprise")
        #expect(FocusSettings.load(from: defaults, device: "spaceMouseEnterprise") == settings)
        #expect(FocusSettings.load(from: defaults, device: "cadMouseProWireless") == FocusSettings())   // per device
        // Back to the defaults: every key goes.
        FocusSettings().save(to: defaults, device: "spaceMouseEnterprise")
        #expect(defaults.persistentDomain(forName: name)?.keys.isEmpty ?? true)
    }

    @Test func unknownStoredTextIsSkipped() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("sticky", forKey: FocusSettings.behaviourKey(device: "d", app: "com.example.a"))
        defaults.set(["display", "tail"], forKey: FocusSettings.lockKey(device: "d"))
        let loaded = FocusSettings.load(from: defaults, device: "d")
        #expect(loaded.app("com.example.a") == AppFocus())
        #expect(loaded.lockParts == [.display])
    }

    @Test func partFocusText() {
        #expect(PartFocus(text: "follow") == .follow)
        #expect(PartFocus(text: "") == .follow)
        #expect(PartFocus(text: "io.tangencylabs.solidcraft") == .app("io.tangencylabs.solidcraft"))
        #expect(PartFocus.app("x.y").text == "x.y")
    }
}

/// One test per row of the table in docs/history/PLAN-app-layouts.md ("Focus: which layout is active") and per rule on top of it.
struct FocusResolverTests {
    static let claude = "com.anthropic.claudefordesktop", music = "com.apple.Music", solidCraft = "io.tangencylabs.solidcraft"
    static let finder = "com.apple.finder", pages = "com.apple.iWork.Pages"
    /// Claude and Music have a screen; Pages has side keys only; Finder has nothing; every app has a cap behaviour.
    static let layouts: [FocusPart: Set<String>] = [.display: [claude, music], .keys: [pages], .buttons: [], .wheel: []]

    /// Runs the input through the resolver and gives the display's, the side keys' and the cap's source.
    func step(_ state: inout FocusState, front: String?, lock: String? = nil, attention: String? = nil, layer: String? = nil,
              settings: FocusSettings = FocusSettings()) -> (display: FocusSource, keys: FocusSource, cap: FocusSource) {
        let out = FocusResolver.resolve(FocusInput(frontApp: front, lock: lock, attention: attention, layer: layer,
                                                   settings: settings, layouts: Self.layouts), state: &state)
        return (out[.display]!, out[.keys]!, out[.cap]!)
    }

    @Test func magneticAppSwitchesTheDeviceToItsLayout() {
        var state = FocusState()
        #expect(step(&state, front: Self.claude).display == .app(Self.claude))
        #expect(step(&state, front: Self.music).display == .app(Self.music))
        #expect(step(&state, front: Self.pages).keys == .app(Self.pages))
    }

    @Test func onRequestAppDoesNotSwitchByItself() {
        var state = FocusState()
        let settings = FocusSettings(apps: [Self.music: AppFocus(behaviour: .onRequest)])
        #expect(step(&state, front: Self.claude, settings: settings).display == .app(Self.claude))
        #expect(step(&state, front: Self.music, settings: settings).display == .app(Self.claude))
        // ...but its layout is used when the user chooses it: locked onto it,
        #expect(step(&state, front: Self.music, lock: Self.music, settings: settings).display == .app(Self.music))
        // or picked.
        var picked = FocusState()
        _ = step(&picked, front: Self.claude, settings: settings)
        picked.pick(Self.music, layouts: Self.layouts)
        #expect(step(&picked, front: Self.finder, settings: settings).display == .app(Self.music))
    }

    @Test func ignoredAppChangesNothingAndFinderDoesNotBlankTheScreen() {
        var state = FocusState()
        _ = step(&state, front: Self.claude)
        let afterFinder = step(&state, front: Self.finder)
        #expect(afterFinder.display == .app(Self.claude))          // the Claude screen stays
        #expect(afterFinder.keys == .anyApp)                       // the side keys never had an app layout
        _ = step(&state, front: Self.pages)
        #expect(step(&state, front: Self.finder).keys == .app(Self.pages))
    }

    @Test func aPartThatNeverFollowedAnAppUsesAnyApplication() {
        var state = FocusState()
        let out = step(&state, front: Self.finder)
        #expect(out.display == .anyApp && out.keys == .anyApp)
        #expect(out.cap == .app(Self.finder))                      // every app has a cap behaviour
    }

    @Test func lockWinsOverTheFrontApp() {
        var state = FocusState()
        _ = step(&state, front: Self.claude)
        #expect(step(&state, front: Self.music, lock: Self.claude).display == .app(Self.claude))
        #expect(step(&state, front: Self.music, lock: Self.claude).cap == .app(Self.claude))
        // Unlocked with an ignored app in front: the part keeps the locked app's layout,
        #expect(step(&state, front: Self.finder).display == .app(Self.claude))
        // and a magnetic app in front takes it again.
        #expect(step(&state, front: Self.music).display == .app(Self.music))
    }

    @Test func lockOntoAnAppWithoutLayoutKeepsWhatThePartHad() {
        var state = FocusState()
        _ = step(&state, front: Self.music)
        let out = step(&state, front: Self.claude, lock: Self.finder)
        #expect(out.display == .app(Self.music))                   // Claude in front changes nothing while locked
        #expect(out.cap == .app(Self.finder))
    }

    @Test func lockPinsOnlyTheChosenParts() {
        var state = FocusState()
        let settings = FocusSettings(lockParts: [.cap])
        _ = step(&state, front: Self.solidCraft, settings: settings)
        let out = step(&state, front: Self.claude, lock: Self.solidCraft, settings: settings)
        #expect(out.cap == .app(Self.solidCraft))
        #expect(out.display == .app(Self.claude))                  // the display still follows
    }

    @Test func attentionSnapJumpsAndReturnsAfterTheUserActed() {
        var state = FocusState()
        let snap = FocusSettings(apps: [Self.claude: AppFocus(attentionSnap: true)])
        _ = step(&state, front: Self.music, settings: snap)
        let called = step(&state, front: Self.music, attention: Self.claude, settings: snap)
        #expect(called.display == .app(Self.claude))
        #expect(called.cap == .app(Self.claude))
        #expect(called.keys == .anyApp)                            // Claude has no side-key layout: the keys stay
        // The user opened the chat: the call ends and the device goes back.
        #expect(step(&state, front: Self.music, settings: snap).display == .app(Self.music))
        // Over a layer and over a lock too, and back to them.
        #expect(step(&state, front: Self.music, attention: Self.claude, layer: "music", settings: snap).display == .app(Self.claude))
        #expect(step(&state, front: Self.music, layer: "music", settings: snap).display == .layer("music"))
        #expect(step(&state, front: Self.finder, lock: Self.music, attention: Self.claude, settings: snap).display == .app(Self.claude))
        #expect(step(&state, front: Self.finder, lock: Self.music, settings: snap).display == .app(Self.music))
    }

    @Test func attentionWithoutSnapIsOnlyTheMark() {
        var state = FocusState()
        _ = step(&state, front: Self.music)
        #expect(step(&state, front: Self.music, attention: Self.claude).display == .app(Self.music))
    }

    @Test func aLayerStaysUntilLeft() {
        var state = FocusState()
        #expect(step(&state, front: Self.claude, layer: "music").display == .layer("music"))
        #expect(step(&state, front: Self.finder, layer: "music").display == .layer("music"))
        #expect(step(&state, front: Self.claude, lock: Self.claude, layer: "music").display == .layer("music"))
        // The side keys and the cap follow the apps under a layer.
        #expect(step(&state, front: Self.pages, layer: "music").keys == .app(Self.pages))
        // Left: the display follows the apps from where they are now.
        _ = step(&state, front: Self.claude, layer: "music")
        #expect(step(&state, front: Self.finder).display == .app(Self.claude))
    }

    @Test func capStaysOnSolidCraftWhileTheDisplayFollowsClaude() {
        var state = FocusState()
        let settings = FocusSettings(parts: [.cap: .app(Self.solidCraft)])
        let out = step(&state, front: Self.claude, settings: settings)
        #expect(out.cap == .app(Self.solidCraft))
        #expect(out.display == .app(Self.claude))
        // A pinned part ignores the lock and attention as well.
        let snap = FocusSettings(apps: [Self.claude: AppFocus(attentionSnap: true)], parts: [.cap: .app(Self.solidCraft)])
        #expect(step(&state, front: Self.music, lock: Self.music, attention: Self.claude, settings: snap).cap == .app(Self.solidCraft))
    }

    @Test func buttonsFollowTheFrontAppWhenEveryAppHasALayoutForThem() {
        var state = FocusState()
        let out = FocusResolver.resolve(FocusInput(frontApp: Self.pages, layouts: [:]), state: &state, parts: [.buttons, .wheel])
        #expect(out == [.buttons: .app(Self.pages), .wheel: .app(Self.pages)])
    }
}

/// Stage 3, task 3: the controller asks the focus resolver; with the default settings everything does what it did.
@MainActor
struct DefaultFocusTests {
    static let claude = FocusResolverTests.claude, music = FocusResolverTests.music, solidCraft = FocusResolverTests.solidCraft
    final class Spy { var sent: [(String, pid_t)] = []; var scrolled: [(Int, pid_t)] = []; var time: TimeInterval = 0 }

    func make(_ spy: Spy) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true }, scroll: { spy.scrolled.append(($0, $1)) },
            handBack: {}, now: { spy.time }, pid: { $0 == Self.claude ? 42 : nil }),
            media: FakeMediaPlayer(), settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
    }

    func tilt(_ c: StandaloneController, _ spy: Spy) -> pid_t? {
        spy.scrolled.removeAll(); spy.time += 1
        c.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        spy.time += 0.05
        c.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        return spy.scrolled.first?.1
    }

    @Test func theScreenStaysOnTheChosenScreenWhateverComesToTheFront() {
        let spy = Spy(), c = make(spy)
        c.setLayer("claude")
        for app in [Self.claude, Self.music, "com.apple.finder", Self.solidCraft] {
            c.frontmostChanged(bundleID: app, pid: 5)
            #expect(c.screenState.page == "claude" && c.screenState.layout == nil, "\(app)")
        }
        c.setLayer("music")
        for app in [Self.claude, Self.music, "com.apple.finder"] {
            c.frontmostChanged(bundleID: app, pid: 5)
            #expect(c.screenState.page == "music", "\(app)")
        }
        c.setLayer("music")                                                    // pressing V2 again changes nothing yet
        #expect(c.screenState.page == "music" && c.displayFocus == .layer("music"))
    }

    @Test func theCapScrollsClaudeOnlyWhileClaudeIsTheActiveApp() {
        let spy = Spy(), c = make(spy)
        c.frontmostChanged(bundleID: Self.claude, pid: 42)
        #expect(tilt(c, spy) == 42 && c.capTakenByModule)
        c.frontmostChanged(bundleID: "com.apple.finder", pid: 7)
        #expect(tilt(c, spy) == nil && !c.capTakenByModule)                  // SolidCraft's bridge may have it
        c.frontmostChanged(bundleID: Self.claude, pid: 42)
        #expect(c.toggleLock())
        c.frontmostChanged(bundleID: "com.apple.finder", pid: 7)
        #expect(tilt(c, spy) == 42)                                          // locked into Claude
        #expect(!c.toggleLock())
        #expect(tilt(c, spy) == nil)
        c.frontmostChanged(bundleID: "com.apple.Safari", pid: 8)
        #expect(c.toggleLock())
        c.frontmostChanged(bundleID: Self.claude, pid: 42)
        #expect(tilt(c, spy) == nil && !c.capTakenByModule)                  // locked into Safari
    }

    @Test func theSideKeysFollowTheFrontAppsLayoutElseAnyApplication() {
        let spy = Spy(), c = make(spy)
        c.layouts = [Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise", keys: ["menu": .keystroke("cmd+s", .frontApp)])]
        for app in [Self.claude, Self.music, "com.apple.finder"] {
            c.frontmostChanged(bundleID: app, pid: 9)
            c.handle(.key(code: 1, down: true))                              // Menu
            #expect(spy.sent.last?.0 == "cmd+s", "\(app)")
        }
        c.layouts.append(Layout(id: "pages", name: "Pages", device: "spaceMouseEnterprise", app: "com.apple.iWork.Pages",
                                keys: ["menu": .keystroke("cmd+p", .frontApp)]))
        c.frontmostChanged(bundleID: "com.apple.iWork.Pages", pid: 10)
        c.handle(.key(code: 1, down: true))
        #expect(spy.sent.last?.0 == "cmd+p")
    }

    @Test func theFocusSettingsAreReadNotWrittenByDefault() {
        let name = "csm-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(FocusSettings.load(from: defaults, device: "spaceMouseEnterprise") == FocusSettings())
        #expect(defaults.persistentDomain(forName: name)?.keys.isEmpty ?? true)
    }
}

/// Stage 3, task 4: the table on the SpaceMouse Enterprise, once the screen follows the apps.
@MainActor
struct FollowingAppsTests {
    static let claude = FocusResolverTests.claude, music = FocusResolverTests.music, solidCraft = FocusResolverTests.solidCraft
    static let pages = FocusResolverTests.pages, finder = FocusResolverTests.finder
    typealias Spy = DefaultFocusTests.Spy
    static let v1 = 103, v2 = 104

    func make(_ spy: Spy) -> StandaloneController { DefaultFocusTests().make(spy) }
    func press(_ c: StandaloneController, _ code: Int) { c.handle(.key(code: code, down: true)); c.handle(.key(code: 0, down: false)) }
    func front(_ c: StandaloneController, _ app: String) { c.frontmostChanged(bundleID: app, pid: app == Self.claude ? 42 : 5) }

    /// A screen for Pages, an app without a module, stored by hand.
    static let pagesLayout = Layout(id: "pages", name: "Pages", device: "spaceMouseEnterprise", app: pages,
                                    blocks: [.action(.keystroke("cmd+b", .frontApp), key: 1)])

    @Test func pressingTheShownScreensKeyLeavesTheLayerAndKeepsTheScreen() {
        let spy = Spy(), c = make(spy)
        front(c, Self.finder)
        #expect(c.displayFocus == .anyApp && c.screenState.page == "claude") // at the start: what V1 shows, but no layer
        press(c, Self.v1)                                                    // pick the Claude screen as a layer
        #expect(c.displayFocus == .layer("claude"))
        press(c, Self.v1)                                                    // it is shown: leave it
        #expect(c.displayFocus == .app(Self.claude) && c.screenState.page == "claude")
        #expect(c.screenState.note == "Screen follows the apps")
        press(c, Self.v1)                                                    // and pick it again as a layer
        #expect(c.displayFocus == .layer("claude"))
    }

    /// Reported by a user after 0.9.1: the display started on the Claude screen as a layer, so no app switched it until V1 was
    /// pressed. It follows the apps from the first moment, without a key press.
    @Test func theScreenFollowsTheAppsFromTheStart() {
        let spy = Spy(), c = make(spy)
        c.layouts = [Self.pagesLayout]
        c.start()
        defer { c.stop() }
        #expect(c.shownLayer == nil && c.screenState.page == "claude")       // nothing in front yet: what V1 shows
        front(c, Self.finder)
        #expect(c.screenState.page == "claude" && c.screenState.layout == nil)
        front(c, Self.pages)
        #expect(c.screenState.layout == Self.pagesLayout && c.displayFocus == .app(Self.pages))
        front(c, Self.music)
        #expect(c.screenState.page == "music" && c.screenState.layout == nil)
        // The settings are applied again on every change: still no layer.
        c.screenKeys = ScreenKeys(chosen: ["V1": "music", "V2": "claude"])
        front(c, Self.pages)
        #expect(c.shownLayer == nil && c.screenState.layout == Self.pagesLayout)
    }

    @Test func beforeAnAppWithAScreenComesTheStartScreenIsAnyApplicationsElseTheFirstVKeys() {
        let spy = Spy(), c = make(spy)
        c.screenKeys = ScreenKeys(chosen: ["V1": "music"])
        front(c, Self.finder)
        #expect(c.screenState.page == "music" && c.screenState.layout == nil && c.shownLayer == nil)
        let any = Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise", blocks: [.action(.nothing, key: 6)])
        c.layouts = [any]
        #expect(c.screenState.layout == any && c.displayFocus == .anyApp)
    }

    @Test func magneticAppsSwitchTheScreenAndIgnoredAppsKeepIt() {
        let spy = Spy(), c = make(spy)
        c.layouts = [Self.pagesLayout]
        front(c, Self.claude)
        front(c, Self.music)
        #expect(c.screenState.page == "music" && c.displayFocus == .app(Self.music))
        front(c, Self.finder)                                                // ignored: the Music screen stays
        #expect(c.screenState.page == "music" && c.screenState.layout == nil)
        front(c, Self.solidCraft)                                            // no screen of its own: ignored too
        #expect(c.screenState.page == "music")
        front(c, Self.pages)                                                 // an app without a module, with a layout
        #expect(c.screenState.layout == Self.pagesLayout)
        front(c, Self.finder)
        #expect(c.screenState.layout == Self.pagesLayout)
        front(c, Self.claude)
        #expect(c.screenState.page == "claude" && c.screenState.layout == nil)
        // A layer stays until left.
        press(c, Self.v2)
        front(c, Self.claude); front(c, Self.pages)
        #expect(c.displayFocus == .layer("music") && c.screenState.layout == nil && c.screenState.page == "music")
    }

    @Test func anOnRequestAppIsShownOnlyWhenChosen() {
        let spy = Spy(), c = make(spy)
        c.focusSettings = FocusSettings(apps: [Self.music: AppFocus(behaviour: .onRequest)])
        front(c, Self.claude)
        front(c, Self.music)
        #expect(c.screenState.page == "claude")                               // does not switch by itself
        #expect(c.toggleLock())                                              // chosen with the Lock
        #expect(c.screenState.page == "music")
        front(c, Self.claude)
        #expect(c.screenState.page == "music")                                // the lock wins over the front app
        #expect(!c.toggleLock())
        #expect(c.screenState.page == "claude")                               // Claude, in front, is magnetic
    }

    @Test func theLockPinsEveryPartToTheLockedAppsLayout() {
        let spy = Spy(), c = make(spy)
        var pages = Self.pagesLayout
        pages.keys = ["menu": .keystroke("cmd+p", .frontApp)]
        c.layouts = [pages]
        front(c, Self.pages)
        #expect(c.screenState.layout == pages)
        #expect(c.toggleLock())
        front(c, Self.claude)
        #expect(c.screenState.layout == pages && c.keysApp == Self.pages && c.capApp == Self.pages)
        c.handle(.key(code: 1, down: true))                                  // Menu: the locked app's key
        #expect(spy.sent.last?.0 == "cmd+p")
    }

    @Test func theLockPinsOnlyTheChosenParts() {
        let spy = Spy(), c = make(spy)
        c.focusSettings = FocusSettings(lockParts: [.cap])
        front(c, Self.claude)
        #expect(c.toggleLock())
        front(c, Self.music)
        #expect(c.capApp == Self.claude)                                     // the cap stays on Claude
        #expect(c.screenState.page == "music")                                // the screen follows Music
    }

    @Test func theCapCanStayOnSolidCraftWhileTheScreenFollowsClaude() {
        let spy = Spy(), c = make(spy)
        c.focusSettings = FocusSettings(parts: [.cap: .app(Self.solidCraft)])
        front(c, Self.music)
        press(c, Self.v2); press(c, Self.v2)                                 // the Music screen, then follow the apps
        front(c, Self.claude)
        #expect(c.screenState.page == "claude")
        #expect(c.capApp == Self.solidCraft && !c.capTakenByModule)          // SolidCraft's bridge has the cap
        #expect(DefaultFocusTests().tilt(c, spy) == nil)                     // tilting does not scroll Claude
        c.handle(.key(code: 13, down: true))                                 // the display keys still act on Claude
        #expect(spy.sent.last?.1 == 42)
    }

    @Test func theCapCanStayOnClaudeWhateverIsInFront() {
        let spy = Spy(), c = make(spy)
        c.focusSettings = FocusSettings(parts: [.cap: .app(Self.claude)])
        front(c, Self.finder)
        #expect(DefaultFocusTests().tilt(c, spy) == 42)
    }

    @Test func theLockKeyReleasesALockIntoAnAppFirst() {
        let spy = Spy(), c = make(spy)
        front(c, "com.apple.Safari")
        #expect(c.toggleLock())
        let module = LockIntoAppTests.LockingModule()                        // takes the Lock key, like SolidCraft's bridge
        c.modules.insert(module, at: 0)
        #expect(!c.toggleLock())
        #expect(c.screenState.lockedAppName == nil && !module.on)
        #expect(c.toggleLock() && module.on)                                 // then the module's own lock
    }

    @Test func aLockedMacStillGetsNothingWhileTheScreenFollowsApps() {
        let spy = Spy(), c = make(spy)
        front(c, Self.claude)
        c.macLocked = true
        press(c, Self.v2)
        front(c, Self.music)
        c.handle(.key(code: 13, down: true))
        #expect(spy.sent.isEmpty && !c.toggleLock())
        #expect(c.displayFocus == .app(Self.music))                          // the screen follows; the Mac gets no input
    }
}

/// Stage 3, task 5: attention snap from the Claude module.
@MainActor
struct AttentionSnapTests {
    static let claude = FocusResolverTests.claude, music = FocusResolverTests.music
    final class Env { var waiting: Set<String> = []; var opened: [String] = [] }

    func make(_ env: Env, snap: Bool) -> StandaloneController {
        let now = Date()
        let chat = ClaudeSession(id: "local_a", cliID: "cli_a", title: "Garden", lastActivity: now, lastFocused: now, working: false, needsYou: false)
        let c = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                                     claude: .init(openSession: { env.opened.append($0); return true }, waitingSessions: { env.waiting }),
                                     sessions: FakeSessionSource([chat]), media: FakeMediaPlayer(),
                                     settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
        if snap { c.focusSettings = FocusSettings(apps: [Self.claude: AppFocus(attentionSnap: true)]) }
        c.frontmostChanged(bundleID: Self.music, pid: 5)
        c.handle(.key(code: 104, down: true)); c.handle(.key(code: 0, down: false))      // V2: the Music screen
        return c
    }

    /// The session timer and the redraw tick, as the app runs them.
    func tick(_ c: StandaloneController) { c.refreshSessions(); c.redrawIfNeeded() }

    @Test func aWaitingChatSnapsToTheClaudeScreenAndItReturnsAfterTheUserActed() {
        let env = Env(), c = make(env, snap: true)
        tick(c)
        #expect(c.screenState.page == "music")
        env.waiting = ["cli_a"]
        tick(c)
        #expect(c.screenState.page == "claude" && c.displayFocus == .app(Self.claude) && c.snapped)
        c.handle(.key(code: 13, down: true)); c.handle(.key(code: 0, down: false))       // key 1: the waiting chat
        #expect(env.opened == ["local_a"])
        env.waiting = []                                                                 // Claude reports it answered
        tick(c)
        #expect(c.screenState.page == "music" && c.displayFocus == .layer("music") && !c.snapped)
    }

    @Test func vOneOrVTwoSendsTheSnapBackUntilTheNextCall() {
        let env = Env(), c = make(env, snap: true)
        env.waiting = ["cli_a"]
        tick(c)
        #expect(c.snapped)
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))      // V1
        #expect(c.screenState.page == "music" && c.screenState.note == "Back")
        tick(c)
        #expect(c.screenState.page == "music")                                            // the same call doesn't snap again
        env.waiting = []; tick(c)
        env.waiting = ["cli_a"]; tick(c)
        #expect(c.snapped)                                                               // a new call does
    }

    /// A3 review (B): a V key with no screen assigned still sends a snap back.
    @Test func aVKeyWithNothingAssignedAlsoSendsTheSnapBack() {
        let env = Env(), c = make(env, snap: true)
        c.screenKeys = ScreenKeys(chosen: ["V1": "", "V2": "", "V3": ""])
        env.waiting = ["cli_a"]
        tick(c)
        #expect(c.snapped)
        c.handle(.key(code: 105, down: true)); c.handle(.key(code: 0, down: false))      // V3, which shows nothing
        #expect(!c.snapped && c.screenState.note == "Back")
    }

    @Test func withoutSnapAWaitingChatIsOnlyTheMark() {
        let env = Env(), c = make(env, snap: false)
        env.waiting = ["cli_a"]
        tick(c)
        #expect(c.screenState.page == "music" && c.screenState.chatsNeedingYou == 1 && !c.snapped)
    }

    @Test func theSnapReturnsToTheAppsScreenWhenTheScreenFollowsApps() {
        let env = Env(), c = make(env, snap: true)
        c.handle(.key(code: 104, down: true)); c.handle(.key(code: 0, down: false))      // V2 again: follow the apps
        #expect(c.displayFocus == .app(Self.music))
        env.waiting = ["cli_a"]; tick(c)
        #expect(c.screenState.page == "claude")
        env.waiting = []; tick(c)
        #expect(c.screenState.page == "music" && c.displayFocus == .app(Self.music))
    }
}
