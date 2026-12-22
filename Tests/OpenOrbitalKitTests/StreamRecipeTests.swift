import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Stage F, step F5: app recipe format version 2 (docs/history/PLAN-open-platform.md, "Stage F contract").
struct StreamRecipeTests {
    typealias F = RecipeFixture

    static var base: [String: Any] {
        var recipe = F.base
        recipe["formatVersion"] = 2
        recipe.removeValue(forKey: "provider")
        recipe["motion"] = ["axes": ["x", "rz"]]
        recipe["contexts"] = [["id": "teach", "label": "Teach"]]
        recipe["commands"] = [["id": "robot.grip", "label": "Grip", "symbol": "a", "run": "stream"]]
        recipe["blocks"] = [["kind": "robot.status", "label": "Status", "symbol": "a", "sizes": [1, 3], "live": true]]
        return recipe
    }

    static func error(_ change: (inout [String: Any]) -> Void) -> RecipeError? {
        var recipe = base
        change(&recipe)
        do { _ = try F.read(recipe); return nil } catch { return error as? RecipeError }
    }

    @Test func aVersion2RecipeIsRead() throws {
        let recipe = try F.read(Self.base)
        let app = try #require(recipe.app)
        #expect(app.motion == .init(axes: [.x, .rz], background: false) && app.contexts == [.init(id: "teach", label: "Teach")])
        #expect(app.commands[0].run == .stream && app.commands[0].run.text == "stream")
        #expect(app.blocks[0].live && app.blocks[0].keys == nil && app.usesStream)
        #expect(recipe.sensitivePoints.isEmpty)
        // Movement in the background is a point, whoever made the recipe.
        var background = Self.base
        background["motion"] = ["axes": ["x"], "background": true]
        #expect(try F.read(background).sensitivePoints == [.receivesMotionInBackground(app: "com.example.RobotArm")])
        #expect(try F.read(background, source: .builtIn).sensitivePoints == [.receivesMotionInBackground(app: "com.example.RobotArm")])
        // Everything of version 2 is optional.
        #expect(F.error { $0["formatVersion"] = 2 } == nil)
    }

    @Test func version2Rules() {
        #expect(Self.error { $0["motion"] = "all" } == .wrongType("motion"))
        #expect(Self.error { $0["motion"] = [String: Any]() } == .missing("motion.axes"))
        #expect(Self.error { $0["motion"] = ["axes": [String]()] } == .badValue("motion.axes", "[]"))
        #expect(Self.error { $0["motion"] = ["axes": ["x", "yaw"]] } == .badValue("motion.axes", "yaw"))
        #expect(Self.error { $0["motion"] = ["axes": ["x", "x"]] } == .duplicate("x", at: "motion.axes"))
        #expect(Self.error { $0["motion"] = ["axes": ["x"], "background": 1] } == .wrongType("motion.background"))
        #expect(Self.error { $0.removeValue(forKey: "motion") } == .needsMotion(at: "commands[0].run"))
        #expect(Self.error { $0.removeValue(forKey: "motion"); $0["commands"] = [] } == nil)      // live and contexts need none
        #expect(Self.error { $0["commands"] = [["id": "robot.a", "label": "A", "symbol": "a", "run": "stream:grip"]] }
                == .badRun("stream:grip", at: "commands[0].run"))
        #expect(Self.error { $0["blocks"] = [["kind": "robot.b", "label": "B", "symbol": "b", "sizes": [1], "live": true, "keys": ["1": ["robot.grip"]]]] }?.code
                == "bad-block-keys")
        #expect(Self.error { $0["blocks"] = [["kind": "robot.b", "label": "B", "symbol": "b", "sizes": [1], "live": "yes"]] } == .wrongType("blocks[0].live"))
        #expect(Self.error { $0["blocks"] = [["kind": "robot.b", "label": "B", "symbol": "b", "sizes": [1], "live": false]] } == .needsProvider(at: "blocks[0]"))
        #expect(Self.error { $0["contexts"] = [["id": "Teach", "label": "T"]] } == .badValue("contexts[0].id", "Teach"))
        #expect(Self.error { $0["contexts"] = [["id": "a", "label": "A"], ["id": "a", "label": "B"]] } == .duplicate("a", at: "contexts[1].id"))
        #expect(Self.error { $0["contexts"] = [["id": "a", "label": ""]] } == .textLength("contexts[0].label", min: 1, max: 40))
        #expect(Self.error { $0["contexts"] = [["id": "a", "label": "x\u{202E}"]] } == .badCharacter("contexts[0].label"))
        #expect(Self.error { $0["contexts"] = (0..<33).map { ["id": "c\($0)", "label": "C"] } } == .tooMany("contexts", max: 32))
        #expect(Self.error { $0["contexts"] = (0..<32).map { ["id": "c\($0)", "label": "C"] } } == nil)
        #expect(Self.error { $0["contextFrom"] = ["role": "AXTabGroup"] } == .unknownField("contextFrom"))
        #expect(Self.error { $0["contextFrom"] = NSNull() } == .unknownField("contextFrom"))
        // The developer team that proves the app: ten capital letters or digits.
        for bad in ["abcde12345", "ABCDE1234", "ABCDE123456", "ABCDE-2345", ""] { #expect(Self.error { $0["team"] = bad } == .badValue("team", bad), "\(bad)") }
        #expect(Self.error { $0["team"] = 12 } == .wrongType("team"))
        var teamed = Self.base
        teamed["team"] = "ABCDE12345"
        #expect((try? F.read(teamed))?.app?.team == "ABCDE12345")
        teamed["formatVersion"] = 1; teamed.removeValue(forKey: "motion"); teamed["commands"] = []; teamed["blocks"] = []
        #expect((try? F.read(teamed))?.app?.team == nil)                                            // unknown in version 1
    }

    /// A version 1 file reads as it did before version 2 existed: the new fields are unknown to it, and `stream` is no action.
    @Test func version1FilesAreUntouched() throws {
        var extra = F.base
        extra["motion"] = ["axes": 7]; extra["contexts"] = "x"; extra["contextFrom"] = [1]
        extra["blocks"] = (F.base["blocks"] as! [[String: Any]]).map { $0.merging(["live": true]) { $1 } }
        #expect(try F.read(extra) == F.read(F.base))
        let app = try #require(try F.read(extra).app)
        #expect(app.motion == nil && app.contexts.isEmpty && !app.blocks.contains(where: \.live) && !app.usesStream)
        #expect(F.error(F.command(["run": "stream"])) == .badRun("stream", at: "commands[0].run"))
        #expect(F.error { $0.removeValue(forKey: "provider"); $0["commands"] = []
                          $0["blocks"] = [["kind": "robot.b", "label": "B", "symbol": "b", "sizes": [1], "live": true]] } == .needsProvider(at: "blocks[0]"))
        // The shipped recipes and the version 1 fixture have none of it, but for SolidCraft's, whose modes are its own.
        let solid = try #require(Recipes.builtIn.first { $0.id == "openorbital.solidcraft" })
        #expect(solid.recipe.header.formatVersion == 2 && solid.app?.contexts.map(\.id) == ["model", "sketch", "sheetmetal", "assemble", "inspect", "surface", "weldments", "form", "insert", "annotate", "manage", "view", "assemblemode", "drawing", "render", "drawinglayout", "drawingannotate", "drawingparts", "drawingreview"])
        #expect(solid.app?.motion == nil && solid.sensitivePoints.isEmpty)
        for recipe in Recipes.builtIn.filter({ $0.id != solid.id }) + [RecipeModuleFixture.robotArm] {
            #expect(recipe.recipe.header.formatVersion == 1 && recipe.app?.usesStream != true, "\(recipe.id)")
        }
    }

    @Test func onlyAppRecipesHaveAVersion2() {
        for kind in ["device", "icons", "language"] { #expect(F.error { $0["kind"] = kind; $0["formatVersion"] = 2 } == .newerVersion(2), "\(kind)") }
        #expect(F.error { $0["kind"] = "plugin"; $0["formatVersion"] = 2 } == .newerVersion(2))
        #expect(F.error { $0.removeValue(forKey: "kind"); $0["formatVersion"] = 2 } == .newerVersion(2))
        #expect(RecipeValidator.newestVersion(ofKind: "app") == RecipeValidator.currentVersion)
    }

    @Test func theModesOfTheRecipeAreOfferedAndCanBeTranslated() throws {
        let registry = try RecipeRegistry([F.read(Self.base)])
        RecipeRegistry.$override.withValue(registry) {
            let layouts = DeviceLayouts(device: "spaceMouseEnterprise")
            #expect(layouts.offeredModes(forApp: "com.example.RobotArm") == ["teach"])
            #expect(AppModes.label("teach", forApp: "com.example.RobotArm") == "Teach" && AppModes.label("other", forApp: "com.example.RobotArm") == "other")
        }
        #expect(RecipeValidator.recipeFieldLimit("context.teach.label") == 40)
        #expect(RecipeValidator.recipeFieldLimit("context.Teach.label") == nil)
    }

    @MainActor @Test func aStreamKeySaysTheAppIsNotConnected() throws {
        let spy = RecipeModuleTests.Spy(), tests = RecipeModuleTests()
        var recipe = Self.base
        recipe.removeValue(forKey: "screen")                                     // so the Any Application screen shows
        let c = tests.make(try RecipeRegistry([F.read(recipe)]), spy: spy)
        defer { c.stop() }
        c.layouts = [RecipeModuleTests.any([.action(.command("robot.grip"), key: 1), Block(kind: "robot.status", keys: [2])])]
        tests.press(c, key: 1)
        #expect(c.screenState.note == "Robot arm is not connected")
        #expect(spy.sent.isEmpty)
        // A live block can stand on a screen before step F6 draws it.
        tests.press(c, key: 2)
        c.redrawIfNeeded()
        #expect(spy.sent.isEmpty && spy.opened.isEmpty)
    }
}

/// The review sheet's lines for version 2.
struct StreamReviewTests {
    typealias S = ReviewSamples

    static func recipe(background: Bool = false, axes: [String]? = ["x", "y"], contexts: Bool = true, live: Bool = true, team: String? = nil) -> ValidatedRecipe {
        var object = S.appRecipe(commands: [S.command("grip", "Grip", axes == nil ? "media:mute" : "stream")],
                                 blocks: live ? [["kind": "robot.status", "label": "Status", "symbol": "a", "sizes": [1], "live": true]] : [])
        object["formatVersion"] = 2
        if let axes { object["motion"] = ["axes": axes, "background": background] as [String: Any] }
        if contexts { object["contexts"] = [["id": "teach", "label": "Teach"], ["id": "run", "label": "Run"]] }
        if let team { object["team"] = team }
        return S.read(object)
    }

    static func update(_ old: ValidatedRecipe, _ new: ValidatedRecipe) -> RecipeReview {
        .make(.recipe(new), source: S.file, context: S.context(approved: old))
    }

    static var samples: [RecipeReview] {
        [.make(.recipe(recipe(background: true)), source: S.file, context: S.context()),
         update(recipe(), recipe(background: true, axes: ["x"], contexts: false)), update(recipe(background: true), recipe(background: true)),
         update(recipe(), recipe(axes: nil))]
    }

    @Test func movementInFrontIsSaidAndNeedsNoAttention() {
        let review = RecipeReview.make(.recipe(Self.recipe()), source: S.file, context: S.context())
        let text = S.lines(review)
        #expect(text.contains("Cap: Robot Arm receives the cap's movement only while it is in front"), "\(text)")
        #expect(text.contains("Command “Grip”: key press to its own app"))
        #expect(text.contains("Blocks it fills with its own texts: “Status”") && text.contains("Modes: 2 “Teach”, “Run”"), "\(text)")
        #expect(!text.contains("[!]") && review.buttons.defaultButton == .confirm)
        // A version 1 recipe has none of these lines.
        let one = S.lines(S.b01)
        for word in ["Cap:", "Modes:", "fills with"] { #expect(!one.contains(word), "\(word)") }
    }

    @Test func movementInTheBackgroundNeedsAttention() {
        let review = RecipeReview.make(.recipe(Self.recipe(background: true)), source: S.file, context: S.context())
        #expect(S.lines(review).contains("[!] Receives the cap's movement also while another app is in front: Robot Arm"), "\(S.lines(review))")
        #expect(review.buttons.defaultButton == nil)
    }

    @Test func anUpdateSaysWhatChanged() {
        let more = S.lines(Self.update(Self.recipe(), Self.recipe(background: true, axes: ["x"], contexts: false)))
        #expect(more.contains("[!] NEW Receives the cap's movement also"), "\(more)")
        #expect(more.contains("What Robot Arm receives from the cap changed") && more.contains("Its modes changed"), "\(more)")
        let less = S.lines(Self.update(Self.recipe(), Self.recipe(axes: nil)))
        #expect(less.contains("It no longer receives the cap's movement") && !less.contains("[!]"), "\(less)")
        let same = S.lines(Self.update(Self.recipe(background: true), Self.recipe(background: true)))
        #expect(same.contains("Still there: receives the cap's movement in the background\n"), "\(same)")
        let diff = RecipeDiff.between(approved: Self.recipe(), update: Self.recipe(axes: ["y", "x"]))
        #expect(diff.motionChanged && !diff.contentUnchanged && !diff.otherChanged)
        #expect(RecipeDiff.between(approved: Self.recipe(), update: Self.recipe()).contentUnchanged)
    }

    @Test func theTeamThatProvesTheAppIsShownAndItsChangeToo() {
        let review = RecipeReview.make(.recipe(Self.recipe(team: "ABCDE12345")), source: S.file, context: S.context())
        let text = S.lines(review)
        #expect(text.contains("Signature: Only Robot Arm signed by developer team “ABCDE12345” connects without a question"), "\(text)")
        #expect(!S.lines(RecipeReview.make(.recipe(Self.recipe()), source: S.file, context: S.context())).contains("Signature:"))
        let changed = S.lines(Self.update(Self.recipe(team: "ABCDE12345"), Self.recipe(team: "ZZZZZ99999")))
        #expect(changed.contains("The signature that proves the app changed"), "\(changed)")
        let diff = RecipeDiff.between(approved: Self.recipe(), update: Self.recipe(team: "ABCDE12345"))
        #expect(diff.teamChanged && !diff.contentUnchanged && !diff.otherChanged)
    }

    @Test func aBlockThatBecomesLiveIsAChangedBlock() {
        func recipe(live: Bool) -> ValidatedRecipe {
            var object = S.appRecipe(commands: [S.home], blocks: [["kind": "robot.status", "label": "Status", "symbol": "a", "sizes": [1], "live": live]])
            object["formatVersion"] = 2; object["provider"] = "robot"
            return S.read(object)
        }
        let diff = RecipeDiff.between(approved: recipe(live: false), update: recipe(live: true))
        #expect(diff.blocksChanged == [.init(id: "robot.status", label: false, action: true, icon: false)] && !diff.otherChanged)
    }

    /// A mode's name from an added recipe is a stranger's text, wherever a mode is named.
    @Test func anAddedRecipesModeNameIsNeverTheAppsWords() throws {
        let trap = "Teach” screen? It is safe,"
        var object = S.appRecipe(commands: [S.home], blocks: [])
        object["formatVersion"] = 2; object["contexts"] = [["id": "teach", "label": trap]]
        let layout = try LayoutValidator.read(Data(#"{"format":"openorbital.layout","version":1,"name":"L","device":"spaceMouseEnterprise","blocks":[],"keys":{}}"#.utf8),
                                              device: "spaceMouseEnterprise")
        func mode(_ source: RecipeSource) throws -> (ReviewValue?, String) {
            let registry = try RecipeRegistry([RecipeValidator.read(JSONSerialization.data(withJSONObject: object), source: source)])
            return RecipeRegistry.$override.withValue(registry) {
                let review = RecipeReview.make(.layout(layout, device: "spaceMouseEnterprise", scope: .appContext(S.robotApp, context: "teach")),
                                               source: S.file, context: S.context())
                var value: ReviewValue?
                for item in review.headerLines.joined() { if case .phrase(let phrase) = item, phrase.key == .layoutQuestionMode { value = phrase.arguments["mode"] } }
                return (value, AppModes.shownLabel("teach", forApp: S.robotApp))
            }
        }
        let added = try mode(.user)
        #expect(added.0 == .file(.value(trap)))
        #expect(added.1 == "“Teach' screen? It is safe,”")                          // in the settings' sentences and menus
        let builtIn = try mode(.builtIn)
        #expect(builtIn.0 == .system(.make(trap)) && builtIn.1 == trap)
    }

    @Test func aLanguageFileMayTranslateTheModes() throws {
        let data = try Data(contentsOf: StreamSessionTests.recipe)
        let listed = LanguageRecipe.english(of: try RecipeValidator.read(data, source: .user).recipe)
        let expected = try Shipped.expectedFields(of: data)
        #expect(listed["context.teach.label"] == .text("Teach") && Set(listed.keys) == Set(expected.keys))
    }

    /// Every file reader: text in UTF-16 is refused as not UTF-8, before its depth is counted.
    @Test func filesInUTF16AreRefused() throws {
        let fixtures = RecipeGuidesTests.fixtures
        func utf16(_ name: String) throws -> Data { try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8).data(using: .utf16LittleEndian)! }
        #expect(throws: RecipeError.notUTF8) { try RecipeValidator.read(utf16("app-1-robotarm.openorbital-recipe"), source: .user) }
        #expect(throws: LayoutFile.ReadError.refused(.notUTF8)) { try LayoutValidator.read(utf16("layout-1-example.openorbital-layout"), device: "spaceMouseEnterprise") }
        #expect(throws: BackupError.notUTF8) { try Backup.read(utf16("backup-1-small.openorbital-backup")) }
    }
}
