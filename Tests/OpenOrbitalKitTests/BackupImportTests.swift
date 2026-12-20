import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// Step B11: the import sheet's content as data, automatic backups, and the calls the screens make (docs/history/DESIGN-stage-B.md
/// 6.5–6.7; frames I01–I03). Scratch defaults suites and temporary folders only: the real preferences and Application
/// Support are never touched.
struct BackupImportTests {
    typealias B = BackupTests

    // MARK: Helpers

    /// A temporary Application Support folder.
    static func folders() throws -> AppFolders {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oo-b11-\(UUID().uuidString)", isDirectory: true)
        return try AppFolders(root: root)
    }

    static let utc = TimeZone(identifier: "UTC")!

    /// A clock that moves one minute a call, so every automatic backup gets its own name; `shift` sets it forward or back.
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var now = B.when
        func next() -> Date { lock.lock(); defer { lock.unlock() }; now = now.addingTimeInterval(60); return now }
        func shift(_ seconds: TimeInterval) { lock.lock(); now = now.addingTimeInterval(seconds); lock.unlock() }
    }

    final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(_ value: T) { self.value = value }
        func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
        func set(_ change: (inout T) -> Void) { lock.lock(); change(&value); lock.unlock() }
    }

    /// A controller over a scratch suite and a temporary folder; `notices` records, for each settings-changed notice,
    /// whether it came off the main thread on the work queue; `handed` the recipes sent to the review sheet, and the cancel
    /// says that every one of them was still unanswered.
    static func controller(_ defaults: UserDefaults, _ domain: String, folders: AppFolders, clock: Clock = Clock(),
                           notices: Box<[Bool]> = Box([]), handed: Box<[String]> = Box([])) -> BackupController {
        BackupController(.init(defaults: defaults, domain: domain, folders: folders, appVersion: "0.3.0", appBuild: "7",
                               timeZone: utc, now: { clock.next() }, context: { ReviewSamples.context() },
                               notifySettingsChanged: { notices.set { $0.append(!Thread.isMainThread && BackupController.isOnWorkQueue) } },
                               handOffRecipes: { recipes, _ in
                                   handed.set { $0 += recipes.map(\.recipe.id) }
                                   return { recipes.count }
                               }))
    }

    /// A scratch suite and a temporary folder, removed after `body`.
    static func withScratch(_ body: (UserDefaults, String, AppFolders) async throws -> Void) async throws {
        let (defaults, name) = B.scratch()
        let folders = try Self.folders()
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folders.root) }
        try await body(defaults, name, folders)
    }

    /// Opens and imports `data` with these groups (nil: all); the done sheet.
    static func importing(_ service: BackupController, _ data: Data, _ groups: Set<BackupPlan.Group>? = nil) async throws -> ImportDone {
        guard case .review(let backup) = await service.openBackup(data, fileName: "b.openorbital-backup") else { throw CocoaError(.fileReadCorruptFile) }
        let result = await service.importBackup(backup, choosing: groups ?? Set(backup.plan.presentGroups))
        guard case .imported(let done) = result else { Issue.record("\(result)"); throw CocoaError(.fileWriteUnknown) }
        return done
    }

    static func same(_ a: [String: Any], _ b: [String: Any]) -> Bool { NSDictionary(dictionary: a).isEqual(to: b) }

    /// The sheet as text lines, through the review sheet's renderer and the keys table.
    static func lines(_ review: ImportReview) -> [String] {
        let r = ReviewText.Renderer(lookup: KeysTable.text)
        var out = [r.key(review.title)] + review.headerLines.map(r.line)
        out.append("## " + r.key(review.groupsHeader))
        for row in review.groups {
            out.append("[\(row.chosen ? "x" : " ")] " + r.value(row.label) + " — " + r.phrase(row.detail) + " — " + r.key(row.effect.key))
        }
        if let danger = review.danger { out += group(danger, r) }
        if let header = review.attentionHeader { out.append("## " + r.phrase(header)) }
        for part in review.parts { out += group(part, r) }
        if let ask = review.askLater { out.append(r.phrase(ask)) }
        if let header = review.leftOut.header { out.append("## " + r.phrase(header)) }
        for row in review.leftOut.rows { out.append("(i) " + r.phrase(row.title)) }
        return out
    }

    static func group(_ group: ReviewGroup, _ r: ReviewText.Renderer) -> [String] {
        var out = group.header.map { ["# " + r.phrase($0)] } ?? []
        for row in group.rows {
            out.append((row.mark == .risky ? "[!!] " : row.mark == .warning ? "[!] " : "") + r.phrase(row.title))
            out += row.details.map { "    " + r.line($0) }
        }
        return out
    }

    /// Every value of the sheet, phrases opened.
    static func values(_ review: ImportReview) -> [ReviewValue] {
        var out: [ReviewValue] = []
        func phrase(_ p: ReviewPhrase) { p.arguments.keys.sorted().forEach { value(p.arguments[$0]!) } }
        func value(_ v: ReviewValue) {
            out.append(v)
            switch v {
            case .phrase(let p): phrase(p)
            case .list(let list, _): list.forEach(value)
            default: break
            }
        }
        review.headerLines.flatMap { $0 }.forEach(value)
        for row in review.groups { value(row.label); phrase(row.detail); row.recipes.forEach { value(.file($0.name)) } }
        for group in review.pointGroups {
            group.header.map(phrase)
            for row in group.rows { phrase(row.title); row.details.flatMap { $0 }.forEach(value) }
        }
        review.askLater.map(phrase)
        review.leftOut.rows.forEach { phrase($0.title) }
        [review.origin.fileName, review.origin.appVersion, review.origin.appBuild].compactMap { $0 }.forEach { value(.file($0)) }
        return out
    }

    static func review(_ data: Data, fileName: String? = "Open Orbital 2026-12-13.openorbital-backup", current: [String: Any] = [:],
                       chosen: Set<BackupPlan.Group>? = nil) throws -> ImportReview {
        guard case .success(let backup) = BackupImport.read(data, fileName: fileName, current: current, approved: [:]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return backup.review(choosing: chosen, context: ReviewSamples.context())
    }

    // MARK: The model

    @Test func theExampleBackupGivesTheSheetForEveryChoiceOfGroups() throws {
        guard case .success(let backup) = BackupImport.read(B.example, fileName: "x.openorbital-backup", current: [:], approved: [:]) else {
            Issue.record("refused"); return
        }
        let all = backup.review(context: ReviewSamples.context())
        let text = Self.lines(all)
        #expect(text[0] == "Import this backup?")
        #expect(text[1] == "Made on 2026-12-13 by Open Orbital “0.2.0”.")
        #expect(text.contains("File: x.openorbital-backup"))
        #expect(text.contains("[x] General settings — Mode, scrolling, bridge speed, recipes that are off — Replaces yours"))
        #expect(text.contains("[x] SpaceMouse Enterprise — 2 app screens, side keys, focus, special actions — Replaces yours"), "\(text)")
        #expect(text.contains("[x] Blocks you built — 1 block — Added to yours"))
        #expect(text.contains("[x] Recipes — 2: “CAD Icons”, “Robot Arm” — Added to yours"), "\(text)")
        #expect(text.contains("[!] Your keys in this backup open a web page on example.com") && text.contains("    Key 4 on the Robot Arm screen"))
        #expect(text.contains("[!] Changes what claude.copy sends to Claude: ⇧⌘C"))
        #expect(text.contains("After the import, each of these asks for your approval: “CAD Icons”, “Robot Arm”"))
        #expect(text.contains("[x] Claude shortcuts — 1 changed shortcut — Replaces yours"))
        #expect(all.buttons.buttons.map(\.key) == [.cancel, .importButtonImport] && all.keyboard.escape == .cancel)

        let present = backup.plan.presentGroups
        #expect(present.count == 8, "\(present)")
        let withPoints: Set<BackupPlan.Group> = [.device("cadMouseProWireless"), .device("spaceMouseEnterprise")]
        // Every subset of the groups: the plan, the rows, the points and the buttons follow the ticks, nothing else.
        for mask in 0..<(1 << present.count) {
            let chosen = Set(present.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
            let review = backup.review(choosing: chosen, context: ReviewSamples.context())
            let plan = backup.plan(choosing: chosen)
            #expect(Set(plan.groups.filter(\.chosen).map(\.group)) == chosen)
            for row in review.groups {
                #expect(row.chosen == row.groups.contains(where: chosen.contains))
                if !row.chosen { #expect(row.effect == .keeps) }
            }
            // Points appear only for chosen subjects.
            let deviceRows = review.pointGroups.flatMap(\.rows).count
            if chosen.isEmpty { #expect(deviceRows == 0 && !review.canImport && review.buttons.defaultButton == nil) }
            if !chosen.contains(.shortcuts) { #expect(!review.parts.contains { $0.header?.key == .importPartShortcuts }) }
            #expect(review.parts.filter { $0.header?.key == .importPartDevice }.count == chosen.intersection(withPoints).count)
            #expect(review.parts.contains { $0.header?.key == .importPartBlocks } == chosen.contains(.blocks))
            #expect(review.needsAttention == (review.buttons.defaultButton == nil) || !review.canImport)
            // What is left out never depends on the ticks.
            #expect(review.leftOut == all.leftOut)
        }
    }

    @Test func aRedChainAcrossAPinnedBlockAndASpecialPairIsOneRedRowUnderItsDevice() throws {
        let terminal = "com.apple.Terminal"
        let data = B.file([
            "layout.spaceMouseEnterprise._pinned": [["kind": "action", "keys": [12], "actions": ["12": "key:cmd+v@\(terminal)"],
                                                     "labels": ["12": "Paste"]]],
            "special.spaceMouseEnterprise.pair.shift.lock": "key:return@\(terminal)",
            "mode": "own",
        ])
        let review = try Self.review(data)
        let danger = try #require(review.danger)
        #expect(danger.rows.count == 1 && danger.rows[0].mark == .risky && danger.rows[0].kind == .pasteAndRun)
        let text = Self.lines(review)
        #expect(text.contains("Danger: these keys can run commands") || text.contains("# Danger: these keys can run commands"))
        #expect(text.contains("    On the SpaceMouse Enterprise screens in this backup."), "\(text)")
        #expect(text.contains { $0.contains("Pinned block, key 12") } && text.contains { $0.contains("Keys") && $0.contains("then") }, "\(text)")
        // The wait and no default button; Escape is Cancel.
        #expect(review.buttons.confirmDelay == 2 && review.buttons.defaultButton == nil && review.keyboard.returnKey == nil)
        #expect(review.keyboard.escape == .cancel)
        // Unticking the device takes the red row away; General alone has nothing that needs attention.
        let general = try Self.review(data, chosen: [.general])
        #expect(general.danger == nil && general.buttons.confirmDelay == 1 && general.buttons.defaultButton == .confirm)
    }

    @Test func whatIsLeftOutIsCountedByReason() throws {
        let newer = B.robotArmText.replacingOccurrences(of: "\"formatVersion\": 1", with: "\"formatVersion\": 3")
            .replacingOccurrences(of: "Robot Arm", with: "Lab Tools")
        let data = B.file(["mode": "own", "future.setting": 1, "another.one": "x", "status.connectedDevices": ["x"], "bridgeSpeed": "fast"],
                          recipes: [B.recipeEntry(newer, id: B.robotID)]) { $0["files"] = ["other.json": "{}", "shortcuts.json": "not json"] }
        let review = try Self.review(data)
        let counts = review.leftOut.counts
        #expect(counts[.unknownSetting] == 2 && counts[.notBackedUp] == 1 && counts[.wrongType] == 1 && counts[.newerRecipe] == 1)
        #expect(counts[.unknownFile] == 1 && counts[.badFile] == 1)
        let text = Self.lines(review)
        #expect(text.contains("## Left out (6)"), "\(text)")
        #expect(text.contains("(i) Recipe “Lab Tools”: This recipe was written for a newer Open Orbital (format 3)."), "\(text)")
        #expect(text.contains("(i) 2 settings this version does not know"))
        #expect(text.contains("(i) 1 setting that is never imported") && text.contains("(i) 1 setting Open Orbital can't read"))
        #expect(text.contains("(i) 1 file this version does not know") && text.contains("(i) The Claude shortcuts: Open Orbital can't read them"))
        #expect(review.leftOut.note == .importLeftOutNever)
    }

    @Test func aHostileBackupEndsUpOnlyInFileText() throws {
        let posing = ["Import this backup", "Replaces yours", "Cancel"]
        let recipe = B.robotArmText.replacingOccurrences(of: "\"Robot Arm\"", with: "\"Replaces yours\"")
        let data = B.file(["layout.spaceMouseEnterprise.com.example.app": B.layout("com.example.app", app: "com.example.app", blocks: [
            ["kind": "action", "keys": [1], "actions": ["1": "open:https://example.com/a"], "labels": ["1": "Cancel"]]])],
                          recipes: [B.recipeEntry(recipe, id: B.robotID)]) { $0["app"] = ["version": "Cancel", "build": "Import this backup"] }
        let review = try Self.review(data, fileName: "Import this backup.openorbital-backup")
        let values = Self.values(review)
        // Every hostile text is in file text, and nowhere else.
        let fileTexts = values.compactMap { if case .file(let text) = $0 { text.display } else { nil } }
        for text in posing { #expect(fileTexts.contains { $0.contains(text) }, "\(text) not as file text") }
        for value in values {
            switch value {
            case .system(let text): for hostile in posing { #expect(!text.display.contains(hostile)) }
            case .app(let app): for hostile in posing { #expect(app.name?.display.contains(hostile) != true) }
            default: break
            }
        }
        // Each header line starts with app text; the origin's fields are file text by type.
        for line in review.headerLines { if case .phrase = line.first {} else { Issue.record("a header line starts with \(String(describing: line.first))") } }
        #expect(review.origin.appVersion.form == .quoted && review.origin.fileName?.form == .monospaced)
        // A recipe's name in its tick.
        #expect(review.groups.flatMap(\.recipes).map(\.name.display) == ["“Replaces yours”"])
    }

    // MARK: Automatic backups

    @Test func namesAreRecognisedStrictly() {
        #expect(AutomaticBackups.fileName(created: B.when, reason: .beforeImport, timeZone: Self.utc) == "2026-12-13 14.05.22 before import.openorbital-backup")
        #expect(AutomaticBackups.fileName(created: B.when, reason: .export, timeZone: Self.utc) == nil)
        #expect(AutomaticBackups.reason(ofName: "2026-12-13 14.05.22 before update.openorbital-backup") == .beforeUpdate)
        #expect(AutomaticBackups.undoName("2026-12-13 14.05.22 before import.openorbital-backup") == "2026-12-13 14.05.22 before import.openorbital-undo")
        for name in ["2026-12-13 14.05.22 before import.openorbital-backup.txt", "x2026-12-13 14.05.22 before import.openorbital-backup",
                     "2026-12-13 14:05:22 before import.openorbital-backup", "2026-12-13 14.05.22 before export.openorbital-backup",
                     "２026-12-13 14.05.22 before import.openorbital-backup", "Open Orbital 2026-12-13.openorbital-backup"] {
            #expect(AutomaticBackups.reason(ofName: name) == nil, "\(name)")
        }
    }

    @Test func onlyRecordedFilesAreTheAppsOwnAndTenAreKept() async throws {
        try await Self.withScratch { defaults, _, folders in
            let backups = AutomaticBackups(folders: folders, own: OwnBackups(defaults: defaults), timeZone: Self.utc)
            // Planted: a real backup under our name pattern but not recorded, a non-backup under our name, a user's export.
            try folders.make(.backups)
            let planted = "2000-01-01 00.00.00 before import.openorbital-backup"
            let plantedBytes = Backup(created: B.when, reason: .beforeImport, appVersion: "1", appBuild: "1").encoded()
            try plantedBytes.write(to: folders.backups.appendingPathComponent(planted))
            let junk = "2000-01-01 00.00.01 before remove.openorbital-backup"
            try Data("not a backup".utf8).write(to: folders.backups.appendingPathComponent(junk))
            let user = "My export.openorbital-backup"
            try B.make(["mode": "own"]).encoded().write(to: folders.backups.appendingPathComponent(user))

            var names: [String] = []
            for minute in 0..<10 {
                let backup = Backup(created: B.when.addingTimeInterval(Double(minute) * 60), reason: .beforeImport, appVersion: "0.3.0", appBuild: "7")
                names.append(try backups.write(backup).name)
            }
            #expect(backups.list().map(\.name) == names.reversed())
            let eleventh = try backups.write(Backup(created: B.when.addingTimeInterval(3600), reason: .beforeUpdate, appVersion: "0.3.0", appBuild: "7"))
            let listed = backups.list()
            #expect(listed.count == 10 && listed.first?.name == eleventh.name && listed.first?.sequence == 11)
            #expect(!listed.map(\.name).contains(names[0]) && listed.map(\.name).contains(names[1]))
            let left = Set(try FileManager.default.contentsOfDirectory(atPath: folders.backups.path))
            #expect(!left.contains(names[0]))
            #expect(left.contains(planted) && left.contains(junk) && left.contains(user), "\(left)")
            #expect(Set(listed.map(\.name)).isDisjoint(with: [planted, junk, user]))
            // A planted file is never opened in restore form, and a recorded file whose bytes changed is no longer ours.
            #expect(throws: AutomaticBackups.Failure.notOneOfOurs(planted)) { try backups.checked(planted) }
            try Data("changed".utf8).write(to: folders.backups.appendingPathComponent(names[5]))
            #expect(!backups.list().map(\.name).contains(names[5]))
            #expect(throws: AutomaticBackups.Failure.notOneOfOurs(names[5])) { try backups.checked(names[5]) }
            // A recorded file that is gone leaves the record.
            try FileManager.default.removeItem(at: folders.backups.appendingPathComponent(names[6]))
            _ = backups.list()
            #expect(OwnBackups(defaults: defaults).records[names[6]] == nil)
        }
    }

    @Test func aPlantedBackupIsRefusedForRestore() async throws {
        try await Self.withScratch { defaults, name, folders in
            try folders.make(.backups)
            let planted = "2000-01-01 00.00.00 before import.openorbital-backup"
            let bytes = B.make(["mode": "own"]).encoded()
            try bytes.write(to: folders.backups.appendingPathComponent(planted))
            let service = Self.controller(defaults, name, folders: folders)
            #expect(await service.automaticBackups().isEmpty)
            let fake = AutomaticBackups.Entry(name: planted, created: B.when, reason: .beforeImport, size: bytes.count, sequence: 99, canUndo: true)
            guard case .refused = await service.openAutomaticBackup(fake) else { Issue.record("opened a planted file"); return }
            guard case .notStarted(let phrase, _) = await service.undoImport(ImportDone.undoing(fake)!) else { Issue.record("undid"); return }
            #expect(phrase.key == .importErrorUndoGone)
        }
    }

    @Test func twoBackupsInOneSecondGetTwoNames() async throws {
        try await Self.withScratch { defaults, _, folders in
            let backups = AutomaticBackups(folders: folders, own: OwnBackups(defaults: defaults), timeZone: Self.utc)
            let one = try backups.write(Backup(created: B.when, reason: .beforeImport, appVersion: "1", appBuild: "1"))
            let two = try backups.write(Backup(created: B.when, reason: .beforeImport, appVersion: "1", appBuild: "1"))
            #expect(one.name != two.name && backups.list().count == 2)
        }
    }

    /// Reviewer's T2: ten written with the clock a year ahead, the clock set back, an import: the new file survives and
    /// its undo works.
    @Test func aClockPutBackNeverPrunesTheNewestBackup() async throws {
        try await Self.withScratch { defaults, name, folders in
            defaults.set("official", forKey: "mode")
            let clock = Clock()
            let service = Self.controller(defaults, name, folders: folders, clock: clock)
            clock.shift(365 * 86_400)
            for _ in 0..<10 { try service.backupNow(.beforeUpdate) }
            clock.shift(-365 * 86_400)
            let done = try await Self.importing(service, B.file(["mode": "own"]), [.general])
            let undo = try #require(done.undo)
            let list = await service.automaticBackups()
            #expect(list.count == 10 && list.first?.name == undo.name)
            guard case .undone = await service.undoImport(done) else { Issue.record("not undone"); return }
            #expect(defaults.string(forKey: "mode") == "official")
        }
    }

    // MARK: The service

    @Test func anImportOfOneGroupLeavesEveryOtherKeyByteIdentical() async throws {
        try await Self.withScratch { defaults, name, folders in
            let (current, _) = try B.twoDevices()
            defaults.setPersistentDomain(current, forName: name)
            try folders.make(.backups)
            try SafeFolder.write(Data("{\"claude.copy\": \"cmd+c\"}".utf8), to: folders.root, name: "shortcuts.json")
            let service = Self.controller(defaults, name, folders: folders)
            let before = B.domain(name)
            let done = try await Self.importing(service, B.example, [.device("cadMouseProWireless")])
            #expect(done.undo?.canUndo == true && done.undoButton == .importButtonUndo && done.doneButton == .done)
            let after = B.domain(name)
            for key in Set(before.keys).union(after.keys) where !key.hasPrefix("device.cadMouseProWireless.") && key != OwnBackups.key {
                #expect((before[key] as AnyObject?)?.isEqual(after[key]) ?? (after[key] == nil), "\(key) changed")
            }
            #expect(after["device.cadMouseProWireless.speed"] as? Double == 1.2)
            #expect(try String(contentsOf: folders.root.appendingPathComponent("shortcuts.json"), encoding: .utf8) == "{\"claude.copy\": \"cmd+c\"}")
        }
    }

    @Test func theAutomaticBackupIsWrittenBeforeAnythingChangesAndNoBackupMeansNoImport() async throws {
        try await Self.withScratch { defaults, name, folders in
            defaults.set("official", forKey: "mode")
            let notices = Box<[Bool]>([])
            let service = Self.controller(defaults, name, folders: folders, notices: notices)
            let done = try await Self.importing(service, B.file(["mode": "own"]), [.general])
            let entry = try #require(done.undo)
            #expect(defaults.string(forKey: "mode") == "own")
            let saved = try service.automatic.checked(entry.name).checked
            #expect(saved.backup.settings["mode"] == .string("official") && saved.backup.reason == .beforeImport)
            #expect(notices.get() == [true])
            #expect(saved.backup.settings[OwnBackups.key] == nil)                 // never in a backup
        }
        // Backups/ can't be written (a file in its place): nothing is imported, and the sentence says why.
        try await Self.withScratch { defaults, name, folders in
            defaults.set("official", forKey: "mode")
            try FileManager.default.createDirectory(at: folders.root, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folders.backups)
            let quiet = Box<[Bool]>([])
            let service = Self.controller(defaults, name, folders: folders, notices: quiet)
            guard case .review(let backup) = await service.openBackup(B.file(["mode": "own"]), fileName: nil) else { Issue.record("refused"); return }
            let result = await service.importBackup(backup, choosing: [.general])
            guard case .notStarted(let phrase, let reason) = result else { Issue.record("\(result)"); return }
            #expect(phrase.key == .importErrorNoBackup && reason != nil)
            #expect(ReviewText.Renderer(lookup: KeysTable.text).phrase(phrase) == "Open Orbital could not make a backup first, so nothing was imported.")
            #expect(defaults.string(forKey: "mode") == "official" && quiet.get().isEmpty)
        }
    }

    @Test func undoPutsBackWhatTheImportWroteAndNothingElse() async throws {
        try await Self.withScratch { defaults, name, folders in
            defaults.setPersistentDomain(["mode": "official", "device.spaceMouseEnterprise.key.esc": "cmd+z", "ui.enterpriseTab": "keys",
                                          "layout.migrated": 1], forName: name)
            let handed = Box<[String]>([])
            let service = Self.controller(defaults, name, folders: folders, handed: handed)
            let before = B.domain(name)
            let done = try await Self.importing(service, B.example)
            let imported = B.domain(name)
            #expect(imported["focus.spaceMouseEnterprise.lock"] != nil && imported["device.cadMouseProWireless.speed"] != nil)
            #expect(FileManager.default.fileExists(atPath: folders.root.appendingPathComponent("shortcuts.json").path))
            #expect(handed.get() == ["com.example.cad-icons", B.robotID])      // to the review sheet, not approved
            #expect(AppSettings(defaults: defaults).recipesApproved.isEmpty)
            #expect(done.recipesStay != nil)

            // The user changes one key the import wrote, and one it did not.
            defaults.set("weekly", forKey: "usageWindow")                          // the import wrote it ("weekly" → "fiveHour")
            defaults.set("fiveHour", forKey: "usageWindow")
            defaults.set(true, forKey: "device.spaceMouseEnterprise.key.enter.custom")   // not a stored key: untouched anyway
            defaults.set(["thumbBack"], forKey: "device.cadMouseProWireless.excludedApps") // the import wrote it
            defaults.set(3.0, forKey: "device.cadMouseProWireless.momentumLength")  // not written by the import
            let undone = await service.undoImport(done)
            guard case .undone(let result) = undone else { Issue.record("\(undone)"); return }
            let after = B.domain(name)
            // Every key the import wrote is as before (absent again where it was absent); the rest stays.
            for key in Set(imported.keys).union(before.keys) where key != OwnBackups.key && key != "usageWindow"
                && !key.hasPrefix("device.cadMouseProWireless.excludedApps") {
                #expect((before[key] as AnyObject?)?.isEqual(after[key]) ?? (after[key] == nil), "\(key)")
            }
            #expect(after["usageWindow"] == nil && after["device.cadMouseProWireless.excludedApps"] == nil)
            #expect(after["device.cadMouseProWireless.momentumLength"] as? Double == 3.0)
            #expect(after["device.spaceMouseEnterprise.key.enter.custom"] as? Bool == true)
            #expect(!FileManager.default.fileExists(atPath: folders.root.appendingPathComponent("shortcuts.json").path))
            #expect(result.changedSince?.arguments["count"] == .count(2) && result.shortcuts != nil)
            #expect(result.cancelledRecipes?.arguments["count"] == .count(2))
            let text = ReviewText.Renderer(lookup: KeysTable.text)
            #expect(text.phrase(result.kept) == "Every other setting stays as it is. Recipes you approved after the import stay.")
            // Once only: the undo record is gone.
            guard case .notStarted(let phrase, _) = await service.undoImport(done) else { Issue.record("undone twice"); return }
            #expect(phrase.key == .importErrorUndoGone)
        }
    }

    @Test func undoWorksAfterARestart() async throws {
        try await Self.withScratch { defaults, name, folders in
            defaults.set("official", forKey: "mode")
            let first = Self.controller(defaults, name, folders: folders)
            _ = try await Self.importing(first, B.file(["mode": "own"]), [.general])
            // A new controller (a restart): the list knows the undo, the done sheet is made from it.
            let second = Self.controller(defaults, name, folders: folders)
            let entry = try #require(await second.automaticBackups().first)
            #expect(entry.canUndo && entry.reason == .beforeImport)
            let done = try #require(ImportDone.undoing(entry))
            guard case .undone = await second.undoImport(done) else { Issue.record("not undone"); return }
            #expect(defaults.string(forKey: "mode") == "official")
            // A backup without an undo record offers none.
            let plain = try second.backupNow(.beforeRemove)
            #expect(!plain.canUndo && ImportDone.undoing(plain) == nil)
            let review = try Self.review(B.file(["mode": "own"]))
            #expect(ImportDone.make(review, undo: plain, recipesWaiting: 0).undoButton == nil)
        }
    }

    /// Reviewer's T3: stored values the export's checks refuse are never lost by an import and its undo.
    @Test func valuesTheChecksRefuseSurviveImportAndUndoByteForByte() async throws {
        try await Self.withScratch { defaults, name, folders in
            defaults.set(9.0, forKey: "bridgeSpeed")
            defaults.set("futureMode", forKey: "mode")
            defaults.set(false, forKey: "scrollInverted")
            let service = Self.controller(defaults, name, folders: folders)
            let done = try await Self.importing(service, B.file(["scrollInverted": true]), [.general])
            #expect(defaults.bool(forKey: "scrollInverted"))
            guard case .undone = await service.undoImport(done) else { Issue.record("not undone"); return }
            let after = B.domain(name)
            #expect((after["bridgeSpeed"] as? NSNumber) == NSNumber(value: 9.0) && after["mode"] as? String == "futureMode")
            #expect(after["scrollInverted"] as? Bool == false)
        }
    }

    @Test func aRestoreReplacesWhatTheBackupHasAndKeepsTheRest() async throws {
        try await Self.withScratch { defaults, name, folders in
            B.everySetting(in: defaults)
            let service = Self.controller(defaults, name, folders: folders)
            let saved = B.domain(name)
            let entry = try service.backupNow(.beforeRemove)
            // Changes after the backup: a value it has, a key and a device it lacks, the blocks, the recipes that are off.
            defaults.set("official", forKey: "mode")
            defaults.set(true, forKey: "device.cadMouseProWireless.reverse")
            defaults.set(["cap"], forKey: "focus.spaceMouseWireless.lock")
            defaults.set(["x.y"], forKey: AppSettings.recipesOffKey)

            let list = await service.automaticBackups()
            #expect(list.map(\.name) == [entry.name] && list[0].reason == .beforeRemove)
            guard case .review(let restore) = await service.openAutomaticBackup(list[0]) else { Issue.record("refused"); return }
            let review = restore.review(context: ReviewSamples.context())
            #expect(review.title == .restoreTitle && review.groups.allSatisfy(\.chosen))
            #expect(review.groups.allSatisfy { $0.effect == .replaces || $0.effect == .adds })
            guard case .imported(let done) = await service.importBackup(restore, choosing: Set(restore.plan.presentGroups)) else {
                Issue.record("not restored"); return
            }
            let after = B.domain(name)
            #expect(after["mode"] as? String == saved["mode"] as? String)
            #expect((after[AppSettings.recipesOffKey] as AnyObject).isEqual(saved[AppSettings.recipesOffKey]))   // from our own file
            #expect((after["device.cadMouseProWireless.reverse"] as AnyObject).isEqual(saved["device.cadMouseProWireless.reverse"]))   // the backup has it
            #expect(after["focus.spaceMouseWireless.lock"] as? [String] == ["cap"])
            #expect(done.undoButton == .importButtonUndo)
            #expect(await service.automaticBackups().count == 2)
        }
    }

    /// Reviewer's T8: a backup whose settings format is newer is refused for restore and for undo; nothing is removed.
    @Test func aNewerSettingsFormatIsRefusedForRestoreAndUndo() async throws {
        try await Self.withScratch { defaults, name, folders in
            defaults.set("official", forKey: "mode")
            defaults.set(true, forKey: "navBridge")
            let service = Self.controller(defaults, name, folders: folders)
            let newer = Backup(created: B.when, reason: .beforeImport, appVersion: "9.0", appBuild: "1",
                               formats: .init(backup: 1, recipe: 1, layout: 1, settings: SettingsFormat.current + 1), settings: ["mode": .string("own")])
            let entry = try service.automatic.write(newer, undo: ImportUndoRecord(settingsFormat: SettingsFormat.current + 1,
                                                                                  keys: ["navBridge": .init(before: nil, after: true)]).encoded())
            let before = B.domain(name)
            guard case .refused(let refusal) = await service.openAutomaticBackup(entry) else { Issue.record("opened"); return }
            #expect(refusal.code == "newer-settings")
            guard case .notStarted(let phrase, _) = await service.undoImport(ImportDone.undoing(entry)!) else { Issue.record("undone"); return }
            #expect(phrase.key == .importRefusedNewerSettings)
            #expect(Self.same(B.domain(name), before))
        }
    }

    @Test func aStaleImportPutsTheShortcutsFileBack() async throws {
        try await Self.withScratch { defaults, name, folders in
            defaults.set("official", forKey: "mode")
            try folders.make(.backups)
            try SafeFolder.write(Data("{}".utf8), to: folders.root, name: "shortcuts.json")
            let service = Self.controller(defaults, name, folders: folders)
            guard case .review(let backup) = await service.openBackup(B.example, fileName: nil) else { Issue.record("refused"); return }
            defaults.set("weekly", forKey: "usageWindow")                          // changed after the sheet opened
            let result = await service.importBackup(backup, choosing: [.general, .shortcuts])
            guard case .notStarted(let phrase, _) = result else { Issue.record("\(result)"); return }
            #expect(phrase.key == .importErrorStale && defaults.string(forKey: "mode") == "official")
            #expect(try String(contentsOf: folders.root.appendingPathComponent("shortcuts.json"), encoding: .utf8) == "{}")
            #expect(await service.automaticBackups().allSatisfy { !$0.canUndo })
        }
    }

    @Test func nothingRunsOnTheMainThread() async throws {
        let (defaults, name) = B.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let folders = try Self.folders()
        defer { try? FileManager.default.removeItem(at: folders.root) }
        let notices = Box<[Bool]>([])
        let service = Self.controller(defaults, name, folders: folders, notices: notices)
        try await MainActor.run {
            #expect(Thread.isMainThread && !BackupController.isOnWorkQueue)
            _ = try #require(Optional(service))
        }
        let task = Task { @MainActor () -> BackupImportResult in
            guard case .review(let backup) = await service.openBackup(B.file(["mode": "own"]), fileName: nil) else { return .failed(ReviewPhrase(.cancel)) }
            return await service.importBackup(backup, choosing: [.general])
        }
        guard case .imported = await task.value else { Issue.record("not imported"); return }
        #expect(notices.get() == [true])
        // Export, from the main actor too.
        let url = folders.root.appendingPathComponent("Open Orbital 2026-12-13.openorbital-backup")
        let exported = await Task { @MainActor in await service.exportEverything(to: url) }.value
        guard case .written(let bytes, _) = exported else { Issue.record("\(exported)"); return }
        #expect(try Data(contentsOf: url).count == bytes)
        #expect(try Backup.read(Data(contentsOf: url)).backup.settings["mode"] == .string("own"))
    }

    @Test func anExportHoldsTheAddedRecipesAndTheShortcuts() async throws {
        let (defaults, name) = B.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let folders = try Self.folders()
        defer { try? FileManager.default.removeItem(at: folders.root) }
        let approvals = RecipeApprovals(folders: folders, settings: AppSettings(defaults: defaults))
        try approvals.approve(Data(B.robotArmText.utf8), from: .file)
        try SafeFolder.write(Data("{\"claude.copy\": \"cmd+shift+c\"}".utf8), to: folders.root, name: "shortcuts.json")
        let service = Self.controller(defaults, name, folders: folders)
        let url = folders.root.appendingPathComponent("out.openorbital-backup")
        guard case .written = await service.exportEverything(to: url) else { Issue.record("not written"); return }
        let checked = try Backup.read(Data(contentsOf: url))
        #expect(checked.backup.recipes.map(\.id) == [B.robotID] && checked.backup.recipes[0].text == B.robotArmText)
        #expect(checked.backup.shortcuts != nil && checked.backup.settings[AppSettings.recipesApprovedKey] == nil)
        #expect(checked.backup.reason == .export && checked.backup.appVersion == "0.3.0")
    }

    @Test func aRefusedFileGivesItsSentence() async throws {
        let (defaults, name) = B.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let folders = try Self.folders()
        let service = Self.controller(defaults, name, folders: folders)
        guard case .refused(let refusal) = await service.openBackup(B.file([:]) { $0["formatVersion"] = 2 }, fileName: nil) else {
            Issue.record("not refused"); return
        }
        #expect(refusal.code == "newer-version")
        #expect(ReviewText.Renderer(lookup: KeysTable.text).phrase(refusal.phrase)
                == "This backup was made by a newer Open Orbital (backup format 2). Update Open Orbital to import it.")
    }

    // MARK: The older-app rule, and the notice

    @Test func settingsOfANewerFormatAreReadOnly() async throws {
        let (defaults, name) = B.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let folders = try Self.folders()
        defer { try? FileManager.default.removeItem(at: folders.root) }
        #expect(!SettingsFormat.isReadOnly(AppSettings(defaults: defaults)))       // absent: 1
        defaults.set(SettingsFormat.current + 1, forKey: AppSettings.formatVersionKey)
        defaults.set("official", forKey: "mode")
        #expect(SettingsFormat.isReadOnly(AppSettings(defaults: defaults)) && SettingsFormat.isReadOnly(storedVersion: 2))
        #expect(ReviewText.Renderer(lookup: KeysTable.text).phrase(SettingsFormat.readOnlySentence)
                == "These settings were saved by a newer Open Orbital. Update Open Orbital; until then, changes here are not saved.")
        let service = Self.controller(defaults, name, folders: folders)
        guard case .review(let backup) = await service.openBackup(B.file(["mode": "own"]), fileName: nil) else { Issue.record("refused"); return }
        guard case .notStarted(let phrase, _) = await service.importBackup(backup, choosing: [.general]) else { Issue.record("imported"); return }
        #expect(phrase == SettingsFormat.readOnlySentence && defaults.string(forKey: "mode") == "official")
    }

    @Test func theNoticeIsTheOneThePanePosts() {
        #expect(BackupController.settingsChangedNotice == SettingsLink.settingsChanged)
    }
}
