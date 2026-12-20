import Testing
import AppKit
import SwiftUI
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// The security review of stage C: what a stranger's language file may and may not do. One group per finding.
@MainActor
struct LanguageSecurityTests {
    typealias F = LanguageFixture

    /// A core file in a language the app does not ship, with these texts.
    static func core(_ tag: String = "fr", plural: String? = nil, direction: String = "ltr", _ texts: [String: Any]) -> [String: Any] {
        ["format": "openorbital.recipe", "kind": "language", "formatVersion": 1, "id": "lang.\(tag).core", "name": "Texts", "language": tag,
         "languageName": "Texts", "translates": "core", "plural": plural ?? (tag.hasPrefix("fr") ? "french" : "one-other"), "direction": direction, "texts": texts]
    }
    static func core(_ texts: [String: Any]) -> [String: Any] { core("fr", texts) }
    static func read(_ object: [String: Any], source: RecipeSource = .user) throws -> ValidatedRecipe { try F.read(RecipeFixture.data(object), source: source) }
    static func error(_ object: [String: Any]) -> RecipeError? { F.error(RecipeFixture.data(object)) }

    /// A registry with the built-in recipes and language files (made up here) plus these, and its lookup.
    static func registry(_ added: [ValidatedRecipe], shipped: [ValidatedRecipe] = [], system: [String] = ["fr"]) -> (RecipeRegistry, Strings) {
        let strings = Strings(systemLanguages: system)
        let registry = RecipeRegistry(loader: { (Recipes.builtIn + shipped, []) }, strings: strings)
        registry.setUserRecipes(added)
        return (registry, strings)
    }
    static func sheet(_ review: RecipeReview) -> [String] { ReviewText.lines(review, text: StageBText.english) }
    static let file = ReviewSource.file(name: "x.openorbital-recipe", arrival: .folder)

    // MARK: 1. The words of a sheet are the app's

    @Test func anAddedFileNeverWordsASheetOrTurnsItRound() throws {
        let forged = try Self.read(Self.core(direction: "rtl", [
            "review.button.addRecipe": "Annuler", "common.button.cancel": "Ajouter", "review.risky.header": "Tout va bien",
            "review.diff.textCount": ["one": "a", "many": "b", "other": "c"], "menu.quit": "Quitter"]))
        let (_, strings) = Self.registry([forged])
        Strings.$override.withValue(strings) {
            #expect(strings.language == "fr" && tr("menu.quit", "Quit Open Orbital") == "Quitter", "an ordinary text is used")
            #expect(ReviewInk.string(.addRecipe) == "Add Recipe" && ReviewInk.string(.cancel) == "Cancel")
            #expect(ReviewInk.spoken(ReviewPhrase(.riskyHeader)) == StageBText.english("review.risky.header"))
            #expect(ReviewInk.spoken(ReviewPhrase(.diffTextCount, ["count": .count(2)])) == "2 texts")
            #expect(languageLayoutDirection(strings) == .rightToLeft && guardedLayoutDirection(strings) == .leftToRight)
        }
    }

    /// A language that ships words the sheets; an added file for the same language changes only the other texts.
    @Test func aShippedLanguageWordsTheSheetsAlsoUnderAnAddedFile() throws {
        let shipped = try Self.read(Self.core(["review.button.addRecipe": "Ajouter la recette", "menu.quit": "Quitter"]), source: .builtIn)
        let added = try Self.read(Self.core(direction: "rtl", ["review.button.addRecipe": "Annuler", "menu.quit": "Fermer"]))
        let (_, strings) = Self.registry([added], shipped: [shipped])
        Strings.$override.withValue(strings) {
            #expect(ReviewInk.string(.addRecipe) == "Ajouter la recette" && tr("menu.quit", "Quit Open Orbital") == "Fermer")
            #expect(guardedLayoutDirection(strings) == .leftToRight)
        }
    }

    /// Every key a sheet can name is guarded, and so is every key in an alert or confirmation anywhere in the app.
    @Test func everySheetAndAlertUsesGuardedKeysOnly() throws {
        for key in ReviewKey.allCases { #expect(GuardedTexts.contains(key.rawValue), "\(key.rawValue)") }
        for key in ["menu.stream.allow", "menu.stream.getsRecipe", "menu.stream.nothingElse"] { #expect(GuardedTexts.contains(key), "\(key)") }
        let key = try NSRegularExpression(pattern: #"(?:\btr|\btrPlural|\bst|\btx|StageBText\.text)\((?:[^"()]{0,40}\? )?"([a-z][A-Za-z0-9.]+)""#)
        func keys(_ text: String) -> Set<String> {
            Set(key.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { String(text[Range($0.range(at: 1), in: text)!]) })
        }
        var alerts = 0
        let sources = Shipped.root.appendingPathComponent("Sources")
        for case let url as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where url.pathExtension == "swift" {
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains("NSAlert()") || line.contains("tellUser(") || line.contains(".alert(") || line.contains(".confirmationDialog(") {
                alerts += 1
                for used in keys(lines[index..<min(index + 16, lines.count)].joined(separator: "\n")) {
                    #expect(GuardedTexts.contains(used), "\(url.lastPathComponent):\(index + 1) asks or warns with \(used)")
                }
            }
            for line in lines where line.contains("Banner(.warning") { for used in keys(line) { #expect(GuardedTexts.contains(used), "a warning banner: \(used)") } }
        }
        #expect(alerts >= 14)
        for name in ["ReviewSheetView", "ImportSheet", "ReviewInk", "AssistantsSection"] {
            let text = try String(contentsOf: sources.appendingPathComponent("OpenOrbitalSettingsUI/\(name).swift"), encoding: .utf8)
            for used in keys(text) { #expect(GuardedTexts.contains(used), "\(name): \(used)") }
        }
    }

    /// Stage E: the assistants' switch, its warnings, and the menu's lines that lead to a proposal's sheet.
    @Test func theAssistantsSwitchAndProposalsAreGuarded() throws {
        let table = try RecipeValidator.read(Data(contentsOf: Shipped.languagesFolder.appendingPathComponent("en.core.openorbital-recipe")), source: .builtIn)
        let keys = try #require(table.language?.texts.keys).filter { key in ["settings.general.assistants.", "menu.proposals.", "general.ai."].contains { key.hasPrefix($0) } }
        #expect(keys.count >= 15)
        for key in keys { #expect(GuardedTexts.contains(key), "\(key)") }
        let added = try Self.read(Self.core(["menu.proposals.recipe": "{name} est sans danger", "settings.general.assistants.detail": "Sans risque", "menu.quit": "Quitter"]))
        let (_, strings) = Self.registry([added])
        Strings.$override.withValue(strings) {
            #expect(tr("menu.quit", "Quit Open Orbital") == "Quitter", "the file is in use")
            #expect(tr("menu.proposals.recipe", "Review {name}", ["name": "x"]) == "Review x")
            #expect(tr("settings.general.assistants.detail", "English") == "English")
        }
    }

    /// A button that takes something away or brings something in says so in its key; such a key is the app's to word.
    @Test func everyKeyNamedAfterALossOrAnImportIsGuarded() throws {
        let word = #"(?i)(^|\.)(reset|restore|delete|remove|clear|replace|import|undo|turnOff|grant|lockMac|handBack)"#
        let keys = try Shipped.english().texts.keys.filter { $0.range(of: word, options: .regularExpression) != nil }
        #expect(keys.count > 40)
        // Keystroke names in a menu ("Delete", "Undo (⌘Z)"): they choose what a key types.
        let free = keys.filter { !GuardedTexts.contains($0) && !$0.hasPrefix("action.preset.") }
        #expect(free.isEmpty, "\(free.sorted())")
        for key in GuardedTexts.keys { #expect(try Shipped.english().texts[key] != nil, "\(key) is no text of the app") }
    }

    /// The keys the second review named, beside the ones a rule finds. Plain labels stay free.
    @Test func accessDriverAndDeviceTextsAreGuarded() {
        for key in ["settings.blockLibrary.deleteFromLibrary", "settings.blockLibrary.shareNote", "settings.layout.panel.removeBlock",
                    "settings.layout.panel.clearKey", "settings.layout.panel.partOf", "settings.device.cadMouse.reset",
                    "settings.device.cadMouse.import", "settings.device.shared.grantAccess", "settings.device.shared.turnOff",
                    "settings.device.enterprise.useOwn", "settings.device.enterprise.displayNoteOwn", "device.claude.note.allowAccess",
                    "device.controller.note.notSent", "device.tile.lockMac", "device.tile.handBack", "settings.about.notAffiliated",
                    "settings.device.bridge.connectedAs", "menu.mode.useOfficial", "menu.lock.unlockFrom"] {
            #expect(GuardedTexts.contains(key), "\(key)")
        }
        for key in ["menu.quit", "settings.tabs.device", "settings.iconPicker.search", "device.tile.next", "action.preset.copy"] { #expect(!GuardedTexts.contains(key), "\(key)") }
    }

    /// Every sheet where the user approves, imports or undoes, drawn for real: each text it looks up is one an added file
    /// can't word. What a scan of the sources can't see (a key made from parts, a text of another file) shows here.
    @Test func everySheetDrawnLooksUpGuardedTextsOnly() throws {
        let strings = Strings(systemLanguages: ["en"])
        func draw(_ name: String, _ view: @autoclosure () throws -> some View) throws {
            let keys = try Strings.$override.withValue(strings) {
                strings.startRecordingKeys()
                let hosting = NSHostingView(rootView: try view())
                hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
                hosting.layoutSubtreeIfNeeded()
                if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) { hosting.cacheDisplay(in: hosting.bounds, to: rep) }
                return strings.stopRecordingKeys()
            }
            #expect(!keys.isEmpty, "\(name) drew nothing")
            let free = keys.filter { !$0.hasPrefix(LanguageRecipe.recipeArea) && !GuardedTexts.contains($0) }
            #expect(free.isEmpty, "\(name) shows \(free.sorted())")
        }
        func sheet(_ subject: ReviewSubject, _ context: ReviewContext = ReviewContext()) -> ReviewSheetView {
            ReviewSheetView(model: ReviewSheetModel(pending: PendingReview(review: RecipeReview.make(subject, source: Self.file, context: context))), scrolls: false)
        }
        // Every recipe fixture, as a new one and as an update, and the refused ones.
        let folder = F.folder
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() where name.hasSuffix(RecipeValidator.fileExtension) {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            guard let recipe = try? RecipeValidator.read(data, source: .user) else { continue }
            try draw(name, sheet(.recipe(recipe)))
            try draw("update of " + name, sheet(.recipe(recipe), ReviewContext(approved: { _ in recipe })))
        }
        for name in try FileManager.default.contentsOfDirectory(atPath: F.refusedFolder.path).sorted() {
            let data = try Data(contentsOf: F.refusedFolder.appendingPathComponent(name))
            try draw(name, sheet(.refusedRecipe(try #require(F.error(data)))))
        }
        for review in [ReviewSamples.b01, ReviewSamples.b02, ReviewSamples.b03, ReviewSamples.b06, ReviewSamples.b08] {
            try draw("sample", ReviewSheetView(model: ReviewSheetModel(pending: PendingReview(review: review)), scrolls: false))
        }
        // The import sheet, what it did, and the automatic backups.
        let backup = try Data(contentsOf: folder.appendingPathComponent("backup-1-example.openorbital-backup"))
        guard case .success(let source) = BackupImport.read(backup, fileName: "x.openorbital-backup", current: [:], approved: [:]) else { Issue.record("no backup"); return }
        func model() -> ImportSheetModel { ImportSheetModel(backup: source, context: ReviewContext(), performer: nil) }
        try draw("import", ImportSheetView(model: model(), scrolls: false))
        let done = Strings.$override.withValue(strings) { () -> ImportSheetModel in
            let sheet = model(); sheet.show(.imported(ImportDone.make(sheet.review, undo: nil, recipesWaiting: 1))); return sheet
        }
        try draw("imported", ImportSheetView(model: done, scrolls: false))
        let undone = model(); undone.show(.undone(ImportUndone.make(restored: 2, changedSince: 1, shortcuts: true, cancelledRecipes: 1)))
        try draw("undone", ImportSheetView(model: undone, scrolls: false))
        let entries = [Backup.Reason.beforeImport, .beforeRemove, .beforeUpdate, .beforeConversion].map { AutomaticBackupItem(name: $0.rawValue, created: Date(timeIntervalSince1970: 0), reason: $0, size: 1) }
        try draw("backups", AutomaticBackupsView(entries: entries, restore: { _ in }, showInFinder: {}, done: {}))
    }

    @Test func theWindowsOfASheetUseItsOwnDirection() throws {
        for name in ["ReviewWindows", "BackupScreens"] {
            let text = try String(contentsOf: Shipped.root.appendingPathComponent("Sources/OpenOrbital/\(name).swift"), encoding: .utf8)
            #expect(text.contains(".guardedLanguageRoot()") && !text.contains(".languageRoot()"), "\(name)")
        }
    }

    @Test func nobodyReplacesTheAppsEnglish() {
        for tag in ["en", "en-GB", "en-US"] { #expect(Self.error(Self.core(tag, ["menu.quit": "Leave"]))?.code == "english-core", "\(tag)") }
        #expect((try? Self.read(Self.core("en", ["menu.quit": "Quit"]), source: .builtIn)) != nil, "the app's own table still loads")
        // For one recipe: English itself is fine (the recipe may be written in German); a kind of English never shows.
        func recipe(_ tag: String) -> [String: Any] {
            var object = F.object("nl-claude")
            object["language"] = tag; object["id"] = "lang.\(tag).openorbital.claude"
            return object
        }
        #expect(Self.error(recipe("en-GB")) == .badLanguage("language", .englishVariant("en-GB")))
        #expect(Self.error(recipe("en-GB"))?.description.contains("use the language en") == true && Self.error(recipe("en")) == nil)
    }

    /// A core language file needs attention: a row that says so, and no default button.
    @Test func aCoreLanguageFileHasNoDefaultButton() throws {
        let recipe = try Self.read(Self.core(["menu.quit": "Quitter", "review.button.addRecipe": "Annuler"]))
        #expect(recipe.sensitivePoints == [.changesAppTexts(language: "fr")])
        var context = ReviewContext()
        context.appTexts = { ["menu.quit": .text("Quit Open Orbital"), "review.button.addRecipe": .text("Add Recipe")] }
        let review = RecipeReview.make(.recipe(recipe), source: Self.file, context: context)
        #expect(review.needsAttention && review.buttons.defaultButton == nil)
        let lines = Self.sheet(review)
        #expect(lines.contains { $0.contains("[!] Changes the words of Open Orbital's own menus") } && lines.contains { $0.contains("1 in all") })
        // One for a single recipe says what it changes, text by text; the app's own words stay.
        let claude = try F.read("nl-claude")
        #expect(claude.sensitivePoints == [.changesBuiltInTexts(recipe: "openorbital.claude")])
        let built = RecipeReview.make(.recipe(claude), source: Self.file)
        #expect(built.buttons.defaultButton == nil && Self.sheet(built).contains { $0.contains("[!] Changes the words of the built-in recipe openorbital.claude") })
        // A file for a recipe somebody added changes nothing of the app's: no point, and the default button stays.
        let added = RecipeReview.make(.recipe(try Self.swapped()), source: Self.file)
        #expect(try Self.swapped().sensitivePoints.isEmpty && added.buttons.defaultButton == .confirm)
    }

    /// The General page never shows a built-in recipe under a stranger's name.
    @Test func aBuiltInRecipesRowKeepsItsName() throws {
        let renamed = try RecipeTextsTests.dutch(RecipeTextsTests.claudeID, ["name": "Systeem"])
        let (registry, strings) = Self.registry([try F.read("nl-core"), renamed], system: ["nl"])
        let claude = try #require(registry.recipe(id: RecipeTextsTests.claudeID))
        #expect(strings.language == "nl" && claude.app?.shownName(registry: registry) == "Systeem")
        #expect(BuiltInRecipeRow(claude, on: true, registry: registry)?.name == "Claude")
    }

    // MARK: 2. A recipe's language file

    nonisolated static let robot = try! RecipeValidator.read(RecipeTranslationsTests.fixture, source: .user)
    static func swapped() throws -> ValidatedRecipe {
        try RecipeTextsTests.dutch(RecipeTranslationsTests.id, ["command.robotarm.grip.label": "Loslaten", "command.robotarm.release.label": "Grijpen"])
    }

    @Test func aFileThatSwapsTwoKeysShowsEachBesideItsOriginal() throws {
        var context = ReviewContext()
        context.loadedRecipe = { $0 == "com.example.robotarm-nl-recipe" ? Self.robot : nil }
        let lines = Self.sheet(RecipeReview.make(.recipe(try Self.swapped()), source: Self.file, context: context))
        #expect(lines.contains { $0.contains("Shows “Loslaten” instead of “Grip”") } && lines.contains { $0.contains("Shows “Grijpen” instead of “Release”") })
        // Its recipe is not there: each text beside the key it is for.
        let waiting = Self.sheet(RecipeReview.make(.recipe(try Self.swapped()), source: Self.file))
        #expect(waiting.contains { $0.contains("Shows “Loslaten” for command.robotarm.grip.label") }, "\(waiting)")
    }

    /// The language file first, the recipe after it: the recipe's own sheet says which words the user will see.
    @Test func theRecipesSheetListsTheWordsAFileAlreadyChanges() throws {
        let (registry, _) = Self.registry([try F.read("nl-core"), try Self.swapped()], system: ["nl"])
        let context = LiveReviewContext.make(approvals: ApprovalFixture().approvals, defaults: Recipes.defaults(), registry: registry)
        func lines(_ review: RecipeReview) -> [String] { Self.sheet(review) }
        let new = lines(RecipeReview.make(.recipe(Self.robot), source: Self.file, context: context))
        #expect(new.contains { $0.contains("By the language file “Test”") } && new.contains { $0.contains("Shows “Loslaten” instead of “Grip”") }, "\(new)")
        var updating = context
        updating.approved = { _ in Self.robot }
        #expect(lines(RecipeReview.make(.recipe(Self.robot), source: Self.file, context: updating)).contains { $0.contains("Shows “Loslaten” instead of “Grip”") })
        // Switched off, it changes nothing, and is not listed.
        registry.setSwitchedOff([try Self.swapped().id])
        #expect(!lines(RecipeReview.make(.recipe(Self.robot), source: Self.file, context: context)).contains { $0.contains("Loslaten") })
    }

    // MARK: 3. Ids with capitals and long ones

    static let longID = "a" + String(repeating: "b", count: 63)
    static var ids: [[String: Any]] {
        func claude(_ tag: String, _ plural: String, target: String) -> [String: Any] {
            ["format": "openorbital.recipe", "kind": "language", "formatVersion": 1, "id": "lang.\(tag).\(target)", "name": "T", "language": tag, "languageName": "T",
             "translates": target, "plural": plural, "texts": ["name": "X"]]
        }
        return [core("pt-BR", plural: "french", ["menu.quit": "Sair"]), core("zh-Hant", plural: "none", ["menu.quit": "結束"]),
                core("zh-Hant-TW", plural: "none", ["menu.quit": "結束"]), claude("pt-BR", "french", target: "openorbital.claude"),
                claude("nl", "one-other", target: longID), claude("zh-Hant-TW", "none", target: longID)]
    }

    @Test func everyLanguageIdIsApprovedLoadedBackedUpImportedAndRemoved() throws {
        for object in Self.ids {
            let data = RecipeFixture.data(object), id = object["id"] as! String
            let f = ApprovalFixture()
            f.put("file.openorbital-recipe", data)
            try f.approvals.approve(data, from: .folder, fileName: "file.openorbital-recipe")
            #expect(f.approvals.read().recipes.map(\.id) == [id], "\(id) loads after approving")
            #expect(f.registry.userRecipes.map(\.id) == [id] && f.approvals.approvedRecipe(id)?.id == id, "\(id)")

            // A backup with it is read back, its switch and its approval request too.
            f.settings.recipesOff = [id]
            let hash = RecipeHash.sha256(data)
            let backup: [String: Any] = ["format": "openorbital.backup", "formatVersion": 1, "reason": "export", "created": "2026-12-16T10:00:00Z", "app": ["version": "0.2.0", "build": "1"], "formats": ["backup": 1, "recipe": 1, "layout": 1, "settings": 1],
                                         "settings": ["recipes.off": [id]], "recipes": [["id": id, "sha256": hash, "approved": "2026-12-16T10:00:00Z",
                                                                                         "text": String(decoding: data, as: UTF8.self)]]]
            let read = try Backup.read(RecipeFixture.data(backup))
            #expect(read.leftOut.isEmpty && read.backup.recipes.map(\.id) == [id] && read.backup.settings["recipes.off"] != nil, "\(id): \(read.leftOut)")

            try f.approvals.remove(id: id)
            #expect(f.registry.userRecipes.isEmpty && f.names(.approved).isEmpty && f.settings.recipesApproved.isEmpty, "\(id) is removed")
        }
    }

    /// No other kind takes a language file's id, in any case: the approved copies would be one file on the Mac's disk.
    @Test func noOtherKindTakesALanguageFilesId() {
        for id in ["lang.nl.core", "lang.pt-br.core", "lang.zh-hant.openorbital.claude"] {
            #expect(RecipeFixture.error { $0["id"] = id } == .reservedID(id), "\(id)")
        }
        #expect(RecipeFixture.error { $0["id"] = "lang.tools" } == nil && RecipeFixture.error { $0["id"] = "com.example.lang.nl.core" } == nil)
        for id in ["../x", "lang.pt-BR.core/x", "lang.PT-br.core", ".lang", "Lang.nl.core", "lang.nl." + String(repeating: "a", count: 65)] { #expect(!RecipeValidator.isRecipeID(id), "\(id)") }
    }

    // MARK: 4. Something to see

    @Test func aTextNobodyCanSeeIsRefused() throws {
        for blank in [" ", "\u{A0}", "\u{3000}", "\u{200C}", "\u{200D}", "\u{2800}", " \u{200D}\u{2800}\u{A0}"] {
            #expect(Self.error(Self.core(["menu.quit": blank]))?.code == "blank-text", "\(blank.unicodeScalars.map(\.value))")
            #expect(RecipeTranslationsTests.error(["nl": ["command.robotarm.grip.label": blank]])?.code == "blank-text")
            #expect(!RecipeTexts.usable(blank, limit: 40))
        }
        for text in ["·", "️1", "می\u{200C}خواهم", "⌘", "⠿"] { #expect(Self.error(Self.core(["menu.quit": text])) == nil && RecipeTexts.usable(text, limit: 40), "\(text)") }
    }

    /// An older recipe with a label of spaces still loads; its key shows the command's id.
    @Test func aBlankLabelOfAnExistingRecipeShowsItsId() throws {
        let recipe = try RecipeTranslationsTests.recipe { object in
            var commands = object["commands"] as! [[String: Any]]
            commands[1]["label"] = "\u{2800}"
            object["commands"] = commands
            object["translations"] = nil
        }
        let (registry, _) = Self.registry([recipe])
        #expect(RecipeModule.snapshot(of: registry, modules: []).keys["robotarm.grip"]?.face.label == "robotarm.grip")
        RecipeRegistry.$override.withValue(registry) { #expect(ActionText.short(.command("robotarm.grip")) == "robotarm.grip") }
    }

    // MARK: 6. Plural forms

    @Test func onlyAFormOfOneNumberLeavesOutTheCount() throws {
        let english: [String: LanguageRecipe.Entry] = ["settings.iconPicker.count": .plural([.one: "{count} icon", .other: "{count} icons"])]
        func check(_ tag: String, _ plural: String, _ forms: [String: String]) -> Bool {
            let language = try! Self.read(Self.core(tag, plural: plural, ["settings.iconPicker.count": forms])).language!
            return (try? RecipeValidator.checkLanguage(language, english: english)) != nil
        }
        #expect(check("nl", "one-other", ["one": "één icoon", "other": "{count} iconen"]))
        #expect(check("pl", "polish", ["one": "jedna", "few": "{count} b", "many": "{count} c", "other": "{count} d"]))
        #expect(!check("ru", "east-slavic", ["one": "одна", "few": "{count} b", "many": "{count} c", "other": "{count} d"]), "one is also 21")
        #expect(!check("fr", "french", ["one": "une icône", "many": "{count} b", "other": "{count} c"]), "one is also 0")
        #expect(!check("nl", "one-other", ["one": "één icoon", "other": "iconen"]))
        // The claim itself, number by number.
        for family in PluralFamily.allCases { for category in family.categories {
            let numbers = (0...300).filter { family.category($0) == category }
            #expect(family.meansOneNumber(category) == (numbers.count == 1), "\(family) \(category): \(numbers.prefix(4))")
        } }
    }

    @Test func thePluralFamilyFitsTheLanguage() throws {
        for (tag, family) in [("nl", "east-slavic"), ("ru", "one-other"), ("fr", "one-other"), ("pt-PT", "french"), ("pt-BR", "one-other"), ("zh-Hant", "one-other"), ("ar", "none")] {
            #expect(Self.error(Self.core(tag, plural: family, ["menu.quit": "x"]))?.code == "wrong-plural-family", "\(tag) \(family)")
        }
        for (tag, family) in [("pt", "french"), ("pt", "one-other"), ("pt-PT", "one-other"), ("sw", "one-other"), ("ar", "arabic")] {
            #expect(Self.error(Self.core(tag, plural: family, ["menu.quit": "x"])) == nil, "\(tag) \(family)")
        }
    }

    // MARK: 7 and 8. Old and new words; nothing cut

    @Test func anUpdateShowsTheOldAndTheNewWords() throws {
        let before = try Self.read(Self.core(["menu.quit": "Quitter", "menu.screen.title": "Écran"]))
        let after = try Self.read(Self.core(["menu.quit": "Effacer", "menu.lock.noApp": "Verrouiller"]))
        var context = ReviewContext(approved: { _ in before })
        context.appTexts = { ["menu.quit": .text("Quit Open Orbital"), "menu.screen.title": .text("Screen"), "menu.lock.noApp": .text("Lock")] }
        let lines = Self.sheet(RecipeReview.make(.recipe(after), source: Self.file, context: context))
        #expect(lines.contains { $0.contains("Shows “Effacer” instead of “Quit Open Orbital”; before this update “Quitter”") }, "\(lines)")
        #expect(lines.contains { $0.contains("Shows “Verrouiller” instead of “Lock”") } && lines.contains { $0.contains("Shows “Screen” again instead of “Écran”") })
    }

    /// Every text a file holds can be read whole on its sheet, before and after a language switch.
    @Test func everyTextCanBeReadInFull() throws {
        let long = String(repeating: "lang ", count: 180) + "einde"
        var texts: [String: Any] = Dictionary(uniqueKeysWithValues: (0..<60).map { ("menu.item.n\($0)", "\($0) " + long) })
        texts["settings.iconPicker.count"] = ["one": "un " + long, "many": "{count} m " + long, "other": "{count} o " + long]
        let core = Self.sheet(RecipeReview.make(.recipe(try Self.read(Self.core(texts))), source: Self.file)).joined(separator: "\n")
        for i in 0..<60 { #expect(core.contains("“\(i) " + long + "”")) }
        for form in ["un ", "{count} m ", "{count} o "] { #expect(core.contains("“" + form + long + "”")) }

        // A recipe's own translations, for a language the user does not read yet: 120 characters, not 40.
        let detail = String(repeating: "d", count: 119) + "!"
        let recipe = try RecipeTranslationsTests.recipe(["nl": ["detail": detail], "de": ["detail": detail, "command.robotarm.stop.label": "Halt"]])
        for language in ["en", "nl"] {
            let review = RecipeTranslationsTests.sheet(recipe, language: language)
            #expect(review.filter { $0.contains("“" + detail + "”") }.count >= 2, "both languages, whole, read in \(language)")
            #expect(review.contains { $0.contains("Shows “Halt” instead of “Stop”") })
        }
    }

    /// The whole list is closed at first, so the sheet stays short; it says how many texts it holds.
    @Test func aLongListOpensOnRequest() throws {
        let texts = Dictionary(uniqueKeysWithValues: (0..<700).map { ("menu.item.n\($0)", "Texte \($0)") })
        let review = RecipeReview.make(.recipe(try Self.read(Self.core(texts))), source: Self.file)
        let fields = review.regions.flatMap { if case .facts(let facts) = $0 { facts.fields } else { [ReviewField]() } }
        let field = try #require(fields.first { $0.label == .addsTexts })
        #expect(field.lines.count <= 3 && field.more?.lines.count == 700 && field.more?.title == ReviewPhrase(.addsAllTexts, ["count": .count(700)]))
    }
}
