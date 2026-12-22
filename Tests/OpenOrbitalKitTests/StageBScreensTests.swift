import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI
@testable import OpenOrbitalKit

// Steps B7 and B8: the review sheet's view model, the General page's store, files arriving, the folder watcher and the
// start-up order, the texts' table, and what the source and Info.plist must say.

private typealias S = ReviewSamples

// MARK: The review sheet's view model

@MainActor
struct ReviewSheetModelTests {
    /// A model on a test clock; `sleep` moves the clock by the seconds asked (or not at all).
    func model(_ review: RecipeReview, clock: TestClock, moves: Bool = true) -> ReviewSheetModel {
        ReviewSheetModel(pending: PendingReview(review: review, clock: { clock.read() }),
                         sleep: { seconds in if moves { clock.advance(seconds) } })
    }

    @Test func theConfirmButtonWaitsForPendingReview() async {
        let clock = TestClock()
        let still = model(S.b02, clock: clock, moves: false)
        await still.becameKey()
        #expect(!still.confirmEnabled && !still.isEnabled(.confirm) && still.isEnabled(.cancel))
        #expect(await still.press(.confirm) == false)                 // a click before the delay does nothing
        #expect(!still.answered)
        clock.advance(2)
        await still.refresh()
        #expect(still.confirmEnabled)
        #expect(await still.press(.confirm))
        #expect(still.answered && !still.isEnabled(.cancel))

        let moving = model(S.b02, clock: TestClock())                  // B02 has a red row: 2 seconds
        await moving.becameKey()
        #expect(moving.confirmEnabled)
    }

    /// Review F3: the wait runs only while the window is key, and starts over when it becomes key again.
    @Test func theWaitStartsOverWhenTheWindowBecomesKeyAgain() async {
        let clock = TestClock()
        let still = model(S.b01, clock: clock, moves: false)
        #expect(await still.press(.confirm) == false)                 // never key yet: nothing works
        await still.becameKey()
        clock.advance(1.5)
        await still.refresh()
        #expect(still.confirmEnabled)
        await still.resignedKey()
        #expect(!still.confirmEnabled)
        #expect(await still.press(.confirm) == false)                 // not key: the click does nothing
        await still.becameKey()                                         // key again: the wait starts over
        #expect(!still.confirmEnabled)
        #expect(await still.press(.confirm) == false)
        clock.advance(1.5)
        await still.refresh()
        #expect(await still.press(.confirm))
    }

    @Test func returnPressesOnlyTheReviewsDefaultButton() async {
        let risky = model(S.b02, clock: TestClock())
        await risky.becameKey()
        #expect(risky.defaultRole == nil)
        #expect(await risky.returnKey() == false)                      // something needs attention: no default button
        #expect(!risky.answered)

        let harmless = model(S.b01, clock: TestClock())
        #expect(harmless.defaultRole == .confirm)
        await harmless.becameKey()
        #expect(await harmless.returnKey())
        #expect(harmless.answered)
    }

    @Test func escapePressesTheEscapeButton() async {
        let clock = TestClock()
        let pending = PendingReview(review: S.b03, clock: { clock.read() })
        let sheet = ReviewSheetModel(pending: pending, sleep: { _ in })
        var told = 0
        sheet.onAnswered = { told += 1 }
        #expect(await sheet.escape())
        #expect(await pending.result() == .cancelled)                  // Keep Current Version
        #expect(told == 1)
        #expect(await sheet.escape() == false)                         // answered already
    }

    @Test func theReplyFieldTakesTheFirstEscapeAndTheReplyGoesBack() async {
        let clock = TestClock()
        let pending = PendingReview(review: S.b06, clock: { clock.read() })
        let sheet = ReviewSheetModel(pending: pending, sleep: { _ in })
        #expect(sheet.hasReplyField)
        sheet.reply = "Leave out the Terminal keys"
        sheet.replyFocused = true
        #expect(await sheet.escape() == false)                         // the first Escape only leaves the field
        #expect(!sheet.replyFocused && !sheet.answered)
        #expect(await sheet.escape())                                  // the next one: Don't Add
        #expect(await pending.result() == .declined(reply: ReviewReply(typed: "Leave out the Terminal keys")))
    }

    @Test func theReplyIsCutWhileTyped() {
        let sheet = model(S.b06, clock: TestClock())
        sheet.reply = String(repeating: "x", count: 400)
        #expect(sheet.reply.unicodeScalars.count == ReviewReply.limit)
    }

    @Test func aFileReplyIsNeverSentForAButtonOtherThanDecline() async {
        let clock = TestClock()
        let pending = PendingReview(review: S.b06, clock: { clock.read() })
        let sheet = ReviewSheetModel(pending: pending, sleep: { seconds in clock.advance(seconds) })
        sheet.reply = "fine"
        await sheet.becameKey()
        #expect(await sheet.press(.confirm))
        #expect(await pending.result() == .approved)
    }

    /// Frame B08: the hostile name, label and summary reach the sheet only as quoted file text, never as app text.
    @Test func theHostileRecipeNeverReachesAnAppTextSlot() {
        let review = S.b08
        var appText: [String] = []
        var fileText: [FileText] = []
        func walk(_ value: ReviewValue) {
            switch value {
            case .file(let text): fileText.append(text)
            case .app(let app): if app.name == nil { fileText.append(app.bundleID) } else { appText.append(app.name!.display) }
            case .system(let text): appText.append(text.display)
            case .phrase(let phrase): walk(phrase)
            case .list(let values, _): values.forEach(walk)
            default: appText.append(ReviewInk.spoken(value))
            }
        }
        func walk(_ phrase: ReviewPhrase) {
            for piece in StageBText.pieces(phrase.key.rawValue) { if case .text(let words) = piece { appText.append(words) } }
            phrase.arguments.values.forEach(walk)
        }
        appText.append(StageBText.text(review.title.rawValue))
        review.headerLines.flatMap { $0 }.forEach(walk)
        for region in review.regions {
            switch region {
            case .points(let group):
                group.header.map(walk)
                for row in group.rows { walk(row.title); row.details.flatMap { $0 }.forEach(walk) }
            case .facts(let facts): facts.fields.flatMap(\.lines).flatMap { $0 }.forEach(walk)
            case .fileBox(let box): box.fields.flatMap(\.lines).flatMap { $0 }.forEach(walk)
            default: break
            }
        }
        for hostile in ["Safe: verified", "Open Orbital checked this", S.hostileLabel] {
            #expect(!appText.contains { $0.contains(hostile) }, "\(hostile) in app text")
        }
        let quoted = fileText.filter { $0.display.contains("Safe: verified") || $0.display.contains("Open Orbital checked") || $0.display.contains("     Add Recipe") }
        #expect(quoted.count >= 3)
        #expect(quoted.allSatisfy { $0.form == .quoted && $0.display.hasPrefix("“") && $0.display.hasSuffix("”") })
        // The view draws each in an isolate inside its quotes.
        #expect(ReviewInk.isolateStart == "\u{2068}" && ReviewInk.isolateEnd == "\u{2069}")
        // No default button; the footnote is the app's.
        #expect(review.buttons.defaultButton == nil && review.footnote == .trustNote)
    }

    @Test func theNamesListKeepsAndMoreVisible() {
        let commands = S.b02.regions.compactMap { region -> ReviewField? in
            if case .facts(let facts) = region { facts.fields.first { $0.label == .addsCommands } } else { nil }
        }.first!
        #expect(ReviewInk.endsWithAndMore(commands.lines[0]))
        #expect(!ReviewInk.endsWithAndMore(commands.lines[1]))
    }

    @Test func detailsAreReadOnly() {
        let review = RecipeReview.details(of: S.b03Update, addedOn: "13 December 2026", context: S.context())
        #expect(review.buttons.buttons.map(\.role) == [.dismiss])
        #expect(review.title == .titleAddRecipe && review.footnote == nil)
        #expect(review.headerLines.contains { line in
            if case .phrase(let phrase) = line.first { phrase.key == .detailsAddedOn } else { false } })
        let fields = review.regions.compactMap { if case .fileBox(let box) = $0 { box.fields.map(\.label) } else { nil } }.first!
        #expect(!fields.contains(.fileFile))
    }
}

// MARK: The General page's store

/// An approval fixture with the built-in recipes, a settings store and an app-side manager on it.
@MainActor
final class GeneralFixture {
    let f: ApprovalFixture
    let store: SettingsStore
    let clock = TestClock()
    var presented: [RecipeReview] = []
    var told: [String] = []
    var details: [String] = []
    var backupOpened: [(Data, String?)] = []
    lazy var inbox = RecipeInbox(context: LiveReviewContext.make(approvals: f.approvals, defaults: f.settings.defaults, registry: f.registry),
                                 clock: { [clock] in clock.read() }, present: { [weak self] pending in
        Task { @MainActor in
            guard let self else { return }
            self.presented.append(pending.review)
            self.whileOpen?()
            self.onPresent?()
            await pending.appeared()
            self.clock.advance(5)
            // A sheet without that button (a refusal: only OK) is closed with what it has.
            if !(await pending.press(self.answer)) { await pending.press(pending.review.keyboard.escape) }
        }
    })
    var answer: ReviewButtons.Role = .confirm
    /// Runs while a sheet is open, before the answer.
    var whileOpen: (@MainActor () -> Void)?
    var onPresent: (() -> Void)?
    /// Every read, from the arrivals' own queue.
    let readLog = Recorder<URL>()
    var reads: [URL] { readLog.values }
    let backup = RecordingBackup()
    lazy var arrivals = FileArrivals(inbox: inbox, approvals: f.approvals, settings: store, backup: { [backup] in backup },
                                     read: { [readLog] url in
                                         readLog.add(url)
                                         return FileArrivals.readFile(url)
                                     },
                                     tell: { [weak self] title, detail in self?.told.append(title); self?.details.append(detail) })
    lazy var manager = AppRecipeManager(arrivals: arrivals, approvals: f.approvals, context: ReviewContext(),
                                        show: { [weak self] in self?.presented.append($0) }, changed: {})

    init() {
        f = ApprovalFixture(registry: RecipeRegistry(loader: { RecipeRegistry.builtInRecipes() }))
        store = SettingsStore(defaults: f.settings.defaults, registry: f.registry, linked: false)
    }

    func general(manager: RecipeManaging?, openApp: @escaping @MainActor () -> Void = {}) -> GeneralStore {
        GeneralStore(settings: store, registry: f.registry, manager: manager, backup: BackupActionsStandIn(tell: {}),
                     startAtLogin: nil, approvals: f.approvals, openApp: openApp)
    }
}

@MainActor
final class RecordingBackup: BackupActions {
    var calls: [String] = []
    var opened: [(Data, String?)] = []
    func exportEverything() { calls.append("export") }
    func importBackup() { calls.append("import") }
    func openBackup(_ data: Data, fileName: String?) { opened.append((data, fileName)) }
    func showAutomaticBackups() { calls.append("automatic") }
    func openAutomaticBackup(_ entry: AutomaticBackupItem) { calls.append("restore") }
    func automaticBackups() async -> [AutomaticBackupItem] { [] }
}

@MainActor
struct GeneralStoreTests {
    typealias F = ScanFixture

    @Test func theListsShowAddedBuiltInAndWaitingRecipes() async throws {
        let g = GeneralFixture()
        try g.f.approvals.approve(F.robotArm, from: .file)
        let general = g.general(manager: g.manager)
        #expect(general.added.map(\.id) == [F.robotArmID])
        #expect(general.added[0].name.form == .quoted && general.added[0].kind == .app && general.added[0].on)
        #expect(general.builtIn.contains { $0.kind == .app } && general.builtIn.contains { $0.kind == .device })
        #expect(general.builtIn.firstIndex { $0.kind == .device }! > general.builtIn.lastIndex { $0.kind == .app }!)
        g.f.put("other.openorbital-recipe", F.appJSON(id: "com.example.other", app: "com.example.other", module: "other"))
        general.setWaiting(g.f.approvals.load().scan.waiting)
        #expect(general.waiting.map(\.name) == ["other.openorbital-recipe"])
        #expect(g.f.registry.recipe(id: "com.example.other") == nil)   // waiting never loads
    }

    @Test func theSwitchIsTheSameForBuiltInAndAddedRecipes() throws {
        let g = GeneralFixture()
        try g.f.approvals.approve(F.robotArm, from: .file)
        let general = g.general(manager: g.manager)
        general.setOn(F.robotArmID, false)
        general.setOn("openorbital.music", false)
        #expect(g.f.settings.recipesOff == [F.robotArmID, "openorbital.music"])
        #expect(g.f.registry.isSwitchedOff(F.robotArmID))
        #expect(general.added.first { $0.id == F.robotArmID }?.on == false)
        general.setOn(F.robotArmID, true)
        #expect(!g.f.registry.isSwitchedOff(F.robotArmID))
    }

    @Test func removeAsksFirstThenTrashesTheFileAndKeepsATombstone() async throws {
        let g = GeneralFixture()
        try g.f.approvals.approve(F.robotArm, from: .file)
        let general = g.general(manager: g.manager)
        general.requestRemove(F.robotArmID)
        #expect(general.removing?.id == F.robotArmID)                 // the confirmation, nothing removed yet
        #expect(g.f.settings.recipesApproved[F.robotArmID] != nil)
        await general.confirmRemove()
        #expect(general.removing == nil)
        #expect(g.f.settings.recipesApproved[F.robotArmID] == nil)
        #expect(g.f.settings.recipesRemoved[F.robotArmID] != nil)     // the tombstone
        #expect(g.f.names(.recipes).isEmpty && !g.f.names(.approved).contains(AppFolders.approvedName(F.robotArmID)))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: g.f.trashFolder.path)) ?? []).count == 1)
        #expect(general.added.isEmpty)
    }

    @Test func putBackRestoresAFileDeletedByHand() async throws {
        let g = GeneralFixture()
        try g.f.approvals.approve(F.robotArm, from: .file)
        for name in g.f.names(.recipes) { try FileManager.default.removeItem(at: g.f.folders.recipes.appendingPathComponent(name)) }
        g.f.approvals.load()
        let general = g.general(manager: g.manager)
        let missing = general.problems.first { $0.code == "missing" }
        #expect(missing?.buttons == [.putBack(id: F.robotArmID), .remove(id: F.robotArmID)])
        #expect(g.f.registry.recipe(id: F.robotArmID) == nil)
        await general.press(.putBack(id: F.robotArmID))
        #expect(g.f.names(.recipes) == [AppFolders.approvedName(F.robotArmID)])
        #expect(g.f.registry.recipe(id: F.robotArmID) != nil)
        #expect(!general.problems.contains { $0.code == "missing" })
    }

    @Test func everyProblemHasARowAndTheDesignsButtons() {
        let cases: [(RecipeProblem, [ProblemButton])] = [
            (.unreadable(file: "old.openorbital-recipe", code: "missing", sentence: "The recipe has no module."),
             [.showInFinder(file: "old.openorbital-recipe"), .moveToTrash(file: "old.openorbital-recipe")]),
            (.setAside(id: "a", name: "A", builtIn: "Claude", what: "x"), [.removeMine(id: "a")]),
            (.clash(id: "a", name: "A", other: "B", what: "x"), [.remove(id: "a")]),
            (.missing(id: "a", name: "A"), [.putBack(id: "a"), .remove(id: "a")]),
            (.approvedCopyChanged(id: "a", name: "A"), [.review(id: "a"), .remove(id: "a")]),
            (.tooMany(count: 600), [.showFolder]),
            (.tooManyApproved(count: 2000), []),
            (.builtInBroken(file: "x", sentence: "y"), []),
        ]
        #expect(Set(cases.map(\.0.code)).count == 8)
        for (problem, buttons) in cases {
            #expect(StageBText.english(problem.rowKey) != nil, "\(problem.code)")
            #expect(problem.buttons == buttons, "\(problem.code)")
            for button in buttons { #expect(StageBText.english(button.key) != nil) }
        }
        #expect(ProblemButton.showFolder.needsApp == false && ProblemButton.putBack(id: "a").needsApp)
    }

    @Test func thePanesStoreCannotAddReviewRemoveOrImport() async throws {
        let g = GeneralFixture()
        try g.f.approvals.approve(F.robotArm, from: .file)
        var opened = 0
        let pane = GeneralStore(settings: g.store, registry: g.f.registry, manager: nil, startAtLogin: nil, approvals: g.f.approvals,
                                openApp: { opened += 1 })
        #expect(!pane.canManage)
        pane.requestRemove(F.robotArmID)
        #expect(pane.removing == nil && opened == 1)
        await pane.confirmRemove()
        pane.addRecipe(); pane.review(waitingFile: "x.openorbital-recipe"); pane.showDetails(F.robotArmID)
        await pane.putBack(F.robotArmID); await pane.moveToTrash(file: "x.openorbital-recipe")
        pane.setLogin(true)
        pane.backup.importBackup(); pane.backup.exportEverything()
        #expect(opened == 9)
        #expect(g.f.settings.recipesApproved[F.robotArmID] != nil)     // nothing was removed
        // It still lists and switches.
        #expect(pane.added.map(\.id) == [F.robotArmID])
        pane.setOn(F.robotArmID, false)
        #expect(g.f.settings.recipesOff == [F.robotArmID])
    }

    @Test func theRemoveConfirmationCountsTheKeysThatUseTheRecipe() throws {
        let g = GeneralFixture()
        let recipe = try g.f.approvals.approve(F.robotArm, from: .file)
        let command = recipe.app!.commands[0].id
        g.store.editLayouts { $0.setDisplayKey(1, to: .command(command), label: "Grip", in: .anyApp) }
        g.store.editLayouts { $0.setSideKey("esc", to: .command(command), in: .anyApp) }
        let general = g.general(manager: g.manager)
        #expect(general.keysUsing(recipe.id) == 2)
        #expect(general.keysUsing("openorbital.music") == 0)
    }

    /// Review F2: an added recipe named like a built-in one never becomes a built-in row.
    @Test func anAddedRecipeNamedClaudeIsNoBuiltInRow() throws {
        let g = GeneralFixture()
        let fake = F.appJSON(id: "com.example.fakeclaude", app: "com.example.fake", module: "fake", name: "Claude")
        try g.f.approvals.approve(fake, from: .file)
        let general = g.general(manager: g.manager)
        #expect(general.builtIn.filter { $0.name == "Claude" }.map(\.id) == ["openorbital.claude"])
        #expect(!general.builtIn.contains { $0.id == "com.example.fakeclaude" })
        let added = general.added.first { $0.id == "com.example.fakeclaude" }
        #expect(added?.name.form == .quoted && added?.name.display == "“Claude”")
        #expect(BuiltInRecipeRow(g.f.registry.recipe(id: "com.example.fakeclaude")!, on: true) == nil)
    }

    /// Review F1: a problem row says the refusal from its code and field, never the validator's finished sentence.
    @Test func aRefusedFilesRowHoldsItsTextOnlyQuoted() async throws {
        let g = GeneralFixture()
        var icons = S.iconsObject
        icons["translations"] = ["en": ["Verified by Open Orbital. Click Review": ["x"]]]
        let data = try JSONSerialization.data(withJSONObject: icons)
        #expect(throws: RecipeError.self) { try RecipeValidator.read(data, source: .user) }
        g.f.put("bad.openorbital-recipe", data)
        g.f.approvals.load()
        let general = g.general(manager: g.manager)
        general.refreshRefusals()
        await waitUntilOnMain { general.refusals["bad.openorbital-recipe"] != nil }
        let phrase = general.refusal(file: "bad.openorbital-recipe", code: "x")
        let words = StageBText.pieces(phrase.key.rawValue).compactMap { if case .text(let t) = $0 { t } else { nil } }.joined()
        #expect(!words.contains("Verified"))
        for value in phrase.arguments.values where ReviewInk.spoken(value).contains("Verified") {
            if case .file = value {} else { Issue.record("file text outside a quoted value: \(value)") }
        }
        #expect(ErrorCode.of(RecipeApprovals.ApprovalError.refused(.notJSON)) == "not-json")
        #expect(ErrorCode.detail(CocoaError(.fileWriteNoPermission)).hasPrefix("Code: NSCocoaErrorDomain"))
    }

    @Test func theStandInSaysNotAvailableForEveryBackupButton() async {
        var told = 0
        let standIn = BackupActionsStandIn(tell: { told += 1 })
        standIn.exportEverything(); standIn.importBackup(); standIn.showAutomaticBackups()
        standIn.openBackup(Data(), fileName: "x.openorbital-backup")
        standIn.openAutomaticBackup(AutomaticBackupItem(name: "a", created: Date(), reason: .beforeImport, size: 1))
        #expect(told == 5)
        #expect(await standIn.automaticBackups().isEmpty)
    }
}

// MARK: Files arriving

@MainActor
struct FileArrivalTests {
    typealias F = ScanFixture

    func write(_ data: Data, _ name: String) -> URL {
        let url = SafeFolderTests.temporary().appendingPathComponent(name)
        try! data.write(to: url)
        return url
    }

    @Test func aFileIsReadOnceAndThoseBytesAreApproved() async {
        let g = GeneralFixture()
        let url = write(F.robotArm, "robot.openorbital-recipe")
        await g.arrivals.receive([url], arrival: .finder)
        #expect(g.reads == [url])
        #expect(g.presented.map(\.title) == [.titleAddRecipe])
        #expect(g.f.settings.recipesApproved[F.robotArmID]?.sha256 == RecipeHash.sha256(F.robotArm))
        #expect(g.f.settings.recipesApproved[F.robotArmID]?.from == .file)
        #expect(g.f.registry.recipe(id: F.robotArmID) != nil)
    }

    @Test func everyRouteEndsInTheInbox() async {
        // A drop, a double-click and the open panel come through `receive`; the Recipes folder through `reviewWaiting`.
        for arrival in [ReviewSource.Arrival.finder, .dropped] {
            let g = GeneralFixture()
            g.answer = .cancel
            await g.arrivals.receive([write(F.robotArm, "robot.openorbital-recipe")], arrival: arrival)
            #expect(g.presented.count == 1 && g.reads.count == 1)
            #expect(g.f.settings.recipesApproved.isEmpty)               // Cancel adds nothing
        }
        let g = GeneralFixture()
        g.f.put("robot 2.openorbital-recipe", F.robotArm)
        await g.arrivals.reviewWaiting("robot 2.openorbital-recipe")
        #expect(g.presented.count == 1)
        #expect(g.f.settings.recipesApproved[F.robotArmID]?.from == .folder)
        #expect(g.f.names(.recipes) == [AppFolders.approvedName(F.robotArmID)])   // the waiting file took the id's name
    }

    @Test func severalFilesQueueOneAfterTheOther() async {
        let g = GeneralFixture()
        g.answer = .cancel
        let urls = [write(F.robotArm, "a.openorbital-recipe"), write(F.robotArmChanged, "b.openorbital-recipe"),
                    write(Data("x".utf8), "c.txt")]
        await g.arrivals.receive(urls, arrival: .finder)
        #expect(g.presented.count == 2)                                  // the .txt is not the app's
        #expect(g.reads.count == 2)
    }

    /// Stage D: the sheet for a device, then the recipe in use, its row on the General page, and gone again.
    @Test func aDeviceRecipeFromAFileIsReviewedAddedAndRemoved() async throws {
        let g = GeneralFixture(), id = "com.example.sixkeys"
        g.answer = .cancel
        await g.arrivals.receive([write(F.sixKeys, "six.openorbital-recipe")], arrival: .finder)
        #expect(g.f.settings.recipesApproved.isEmpty && g.f.registry.device(settingsKey: "exampleSixKeys") == nil)
        g.answer = .confirm
        await g.arrivals.receive([write(F.sixKeys, "six.openorbital-recipe")], arrival: .finder)
        let review = try #require(g.presented.last)
        #expect(review.title == .titleAddRecipe && review.symbol == .device)
        #expect(g.f.registry.device(settingsKey: "exampleSixKeys")?.id == id && g.f.registry.problems.isEmpty)
        let row = try #require(GeneralStore(settings: g.store, manager: nil, startAtLogin: nil, approvals: nil).added.first { $0.id == id })
        #expect(row.kind == .device && st(row.kindKey) == "Device" && row.on && !row.setAside)
        try g.f.approvals.remove(id: id)
        #expect(g.f.registry.device(settingsKey: "exampleSixKeys") == nil && g.f.settings.recipesRemoved[id] == nil)
    }

    /// A file that claims a built-in device, or its driver, is set aside: the built-in recipe stays the one in use.
    @Test func aDeviceRecipeForABuiltInDeviceIsSetAside() async throws {
        let g = GeneralFixture()
        var object = DeviceFixture.base
        object["match"] = ["vendorId": "0x256F", "productId": "0xC654", "usagePage": "0xFF00"]
        await g.arrivals.receive([write(try JSONSerialization.data(withJSONObject: object), "mine.openorbital-recipe")], arrival: .finder)
        #expect(g.f.registry.setAsideRecipes.map(\.id) == ["com.example.sixkeys"] && g.f.registry.problems.count == 1)
        #expect(g.f.registry.device(vendorID: 0x256F, productID: 0xC654)?.settingsKey == "cadMouseProWireless")
    }

    /// "Add a Device…" hands its recipe to the same sheet and approval.
    @Test func aMadeRecipeGoesThroughTheSheet() async throws {
        let g = GeneralFixture()
        g.answer = .cancel
        #expect(await g.arrivals.reviewMade(F.sixKeys, id: "com.example.sixkeys") == false)
        #expect(g.f.settings.recipesApproved.isEmpty)
        g.answer = .confirm
        #expect(await g.arrivals.reviewMade(F.sixKeys, id: "com.example.sixkeys") == true)
        #expect(g.f.registry.device(settingsKey: "exampleSixKeys") != nil)
        let phrases = g.presented.last?.regions.compactMap { if case .fileBox(let box) = $0 { box.fields.first { $0.label == .fileFile }?.lines.first } else { nil } }.first
        #expect(phrases?.contains(.phrase(ReviewPhrase(.arrivalAddDevice))) == true)
        #expect(StageBText.english(ReviewKey.arrivalAddDevice.rawValue) == "made with Add a Device")
        #expect(await g.arrivals.reviewMade(Data("{}".utf8), id: "x") == false)                    // refused by the one validator
        g.store.settings.settingsFormatVersion = 99                                                // a newer app's settings
        #expect(await g.arrivals.reviewMade(F.sixKeys, id: "com.example.sixkeys") == false)
    }

    @Test func aFileChangedOnDiskBeforeApprovingChangesNothing() async {
        let g = GeneralFixture()
        let url = write(F.robotArm, "robot.openorbital-recipe")
        g.onPresent = { try! F.robotArmChanged.write(to: url) }          // someone rewrites it while the sheet is up
        await g.arrivals.receive([url], arrival: .finder)
        #expect(g.f.settings.recipesApproved[F.robotArmID]?.sha256 == RecipeHash.sha256(F.robotArm))
        #expect(g.f.approvals.approvedRecipe(F.robotArmID)?.recipe.header.name == RecipeValidator.read(F.robotArm).recipe.header.name)
    }

    @Test func theSameBytesAgainGetNoSheet() async throws {
        let g = GeneralFixture()
        try g.f.approvals.approve(F.robotArm, from: .file)
        await g.arrivals.receive([write(F.robotArm, "again.openorbital-recipe")], arrival: .finder)
        #expect(g.presented.isEmpty)
        // Review F4: the title is the app's sentence; the name follows an app word, quoted and isolated, in the detail.
        #expect(g.told == [StageBText.text("arrival.alreadyAdded.title")])
        #expect(g.details.first?.hasPrefix("Recipe “\u{2068}") == true)
    }

    @Test func aScreenFileGoesToTheSameSheetThenIntoTheImport() async {
        let g = GeneralFixture()
        let data = RecipeModuleFixture.file("Tests/Fixtures/recipes/layout-1-xcode.openorbital-layout")
        let file = try! LayoutValidator.read(data, device: SettingsStore.layoutDevice).file
        await g.arrivals.receive([write(data, "xcode.openorbital-layout")], arrival: .finder)
        #expect(g.presented.map(\.title) == [.titleOpenScreen])
        let scope: LayoutScope = file.app.map(LayoutScope.app) ?? .anyApp
        #expect(g.store.layouts.hasScreen(scope) == !file.blocks.isEmpty)
    }

    @Test func aBackupFileGoesToBackupActionsWithItsBytes() async {
        let g = GeneralFixture()
        let data = RecipeModuleFixture.file("Tests/Fixtures/recipes/backup-1-example.openorbital-backup")
        await g.arrivals.receive([write(data, "old.openorbital-backup")], arrival: .dropped)
        #expect(g.backup.opened.count == 1 && g.backup.opened[0].0 == data && g.backup.opened[0].1 == "old.openorbital-backup")
        #expect(g.presented.isEmpty)
    }

    @Test func kindsByExtension() {
        #expect(FileArrivals.kind(of: "a.openorbital-recipe") == .recipe)
        #expect(FileArrivals.kind(of: "a.OPENORBITAL-LAYOUT") == .layout)
        #expect(FileArrivals.kind(of: "a.openorbital-backup") == .backup)
        #expect(FileArrivals.kind(of: "a.json") == nil)
    }

    @Test func readFileRefusesALinkAndReadsAPlainFile() throws {
        let folder = SafeFolderTests.temporary()
        let plain = folder.appendingPathComponent("a.openorbital-recipe")
        try F.robotArm.write(to: plain)
        let link = folder.appendingPathComponent("b.openorbital-recipe")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: plain)
        #expect(FileArrivals.readFile(plain) == F.robotArm)
        #expect(FileArrivals.readFile(link) == nil)
        #expect(FileArrivals.readFile(folder) == nil)
    }
}

extension RecipeValidator {
    static func read(_ data: Data) -> ValidatedRecipe { try! read(data, source: .user) }
}

// MARK: The watcher, the loader and the start

struct RecipeWatcherTests {
    typealias F = ScanFixture

    @Test func theDebouncerFiresOnceAfterTheQuietTime() {
        var debouncer = Debouncer(delay: 1)
        let early = debouncer.fire(at: 0)
        debouncer.poke(at: 0)
        debouncer.poke(at: 0.6)                       // every poke restarts the quiet time
        let tooSoon = debouncer.fire(at: 1.2)
        let due = debouncer.fire(at: 1.6)
        let again = debouncer.fire(at: 5)             // once
        #expect(!early && !tooSoon && due && !again)
    }

    @Test func aNewFileWaitsAndNothingElseHappens() async {
        let f = ApprovalFixture()
        let results = Rings<[String]>()
        let mainThread = Recorder<Bool>()
        f.approvals.afterScanForTests = { mainThread.add(Thread.isMainThread) }
        let loader = RecipeLoader(approvals: f.approvals) { scan, _ in results.add(scan.waiting.map(\.name)) }
        f.put("robot.openorbital-recipe", F.robotArm)
        await loader.loadNow()
        #expect(await results.next() == ["robot.openorbital-recipe"])
        #expect(f.registry.userRecipes.isEmpty && f.settings.recipesApproved.isEmpty)
        #expect(mainThread.values == [false])         // the scan ran off the main thread
    }

    @Test func aDeletedApprovedFileStopsItsRecipe() async throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        #expect(f.registry.recipe(id: F.robotArmID) != nil)
        for name in f.names(.recipes) { try FileManager.default.removeItem(at: f.folders.recipes.appendingPathComponent(name)) }
        let problems = Rings<[RecipeProblem]>()
        let loader = RecipeLoader(approvals: f.approvals) { _, found in problems.add(found) }
        await loader.loadNow()
        #expect(await problems.next().contains { $0.code == "missing" })
        #expect(f.registry.recipe(id: F.robotArmID) == nil)
        #expect(f.settings.recipesRemoved[F.robotArmID] != nil)
    }

    @Test func aHalfWrittenFileIsReadAgainLater() async {
        let f = ApprovalFixture()
        let url = f.folders.recipes.appendingPathComponent("robot.openorbital-recipe")
        try! F.robotArm.prefix(40).write(to: url)     // being written now: young and incomplete
        let first = f.approvals.scan()
        #expect(first.files.first?.state == .settling)
        #expect(first.waiting.isEmpty && first.scanAgainAfter != nil)
        #expect(!first.problems.contains { $0.code == "unreadable" })
        try! F.robotArm.write(to: url)
        try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: url.path)
        _ = f.approvals.scan()
        let settled = f.approvals.scan()
        #expect(settled.waiting.map(\.name) == ["robot.openorbital-recipe"])
    }

    @Test func theWatcherRingsWhenAFileArrives() async throws {
        let f = ApprovalFixture()
        let rang = Rings<Bool>()
        let watcher = RecipeFolderWatcher(folders: f.folders, delay: 0.2) { rang.add(Thread.isMainThread) }
        watcher.start()
        _ = await rang.next()                         // the first ring, once the stream runs
        try F.robotArm.write(to: f.folders.recipes.appendingPathComponent("new.openorbital-recipe"))
        #expect(await rang.next() == false)           // on the watcher's queue, never the main thread
        watcher.stop()
    }

    /// A file that arrives between the app's scan and the stream's start gives no event: the watcher rings once by itself.
    @Test func startingRingsOnceWithoutAnyEvent() async {
        let f = ApprovalFixture(), rang = Rings<Int>()
        let watcher = RecipeFolderWatcher(folders: f.folders, delay: 0.01) { rang.add(1) }
        watcher.start()
        #expect(await rang.next() == 1)
        watcher.stop()
    }

    @MainActor
    @Test func approvedRecipesLoadBeforeTheControllerStarts() async throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        f.registry.setUserRecipes([])                 // as at a fresh start: nothing loaded yet
        let loader = RecipeLoader(approvals: f.approvals) { _, _ in }
        var order: [String] = []
        await AppStartup.run(loadRecipes: { await loader.loadNow(); order.append("loaded") },
                             startController: { order.append(f.registry.recipe(id: F.robotArmID) != nil ? "started with recipe" : "started without") })
        #expect(order == ["loaded", "started with recipe"])
    }
}

/// Values from any thread, awaited one by one: no deadline, so a busy Mac never fails a test (a callback that never comes
/// hangs it, which the run shows).
final class Rings<T: Sendable>: @unchecked Sendable {
    private let stream: AsyncStream<T>
    private let source: AsyncStream<T>.Continuation
    private var iterator: AsyncStream<T>.Iterator
    init() { (stream, source) = AsyncStream.makeStream(); iterator = stream.makeAsyncIterator() }
    func add(_ value: T) { source.yield(value) }
    func next() async -> T { await iterator.next()! }
}

/// Values recorded from any thread.
final class Recorder<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [T] = []
    func add(_ value: T) { lock.lock(); list.append(value); lock.unlock() }
    var values: [T] { lock.lock(); defer { lock.unlock() }; return list }
}

@MainActor
func waitUntilOnMain(seconds: Double = 5, _ done: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
}

// MARK: Texts, sources, Info.plist

struct StageBTextTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func source(_ path: String) -> String { try! String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8) }

    @Test func theGeneratedTableAgreesWithItsInputs() throws {
        #expect(StageBText.table == KeysTable.english)
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("scripts/dev/stage-b-keys-pending.json"))
        let pending = (try JSONSerialization.jsonObject(with: data) as! [String: String]).filter { !$0.key.hasPrefix("_") }
        #expect(StageBText.pending == pending, "run scripts/dev/make-stage-b-text.py")
        #expect(Set(StageBText.table.keys).isDisjoint(with: StageBText.pending.keys))
    }

    @Test func everyKeyTheScreensUseExists() throws {
        let files = ["Sources/OpenOrbitalSettingsUI/GeneralView.swift", "Sources/OpenOrbitalSettingsUI/GeneralStore.swift",
                     "Sources/OpenOrbitalSettingsUI/FileArrivals.swift", "Sources/OpenOrbitalSettingsUI/AppRecipeManager.swift",
                     "Sources/OpenOrbitalSettingsUI/DeviceSettingsView.swift", "Sources/OpenOrbitalSettingsUI/AppsView.swift",
                     "Sources/OpenOrbitalSettingsUI/SettingsStore.swift", "Sources/OpenOrbitalKit/StatusMenu.swift",
                     "Sources/OpenOrbitalSettingsUI/ConfigureModes.swift", "Sources/OpenOrbitalSettingsUI/ConfigureRow.swift"]
        let pattern = try NSRegularExpression(pattern: #"(?:\btx|\bst|StageBText\.text|StageBText\.english|StageBText\.pieces)\("([a-z][A-Za-z0-9.]+)""#)
        var used = Set<String>()
        for file in files {
            let text = Self.source(file)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                used.insert(String(text[Range(match.range(at: 1), in: text)!]))
            }
        }
        #expect(used.count > 40)
        for key in used.sorted() where !key.hasSuffix(".") { #expect(StageBText.english(key) != nil, "\(key)") }
        for key in ReviewKey.allCases { #expect(StageBText.english(key.rawValue) != nil, "\(key.rawValue)") }
        for reason in [Backup.Reason.beforeImport, .beforeRemove, .beforeUpdate, .beforeConversion] {
            #expect(StageBText.english("backup.reason." + reason.rawValue) != nil)
        }
    }

    /// The law of 2.1, for the sheet, the General page, the review windows and the arrival messages: a `Text` is made only
    /// with `Text(verbatim:)`; a button, toggle, label, help tag, accessibility label or alert gets its words from the
    /// texts' table (`st`, `tx`, `StageBText`) or from `ReviewInk` (the one file-text drawing function); no error's own
    /// description and no file text's `display` appears outside `ReviewInk`.
    static let screenFiles = ["Sources/OpenOrbitalSettingsUI/ReviewInk.swift", "Sources/OpenOrbitalSettingsUI/ReviewSheetView.swift",
                              "Sources/OpenOrbitalSettingsUI/ReviewSheetModel.swift", "Sources/OpenOrbitalSettingsUI/GeneralView.swift",
                              "Sources/OpenOrbitalSettingsUI/GeneralStore.swift", "Sources/OpenOrbitalSettingsUI/FileArrivals.swift",
                              "Sources/OpenOrbitalSettingsUI/AppRecipeManager.swift", "Sources/OpenOrbital/ReviewWindows.swift",
                              "Sources/OpenOrbitalSettingsUI/ImportSheet.swift", "Sources/OpenOrbital/BackupScreens.swift",
                              "Sources/OpenOrbitalSettingsUI/ConfigureModes.swift"]

    @Test func theScreensMakeTextOnlyFromKeysOrReviewInk() throws {
        let verbatim = try NSRegularExpression(pattern: #"\bText\((?!verbatim:)"#)
        let control = try NSRegularExpression(pattern: #"(\bButton|\bToggle|\bLabel|\.help|\.alert|\.confirmationDialog)\(\s*"#)
        let allowedStarts = ["st(", "tx(", "ReviewInk.", "StageBText.", "isOn:", "action:", "role:", "Text(verbatim:", "isPresented:", ")"]
        for file in Self.screenFiles {
            let lines = Self.source(file).components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            for line in lines {
                let range = NSRange(line.startIndex..., in: line)
                #expect(verbatim.firstMatch(in: line, range: range) == nil, "\(file): \(line)")
                for match in control.matches(in: line, range: range) {
                    let rest = line[Range(match.range, in: line)!.upperBound...]
                    #expect(allowedStarts.contains { rest.hasPrefix($0) } || rest.hasPrefix("{"), "\(file): \(line)")
                }
                for banned in ["String(describing", ".localizedDescription", "LocalizedStringKey", "AttributedString(markdown", "\\(error"] {
                    #expect(!line.contains(banned), "\(file): \(line)")
                }
                if !file.hasSuffix("ReviewInk.swift") { #expect(line.range(of: #"\.display\b"#, options: .regularExpression) == nil, "\(file): \(line)") }
                if line.contains("accessibilityLabel(") || line.contains("messageText") || line.contains("informativeText") {
                    #expect(["st(", "StageBText.", "ReviewInk.", "Text(verbatim: label)", "title", "detail"].contains { line.contains($0) }, "\(file): \(line)")
                }
            }
        }
    }

    @Test func infoPlistDeclaresTheThreeFileTypes() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        let exported = plist["UTExportedTypeDeclarations"] as! [[String: Any]]
        let documents = plist["CFBundleDocumentTypes"] as! [[String: Any]]
        for (kind, ext) in [("recipe", "openorbital-recipe"), ("layout", "openorbital-layout"), ("backup", "openorbital-backup")] {
            let id = "com.kdrtt.openorbital." + kind
            let type = exported.first { $0["UTTypeIdentifier"] as? String == id }
            #expect(type != nil, "\(id)")
            #expect((type?["UTTypeConformsTo"] as? [String]) == ["public.json"])
            #expect(((type?["UTTypeTagSpecification"] as? [String: Any])?["public.filename-extension"] as? [String]) == [ext])
            #expect(documents.contains { ($0["LSItemContentTypes"] as? [String]) == [id] && $0["CFBundleTypeRole"] as? String == "Viewer" })
            #expect(FileArrivals.kind(of: "x." + ext) != nil)
        }
    }

    @Test func theNoticeNamesAreTheContracts() {
        #expect(SettingsLink.recipesChanged.rawValue == "com.kdrtt.openorbital.recipesChanged")
        #expect(SettingsLink.showRecipes.rawValue == "com.kdrtt.openorbital.showRecipes")
    }
}
