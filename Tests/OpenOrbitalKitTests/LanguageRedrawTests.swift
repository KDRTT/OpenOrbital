import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// A language choice redraws the device's keys (docs/history/DESIGN-languages.md, "Changing language without a restart"): the
/// controller makes the texts again and writes one new frame, with a fake device and its own `Strings`.
@MainActor
struct LanguageRedrawTests {
    typealias F = LanguageFixture

    /// Keeps the frames, so a test can see that the pixels changed.
    final class FrameDevice: DirectDevice {
        var frames: [[UInt16]] = []
        /// The controller's clock: only the test moves it.
        var clock: TimeInterval = 0
        func write(frame pixels: [UInt16]) -> Bool { frames.append(pixels); return true }
        func setBrightness(_ percent: Int) {}
        func close() {}
    }

    /// Runs `body` with a started controller, its device, the registry and the lookup in use everywhere.
    func with(_ recipes: [ValidatedRecipe], builtIn: [ValidatedRecipe] = Recipes.builtIn, _ body: (StandaloneController, FrameDevice, RecipeRegistry, Strings) throws -> Void) rethrows {
        let strings = Strings(systemLanguages: ["en"])
        let registry = RecipeRegistry(loader: { (builtIn, []) }, strings: strings)
        registry.setUserRecipes(recipes)
        try Strings.$override.withValue(strings) {
            try RecipeRegistry.$override.withValue(registry) {
                let device = FrameDevice()
                let controller = StandaloneController(device: device, hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { device.clock }),
                                                      settings: Recipes.defaults(), registry: registry)
                controller.start()
                defer { controller.stop() }
                try body(controller, device, registry, strings)
            }
        }
    }

    /// What `AppController` does when the lookup says it changed, then the next tick.
    func switchLanguage(_ strings: Strings, to tag: String, _ controller: StandaloneController) {
        strings.setPreference(tag)
        controller.languageChanged()
        controller.redrawIfNeeded()
    }

    @Test func recipeKeysAreDrawnAgainInTheNewLanguage() throws {
        let robot = try RecipeValidator.read(RecipeTranslationsTests.fixture, source: .user)
        // Without the built-in app recipes no layer covers the app's own screen.
        try with([robot, try F.read("nl-core")], builtIn: Recipes.builtIn.filter { $0.app == nil }) { controller, device, _, strings in
            controller.frontmostChanged(bundleID: "com.example.other", pid: 9)
            controller.layouts = [RecipeModuleTests.any([.action(.command("robotarm.grip"), key: 1)])]
            controller.redrawIfNeeded()
            let english = try #require(device.frames.last)
            #expect(controller.screenState.recipeKeys["robotarm.grip"]?.face.label == "Grip")
            let count = device.frames.count
            controller.redrawIfNeeded()
            #expect(device.frames.count == count, "nothing changed, nothing written")

            switchLanguage(strings, to: "nl", controller)
            #expect(controller.screenState.recipeKeys["robotarm.grip"]?.face.label == "Grijpen")
            #expect(device.frames.count == count + 1 && device.frames.last != english)

            switchLanguage(strings, to: "en", controller)
            #expect(device.frames.last == english, "back to the English screen, pixel for pixel")
        }
    }

    /// Claude's keys are drawn by its module, not from the recipe's keys: their labels follow the language too.
    @Test func theKeysAProviderDrawsFollowTheLanguage() throws {
        try with([try F.read("nl-core"), try F.read("nl-claude")]) { controller, device, registry, strings in
            controller.setShowSessions(false)      // the six command keys instead of the chats
            controller.redrawIfNeeded()
            let english = try #require(device.frames.last)
            let label = { ScreenRenderer.face(of: .command("claude.newchat"), state: controller.screenState).label }
            #expect(label() == "New chat")
            switchLanguage(strings, to: "nl", controller)
            #expect(label() == "Nieuwe chat" && device.frames.last != english)

            // The language file taken out: the key says the recipe's own words again, without a language change.
            registry.setUserRecipes([try F.read("nl-core")])
            controller.redrawIfNeeded()
            #expect(label() == "New chat")
        }
    }

    /// The app's own texts on the screen (no recipe, nothing in the state that changes): the frame is written all the same.
    @Test func theAppsOwnTextsAreDrawnAgainAndAnOldNoteGoes() throws {
        // "Mac locked" is a guarded text: only a language that came with the app words it.
        try with([], builtIn: Recipes.builtIn + [try F.read("nl-core", source: .builtIn)]) { controller, device, _, strings in
            controller.screenKeyPressed("claude")
            controller.screenKeyPressed("claude")        // leaves the layer: a note in English
            #expect(controller.screenState.note == "Screen follows the apps")
            controller.macLocked = true
            device.clock = 3                              // past the lock's animation: its texts are there
            controller.redrawIfNeeded()
            let english = try #require(device.frames.last), state = controller.screenState
            switchLanguage(strings, to: "nl", controller)
            #expect(device.frames.last != english, "\"Mac locked\" in Dutch")
            #expect(controller.screenState.note.isEmpty)
            #expect(state.macLocked && controller.screenState.macLocked)
        }
    }
}

/// Long translations stay inside their place on the device's screen (design, section 1, "Text drawn on the device").
@MainActor
struct LongDeviceTextTests {
    static let long = "Een heel erg lange vertaling die nergens op het scherm kan passen, hoe klein de letters ook zijn"

    private func frame(_ state: ScreenState, _ texts: [String: String]) -> [UInt16] {
        withTestLanguage(LanguageTable(id: "lang.nl.core", language: "nl", texts: texts)) { ScreenRenderer.render(state) }
    }

    /// The columns of the 640 in which two frames differ.
    private func columns(_ a: [UInt16], _ b: [UInt16]) -> ClosedRange<Int>? {
        let found = zip(a, b).enumerated().filter { $0.element.0 != $0.element.1 }.map { $0.offset % ScreenLayout.width }
        guard let low = found.min(), let high = found.max() else { return nil }
        return low...high
    }

    @Test func aLongTextNeverLeavesItsTile() throws {
        // A key's label: the tile of key 1 alone changes.
        var tile = ScreenState()
        tile.unavailable = ["claude": "Claude"]
        tile.layout = Layout(id: "any", name: "", device: "spaceMouseEnterprise", blocks: [.action(.command("claude.newchat"), key: 1)])
        let cell = try #require(ScreenLayout.cell(forKey: 1))
        let changed = try #require(columns(frame(tile, [:]), frame(tile, ["device.tile.recipeOff": "{recipe} " + Self.long])))
        #expect(changed.lowerBound >= Int(cell.minX) && changed.upperBound <= Int(cell.maxX), "\(changed) outside \(cell)")

        // The locked Mac: nothing at the right edge.
        var locked = ScreenState()
        locked.macLocked = true; locked.lockClock = 3
        let lock = try #require(columns(frame(locked, [:]), frame(locked, ["device.lock.title": Self.long, "device.lock.hint": Self.long])))
        #expect(lock.upperBound < ScreenLayout.width - 2, "\(lock)")

        // Music with nothing playing: its six keys alone change.
        var music = ScreenState()
        music.page = "music"; music.defaultScreen = MusicScreen.layout()
        let block = try #require(music.screenLayout.blocks.first { $0.kind == "music.nowPlaying" })
        let rect = ScreenRenderer.rect(of: block)
        let texts = ["device.music.notRunning": Self.long, "device.music.pressPlay": Self.long]
        let played = try #require(columns(frame(music, [:]), frame(music, texts)))
        #expect(played.lowerBound >= Int(rect.minX) && played.upperBound <= Int(rect.maxX), "\(played) outside \(rect)")

        // A chat that waits: its own tile.
        var chats = ScreenState()
        chats.showSessions = true
        chats.sessions = [SessionTile(title: "One", needsYou: true), SessionTile(title: "Two")]
        chats = chats.onClaudeScreen()
        let first = try #require(chats.screenLayout.blocks.first { $0.kind == "claude.chats" }?.keys.first)
        let chat = try #require(ScreenLayout.cell(forKey: first))
        let marked = try #require(columns(frame(chats, [:]), frame(chats, ["device.chat.needsYou": Self.long])))
        #expect(marked.lowerBound >= Int(chat.minX) && marked.upperBound <= Int(chat.maxX), "\(marked) outside \(chat)")
    }

    @Test func theLockLineOfTheCompactTileIsTranslated() {
        var state = ScreenState()
        state.showSessions = true; state.lockedAppName = "Safari"
        state = state.onClaudeScreen()
        #expect(frame(state, [:]) != frame(state, ["device.status.locked": "Vast op {app}"]))
    }
}

/// The labels the device puts on a key without one of its own fit the key, in every language the app ships: drawn whole,
/// at a size of 11 points or more, never cut with "…".
@MainActor
struct DeviceLabelWidthTests {
    /// English and every shipped core language, each with the recipes' files in that language.
    static func lookups() throws -> [(tag: String, registry: RecipeRegistry, strings: Strings)] {
        let recipes = Shipped.files(in: Shipped.languagesFolder).compactMap { try? RecipeValidator.read($0.data, source: .builtIn) }
        let tags = Set(recipes.compactMap(\.language).filter(\.isCore).map(\.language)).union(["en"]).sorted()
        return tags.map { tag in
            let strings = Strings(systemLanguages: [tag])
            let registry = RecipeRegistry(loader: { (Recipes.builtIn + recipes, []) }, strings: strings)
            _ = registry.recipes                     // loads, and installs the languages
            return (tag, registry, strings)
        }
    }

    @Test func everyDefaultKeyLabelFitsItsKey() throws {
        for (tag, registry, strings) in try Self.lookups() {
            #expect(strings.language == tag)
            try Strings.$override.withValue(strings) {
                try RecipeRegistry.$override.withValue(registry) {
                    var state = ScreenState()
                    state.providerLabels = StandaloneController.providerLabels(in: registry)
                    state.media.availability = .playing
                    let actions = SystemAction.allCases.map(Action.system) + MediaKey.allCases.map(Action.media)
                        // Claude's and Music's keys; every other recipe's key is a built block, which fits its own text.
                        + registry.modules.filter { ["claude", "music"].contains($0.id) }.flatMap(\.commands).map { .command($0.id) }
                    #expect(actions.count > 15)
                    var labels = actions.map { ScreenRenderer.face(of: $0, state: state).label }
                    labels += registry.modules.map { tr("device.tile.recipeOff", "{recipe} off", ["recipe": $0.shownName(in: registry)]) }
                    labels += [tr("device.tile.unavailable", "Unavailable"), tr("device.tile.voice", "Voice"), tr("device.tile.stopVoice", "Stop voice")]
                    for label in labels {
                        let drawn = ScreenRenderer.tileLabel(label)
                        #expect(drawn.text == label, "\(tag): “\(label)” is cut to “\(drawn.text)” on a key")
                    }
                    // The short names are the device's own: the settings keep the full ones.
                    let cell = try #require(ScreenLayout.cell(forKey: 1))
                    #expect(cell.width == 100)
                }
            }
        }
    }

    @Test func aSystemActionHasAShortNameOnTheKey() {
        let label = { (action: SystemAction) in ScreenRenderer.face(of: .system(action), state: ScreenState()).label }
        #expect(label(.handBack) == "Hand back" && SystemAction.handBack.label == "Hand back to 3DxWare")
        #expect(label(.lockMac) == "Lock Mac" && label(.sleepDisplay) == "Sleep display")
    }
}

/// Texts with a count are plural entries: a translation picks the form of its own language.
struct StageBPluralTests {
    @Test func oneAndManyInEnglish() {
        #expect(StageBText.text("menu.recipes.waiting", count: 1) == "1 recipe waits for your review…")
        #expect(StageBText.text("menu.recipes.waiting", count: 3) == "3 recipes wait for your review…")
        #expect(StageBText.text("import.undone.restored", count: 1) == "1 setting was put back as it was before the import.")
        #expect(StageBText.pieces("review.update.unavailableNote", count: 1).first == .text("1 of your keys uses "))
        #expect(StageBText.pieces("review.update.unavailableNote", count: 2).prefix(2) == [.placeholder("count"), .text(" of your keys use ")])
        for (key, one) in StageBText.singular {
            #expect(StageBText.english(key)?.contains("{count}") == true, "\(key)")
            #expect(Set(RecipeValidator.placeholderNames(one) ?? ["?"]).union(["count"]) == Set(RecipeValidator.placeholderNames(StageBText.english(key)!)!), "\(key)")
        }
    }

    /// Every text with "{count} <word>s" has a singular: nothing says "1 recipes".
    @Test func noCountedNounLacksItsSingular() {
        let counted = StageBText.allKeys.filter { StageBText.english($0)!.range(of: #"\{count\} [a-z]+( [a-z]+)?s\b"#, options: .regularExpression) != nil }
        // Never 1: grouped rows have more than three keys, and the limits are hundreds; not shown: the summary of a later design.
        let never: Set<String> = ["review.point.keystrokesGrouped", "review.point.opensAppGrouped", "general.problem.tooMany", "general.problem.tooManyApproved",
                                  "general.recipes.added.appSummary"]
        #expect(counted.subtracting(StageBText.singular.keys).subtracting(never).isEmpty, "\(counted.subtracting(StageBText.singular.keys).subtracting(never).sorted())")
    }

    @Test func aTranslationUsesItsOwnForms() {
        let polish = LanguageTable(id: "lang.pl.core", language: "pl", plural: .polish,
                                   plurals: ["review.diff.keyCount": [.one: "{count} klawisz", .few: "{count} klawisze", .many: "{count} klawiszy", .other: "{count} klawisza"]])
        withTestLanguage(polish) {
            #expect([1, 3, 5].map { StageBText.text("review.diff.keyCount", count: $0) } == ["1 klawisz", "3 klawisze", "5 klawiszy"])
            #expect(StageBText.pieces("review.diff.keyCount", count: 3) == [.placeholder("count"), .text(" klawisze")])
        }
    }

    @Test func theModeNamesAreTranslated() {
        // SolidCraft's modes are in its recipe (version 2): a language file translates them as that recipe's fields.
        let key = LanguageRecipe.lookupKey(recipe: "openorbital.solidcraft", field: "context.sketch.label")
        let table = LanguageTable(id: "lang.nl.openorbital.solidcraft", language: "nl", translates: "openorbital.solidcraft", texts: [key: "Schets"])
        let strings = Strings(systemLanguages: [Strings.english])
        strings.install(LanguageTable(id: "lang.nl.core", language: "nl", texts: [:]))
        strings.install(table)
        strings.setPreference("nl")
        let registry = RecipeRegistry(loader: { (Recipes.builtIn, []) }, strings: strings)
        RecipeRegistry.$override.withValue(registry) {
            #expect(AppModes.label("sketch", forApp: ModuleCatalog.solidCraftApp) == "Schets")
            #expect(AppModes.label("other", forApp: ModuleCatalog.solidCraftApp) == "other")
        }
    }
}
