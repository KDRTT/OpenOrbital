import Foundation

// The import sheet's content as data (docs/history/DESIGN-stage-B.md 6.5; frames I01 and I02; the wording of docs/STAGE-B-KEYS.md,
// `import.*`; step B11), in the review sheet's own types: app sentences are keys with typed values, and everything a
// backup supplies (its file name, the app version it names, recipe names, layout ids, links) is a `FileText` or a value the
// app parsed. A backup can come from a stranger: nothing in it is applied before the user presses Import, and nothing it
// says can be drawn as the app's own words.
//
// One pure function, `BackupImport.review(choosing:context:)`, makes the sheet from the checked backup and the ticked
// groups: ticking a group changes the plan, the points shown and the counts, and nothing else.

/// A backup read for the import sheet: what passed the checks, the plan with every group chosen, and what the sheet needs
/// to name the recipes that were left out. Made by `read`; the screens rebuild the sheet from it as groups are ticked.
public struct BackupImport: Sendable {
    /// An import of any file, or the restore of one of the app's own automatic backups: an import of the app's own file,
    /// which also restores `recipes.off` (`BackupPlan.Mode.restoreAutomaticBackup`). Neither removes a setting.
    public enum Mode: Hashable, Sendable {
        case importFile
        case restoreAutomaticBackup
    }

    public let checked: Backup.Checked
    /// Every group present, chosen.
    public let plan: BackupPlan
    public let mode: Mode
    /// The file's name from the file system (or the automatic backup's), shown only as file text.
    let fileName: String?
    /// Recipes left out, by their left-out path (`recipes[2]`): the name the file gives (file text) and why.
    let leftOutRecipes: [String: LeftOutRecipe]

    struct LeftOutRecipe: Sendable {
        var name: FileText
        var phrase: ReviewPhrase
        var isDevice: Bool
    }

    /// Reads and checks a backup's bytes (off the main thread: a backup may be 32 MB) against the current stored settings
    /// (`current`, a defaults domain) and approvals (recipe id → hash). A refused file gives the refusal as a phrase.
    public static func read(_ data: Data, fileName: String?, current: [String: Any], approved: [String: String],
                            mode: Mode = .importFile) -> Result<BackupImport, ImportRefusal> {
        let checked: Backup.Checked
        do { checked = try Backup.read(data) } catch let error as BackupError { return .failure(ImportRefusal(error)) } catch {
            return .failure(ImportRefusal(code: "not-json", phrase: Builder.generic(code: "not-json", path: nil, value: nil)))
        }
        return .success(make(checked, data: data, fileName: fileName, current: current, approved: approved, mode: mode))
    }

    /// The same for a backup checked already (an automatic backup); `data` names the recipes left out when given.
    public static func make(_ checked: Backup.Checked, data: Data? = nil, fileName: String?, current: [String: Any],
                            approved: [String: String], mode: Mode) -> BackupImport {
        let plan = BackupPlan(checked, current: current, approved: approved,
                              mode: mode == .restoreAutomaticBackup ? .restoreAutomaticBackup : .importBackup)
        return BackupImport(checked: checked, plan: plan, mode: mode, fileName: fileName,
                            leftOutRecipes: data.map { leftOutRecipes(checked, data: $0) } ?? [:])
    }

    /// The name and the refusal of each recipe left out: the file is parsed once more only when one was.
    static func leftOutRecipes(_ checked: Backup.Checked, data: Data) -> [String: LeftOutRecipe] {
        let paths = checked.leftOut.filter { $0.reason == .newerRecipe || $0.reason == .deviceRecipe }
        guard !paths.isEmpty, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["recipes"] as? [Any] else { return [:] }
        var out: [String: LeftOutRecipe] = [:]
        for item in paths {
            guard item.path.hasPrefix("recipes["), let index = Int(item.path.dropFirst(8).dropLast()), list.indices.contains(index),
                  let entry = list[index] as? [String: Any], let text = entry["text"] as? String else { continue }
            let bytes = Data(text.utf8)
            let inside = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
            let name: FileText = (inside?["name"] as? String).map(FileText.value) ?? .identifier(entry["id"] as? String ?? "")
            if item.reason == .deviceRecipe {
                out[item.path] = LeftOutRecipe(name: name, phrase: ReviewPhrase(.importLeftOutDeviceRecipe, ["name": .file(name)]), isDevice: true)
                continue
            }
            let phrase: ReviewPhrase
            do { _ = try RecipeValidator.read(bytes, source: .user); continue }
            catch let error as RecipeError { phrase = Builder.phrase(for: error) }
            catch { continue }
            out[item.path] = LeftOutRecipe(name: name, phrase: ReviewPhrase(.importLeftOutRecipe, ["name": .file(name), "sentence": .phrase(phrase)]),
                                           isDevice: false)
        }
        return out
    }

    /// The plan for these groups (nil: every group present).
    public func plan(choosing chosen: Set<BackupPlan.Group>?) -> BackupPlan { chosen.map { plan.choosing($0) } ?? plan }

    /// A chosen recipe for the review sheet, one at a time after the import: an import never approves.
    public struct RecipeToReview: Sendable {
        public var recipe: ValidatedRecipe
        /// The exact bytes the backup holds (their hash is the one the backup names).
        public var bytes: Data
    }

    /// The chosen recipes that are new or differ from the added one, in the backup's order.
    public func recipesToReview(_ plan: BackupPlan) -> [RecipeToReview] {
        let unchanged = Set(plan.groups.compactMap { $0.recipe == .same ? $0.group : nil })
        return plan.recipesToApprove.compactMap { added in
            guard !unchanged.contains(.recipe(added.id)), let recipe = checked.validatedRecipes.first(where: { $0.id == added.id }) else { return nil }
            return RecipeToReview(recipe: recipe, bytes: Data(added.text.utf8))
        }
    }

    /// Where the recipes came from, for their review sheets: the backup's file.
    public var reviewSource: ReviewSource { .file(name: fileName ?? "", arrival: .finder) }

    /// The sheet for these ticked groups (nil: every group present, as the sheet opens).
    public func review(choosing chosen: Set<BackupPlan.Group>? = nil, context: ReviewContext = ReviewContext()) -> ImportReview {
        ImportReview.make(self, plan: plan(choosing: chosen), context: context)
    }
}

/// Why a backup file can't be imported at all: the only content of the refusal.
public struct ImportRefusal: Error, Hashable, Sendable {
    /// `BackupError.code`. Stable.
    public var code: String
    /// "This file can't be imported"
    public var title: ReviewKey = .importRefusedTitle
    /// The reason: "This backup was made by a newer Open Orbital (backup format 2). Update Open Orbital to import it.", the
    /// refusal of a recipe inside, or the check's code and the field (file text).
    public var phrase: ReviewPhrase

    public init(code: String, phrase: ReviewPhrase) { self.code = code; self.phrase = phrase }

    init(_ error: BackupError) {
        let phrase: ReviewPhrase = switch error {
        case .newerVersion(let version): ReviewPhrase(.importRefusedNewer, ["format": .count(version)])
        case .recipeRefused(_, let inner): Builder.phrase(for: inner)
        default: Builder.generic(code: error.code, path: error.path, value: nil)
        }
        self.init(code: error.code, phrase: phrase)
    }
}

/// Everything the import sheet shows (frame I01), top to bottom.
public struct ImportReview: Hashable, Sendable {
    /// What a ticked or unticked group does to the user's settings.
    public enum Effect: String, Hashable, Sendable {
        /// The group's settings replace the user's ("Replaces yours").
        case replaces
        /// Added next to the user's ("Added to yours").
        case adds
        /// Unticked: the user's stay ("Keeps yours").
        case keeps

        public var key: ReviewKey {
            switch self {
            case .replaces: .importEffectReplaces
            case .adds: .importEffectAdds
            case .keeps: .importEffectKeeps
            }
        }
    }

    /// Where the backup comes from: values the app parsed, and the file's own text only as `FileText`.
    public struct Origin: Hashable, Sendable {
        /// The file's name (monospaced, cut in the middle); nil when the caller gave none.
        public var fileName: FileText?
        /// The backup's `created`, parsed by the app.
        public var created: Date
        /// The app version and build the backup names (quoted: the file says them, nothing checks them).
        public var appVersion: FileText
        public var appBuild: FileText
        public var reason: Backup.Reason
    }

    /// How many keys of a group change, by what happens to them. Nothing is ever removed.
    public struct Counts: Hashable, Sendable {
        public var added: Int
        public var replaced: Int
        /// Kept as they are (the same in the backup, lacking from it, or not touched).
        public var unchanged: Int
    }

    /// One recipe of the Recipes row, with its own tick.
    public struct RecipeTick: Hashable, Sendable {
        public var group: BackupPlan.Group
        /// The recipe's name, from the file.
        public var name: FileText
        /// New, an update of an added recipe, or the same file as the added one.
        public var change: BackupPlan.RecipeChange
        public var chosen: Bool
    }

    /// One row of "What to import".
    public struct GroupRow: Hashable, Sendable {
        /// The groups the tick box sets: one, or every recipe for the Recipes row.
        public var groups: [BackupPlan.Group]
        public var chosen: Bool
        /// "General settings", "Blocks you built", … or a device's name (from the app; an unknown device's key as file text).
        public var label: ReviewValue
        public var detail: ReviewPhrase
        public var effect: Effect
        public var counts: Counts
        /// The Recipes row only.
        public var recipes: [RecipeTick]
    }

    /// "Left out (n)": rows by reason, and the grey note on what is never in a backup.
    public struct LeftOut: Hashable, Sendable {
        public var header: ReviewPhrase?
        public var rows: [ReviewRow]
        /// "Never in a backup: approvals, window and status values, logs and the login item. …"
        public var note: ReviewKey
        /// Parts left out, by reason.
        public var counts: [Backup.LeftOutReason: Int]
    }

    public var mode: BackupImport.Mode
    /// "Import this backup?" (fixed; a restore: "Restore this automatic backup?").
    public var title: ReviewKey
    /// "Made on {date} by Open Orbital {version}.", "File: {name}", the intro.
    public var headerLines: [ReviewLine]
    public var origin: Origin
    /// "What to import"
    public var groupsHeader: ReviewKey
    public var groups: [GroupRow]
    /// Red, first: "Danger: these keys can run commands"; each row says where in the backup it sits.
    public var danger: ReviewGroup?
    /// "Needs your attention (n)" over the parts; nil when no part has an orange row.
    public var attentionHeader: ReviewPhrase?
    /// One `.part` group per subject (a device's settings, the built blocks, a recipe, the Claude shortcuts), each headed
    /// by its subject and each row naming where the action sits.
    public var parts: [ReviewGroup]
    /// The chosen recipes that are new or changed: each asks for approval after the import (an import never approves).
    public var askLater: ReviewPhrase?
    public var leftOut: LeftOut
    /// Cancel and Import. Escape is Cancel; no default button when anything needs attention; Import works 2 seconds after
    /// the sheet appears with a red row, else 1.
    public var buttons: ReviewButtons
    public var keyboard: ReviewKeyboard
    /// False when no group is ticked: Import does nothing.
    public var canImport: Bool

    /// True with a red or an orange row.
    public var needsAttention: Bool { danger != nil || attentionHeader != nil }

    /// Every region of points, in order (red first).
    public var pointGroups: [ReviewGroup] { (danger.map { [$0] } ?? []) + parts }

    static func make(_ source: BackupImport, plan: BackupPlan, context: ReviewContext) -> ImportReview {
        let checked = source.checked, backup = checked.backup
        let builder = Builder(source: .file(name: source.fileName ?? "", arrival: .finder), context: context)
        let restore = source.mode == .restoreAutomaticBackup
        let chosen = Set(plan.groups.filter(\.chosen).map(\.group))

        // Where it comes from.
        let origin = Origin(fileName: source.fileName.map(FileText.fileName), created: backup.created, appVersion: .value(backup.appVersion),
                            appBuild: .value(backup.appBuild), reason: backup.reason)
        var header: [ReviewLine] = [[.phrase(ReviewPhrase(.importMadeBy, ["date": .date(backup.created), "version": .file(origin.appVersion)]))]]
        if let name = origin.fileName { header.append([.phrase(ReviewPhrase(.importFileName, ["name": .file(name)]))]) }
        header.append([.phrase(ReviewPhrase(.importIntro))])

        // The groups.
        let library = Self.library(backup.settings[BuiltBlockLibrary.key])
        var rows: [GroupRow] = []
        var recipeTicks: [RecipeTick] = []
        for group in plan.groups {
            let counts = Counts(added: group.added.count, replaced: group.replaced.count, unchanged: group.leftAlone.count)
            func row(_ label: ReviewValue, _ detail: ReviewPhrase, _ ticked: Effect) -> GroupRow {
                GroupRow(groups: [group.group], chosen: group.chosen, label: label, detail: detail, effect: group.chosen ? ticked : .keeps,
                         counts: counts, recipes: [])
            }
            switch group.group {
            case .general:
                rows.append(row(.phrase(ReviewPhrase(.importGroupGeneral)), ReviewPhrase(.importGroupGeneralDetail), .replaces))
            case .device(let device):
                rows.append(row(Self.deviceName(device, context), Self.deviceDetail(device, backup: backup), .replaces))
            case .blocks:
                rows.append(row(.phrase(ReviewPhrase(.importGroupBlocks)), ReviewPhrase(.importGroupBlocksDetail, ["count": .count(library.count)]),
                                .adds))
            case .recipe(let id):
                let name = checked.validatedRecipes.first { $0.id == id }.map { FileText.value($0.recipe.header.name) } ?? .identifier(id)
                recipeTicks.append(RecipeTick(group: group.group, name: name, change: group.recipe ?? .new, chosen: group.chosen))
            case .shortcuts:
                let count = backup.shortcuts.flatMap(BackupSettingCheck.shortcuts)?.count ?? 0
                rows.append(row(.phrase(ReviewPhrase(.importGroupShortcuts)), ReviewPhrase(.importGroupShortcutsDetail, ["count": .count(count)]),
                                .replaces))
            }
        }
        if !recipeTicks.isEmpty {
            let any = recipeTicks.contains(where: \.chosen)
            let names = Self.names(recipeTicks.map(\.name))
            let row = GroupRow(groups: recipeTicks.map(\.group), chosen: any, label: .phrase(ReviewPhrase(.importGroupRecipes)),
                               detail: ReviewPhrase(.importGroupRecipesDetail, ["count": .count(recipeTicks.count), "names": .list(names, .plain)]),
                               effect: any ? .adds : .keeps, counts: Counts(added: recipeTicks.filter { $0.chosen && $0.change != .same }.count,
                                                                             replaced: 0, unchanged: recipeTicks.filter { !$0.chosen || $0.change == .same }.count),
                               recipes: recipeTicks)
            // The Recipes row sits after the blocks, before the shortcuts (frame I01).
            let index = rows.firstIndex { $0.groups.first == .shortcuts } ?? rows.endIndex
            rows.insert(row, at: index)
        }

        // The points of the chosen groups, one subject at a time.
        var dangerRows: [ReviewRow] = []
        var parts: [ReviewGroup] = []
        var warnings = 0
        for (subject, points) in Self.subjects(checked.sensitivePoints) {
            guard let group = Self.group(of: subject), chosen.contains(group) else { continue }
            let risky = points.filter { $0.severity == .risky }, rest = points.filter { $0.severity != .risky }
            switch subject {
            case .recipe(let id):
                guard let recipe = checked.validatedRecipes.first(where: { $0.id == id }) else { continue }
                let owner = Builder.owner(recipe)
                let name = FileText.value(recipe.recipe.header.name)
                for point in risky {
                    var row = builder.row(point, owner: owner, isNew: false)
                    row.details.append([.phrase(ReviewPhrase(.importRiskyWhereRecipe, ["name": .file(name)]))])
                    dangerRows.append(row)
                }
                guard !rest.isEmpty else { continue }
                let ordinary = rest.filter { $0.severity == .ordinary }
                let rowsOfPart = builder.pointRows(Builder.readsDeviceFirst(ordinary), owner: owner, isNew: { _ in false })
                    + rest.filter { $0.severity == .note }.map { builder.row($0, owner: owner, isNew: false) }
                let summary = builder.stillThereRow(ordinary, owner: owner).title.arguments["points"] ?? .list([], .comma)
                warnings += rowsOfPart.filter { $0.mark == .warning }.count
                parts.append(ReviewGroup(kind: .part, header: ReviewPhrase(.importPointRecipe, ["name": .file(name), "points": summary]),
                                         rows: rowsOfPart))
            case .device, .setting:
                let device: String? = if case .device(let device) = subject { device } else { nil }
                let owner = Builder.Owner.backup(BackupOwner(device: device, settings: backup.settings, library: library))
                let where_: ReviewPhrase = device.map { ReviewPhrase(.importRiskyWhere, ["device": Self.deviceName($0, context)]) }
                    ?? ReviewPhrase(.importRiskyWhereBlocks)
                for point in risky {
                    var row = builder.row(point, owner: owner, isNew: false)
                    row.details.append([.phrase(where_)])
                    dangerRows.append(row)
                }
                guard !rest.isEmpty else { continue }
                let rowsOfPart = rest.map { Self.settingRow(builder.row($0, owner: owner, isNew: false), point: $0) }
                warnings += rowsOfPart.filter { $0.mark == .warning }.count
                let header = device.map { ReviewPhrase(.importPartDevice, ["device": Self.deviceName($0, context)]) } ?? ReviewPhrase(.importPartBlocks)
                parts.append(ReviewGroup(kind: .part, header: header, rows: rowsOfPart))
            case .claudeShortcut:
                // Collected below, all shortcuts in one part.
                break
            }
        }
        let shortcutPoints = checked.sensitivePoints.filter { if case .claudeShortcut = $0.subject { true } else { false } }
        if chosen.contains(.shortcuts), !shortcutPoints.isEmpty {
            let rowsOfPart = shortcutPoints.compactMap { point -> ReviewRow? in
                guard case .claudeShortcut(let command) = point.subject, case .keystrokeToOtherApp(_, let keys, _) = point.point else { return nil }
                return ReviewRow(kind: .keystrokeToOtherApp, mark: .warning, isNew: false,
                                 title: ReviewPhrase(.importPointClaudeShortcut, ["command": .file(.identifier(command)), "shortcut": .shortcut(of: keys)]),
                                 details: [])
            }
            warnings += rowsOfPart.count
            parts.append(ReviewGroup(kind: .part, header: ReviewPhrase(.importPartShortcuts), rows: rowsOfPart))
        }
        let danger = dangerRows.isEmpty ? nil : ReviewGroup(kind: .danger, header: ReviewPhrase(.riskyHeader), rows: dangerRows)
        let attention = warnings > 0 ? ReviewPhrase(.sectionAttention, ["count": .count(warnings)]) : nil

        // The recipes that will ask for approval afterwards.
        let asking = recipeTicks.filter { $0.chosen && $0.change != .same }
        let askLater = asking.isEmpty ? nil : ReviewPhrase(.importRecipesAskLater, ["names": .list(Self.names(asking.map(\.name)), .plain)])

        // The buttons.
        let canImport = !chosen.isEmpty
        let attentionNeeded = danger != nil || attention != nil
        let buttons = ReviewButtons(buttons: [.init(key: .cancel, role: .cancel), .init(key: .importButtonImport, role: .confirm)],
                                    escape: .cancel, defaultButton: attentionNeeded || !canImport ? nil : .confirm,
                                    confirmDelay: danger != nil ? 2 : 1)
        return ImportReview(mode: source.mode, title: restore ? .restoreTitle : .importTitle, headerLines: header, origin: origin,
                            groupsHeader: .importSectionGroups, groups: rows, danger: danger, attentionHeader: attention, parts: parts,
                            askLater: askLater, leftOut: leftOut(source), buttons: buttons,
                            keyboard: ReviewKeyboard(escape: .cancel, returnKey: buttons.defaultButton, replyFieldTakesFirstEscape: false),
                            canImport: canImport)
    }

    // MARK: Parts

    /// The points grouped by subject, subjects in the order of the groups (devices, blocks, recipes, shortcuts), and the
    /// points of a subject in the backup's order (risky first).
    static func subjects(_ points: [Backup.Point]) -> [(Backup.Point.Subject, [SensitivePoint])] {
        var order: [Backup.Point.Subject] = []
        var bySubject: [Backup.Point.Subject: [SensitivePoint]] = [:]
        for point in points {
            if bySubject[point.subject] == nil { order.append(point.subject) }
            bySubject[point.subject, default: []].append(point.point)
        }
        let ranked = order.enumerated().sorted { a, b in
            let x = group(of: a.element), y = group(of: b.element)
            switch (x, y) {
            case (let x?, let y?) where x.rank != y.rank: return x.rank < y.rank
            case (let x?, let y?) where x.rank == 1 && x != y: return x < y          // devices by key
            default: return a.offset < b.offset
            }
        }
        return ranked.map { ($0.element, bySubject[$0.element]!) }
    }

    /// The group whose tick shows a subject's points.
    static func group(of subject: Backup.Point.Subject) -> BackupPlan.Group? {
        switch subject {
        case .recipe(let id): .recipe(id)
        case .device(let device): .device(device)
        case .setting(let key): BackupPlan.group(of: key)
        case .claudeShortcut: .shortcuts
        }
    }

    /// A row of a backup's settings in the import's words: a link is "Your keys in this backup open a web page on …", a
    /// keystroke to the app in front says so (it has no app to name).
    static func settingRow(_ row: ReviewRow, point: SensitivePoint) -> ReviewRow {
        var row = row
        switch point {
        case .opensLink(_, _, _, true):
            row.title = ReviewPhrase(.importPointOpensWebPage, row.title.arguments)
        case .keystrokeToOtherApp(_, let keys, let target) where target == BackupOwner.frontApp:
            row.title = ReviewPhrase(.importPointKeyToFront, ["shortcut": .shortcut(of: keys)])
        default: break
        }
        return row
    }

    /// A device's name from the app; a device this version does not know is its settings key, as file text.
    static func deviceName(_ device: String, _ context: ReviewContext) -> ReviewValue {
        context.deviceName(device).map { .system(.make($0)) } ?? .file(.identifier(device))
    }

    /// "4 app screens, side keys, focus, special actions" for a device with screens; "Buttons and scrolling" for the
    /// CadMouse; "Its settings" for another.
    static func deviceDetail(_ device: String, backup: Backup) -> ReviewPhrase {
        if device == DeviceKind.cadMouseProWireless.settingsKey { return ReviewPhrase(.importGroupCadMouseDetail) }
        let prefix = LayoutStore.prefix + device + "."
        let screens = backup.settings.keys.filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).hasPrefix("_") }.count
        // A device without a screen has layouts only for its keys.
        if let recipe = DeviceKind(settingsKey: device).recipe, recipe.has.screen == nil { return ReviewPhrase(.importGroupOtherDeviceDetail) }
        guard screens > 0 || device == DeviceKind.spaceMouseEnterprise.settingsKey else { return ReviewPhrase(.importGroupOtherDeviceDetail) }
        return ReviewPhrase(.importGroupDeviceDetail, ["count": .count(screens)])
    }

    static func library(_ value: BackupValue?) -> [BuiltBlock] {
        guard case .json(let data)? = value else { return [] }
        return (try? JSONDecoder().decode([BuiltBlock].self, from: data)) ?? []
    }

    /// Names as the review sheet lists them: up to six, else five and "and N more".
    static func names(_ names: [FileText]) -> [ReviewValue] {
        if names.count <= Builder.allNamesUpTo { return [.list(names.map(ReviewValue.file), .comma)] }
        return [.list(names.prefix(Builder.shownNames).map(ReviewValue.file), .comma),
                .phrase(ReviewPhrase(.addsAndMore, ["count": .count(names.count - Builder.shownNames)]))]
    }

    /// "Left out (n)": each recipe on its own row, the rest one row per reason with its count.
    static func leftOut(_ source: BackupImport) -> LeftOut {
        let checked = source.checked
        var rows: [ReviewRow] = []
        func info(_ title: ReviewPhrase) -> ReviewRow { ReviewRow(kind: .unavailableKey, mark: .info, isNew: false, title: title, details: []) }
        for item in checked.leftOut where item.reason == .newerRecipe || item.reason == .deviceRecipe {
            if let recipe = source.leftOutRecipes[item.path] { rows.append(info(recipe.phrase)) }
            else {
                rows.append(info(ReviewPhrase(item.reason == .deviceRecipe ? .importLeftOutDeviceRecipe : .importLeftOutRecipe,
                                              ["name": .file(.identifier(item.path)), "sentence": .file(.value(item.code))])))
            }
        }
        let counts = checked.counts
        let byReason: [(Backup.LeftOutReason, ReviewKey)] = [
            (.newerSettings, .importLeftOutNewerSettings), (.unknownSetting, .importLeftOutSettings),
            (.notBackedUp, .importLeftOutNotBackedUp), (.unknownField, .importLeftOutUnknownFields),
            (.unknownFile, .importLeftOutUnknownFiles),
        ]
        for (reason, key) in byReason { if let n = counts[reason], n > 0 { rows.append(info(ReviewPhrase(key, ["count": .count(n)]))) } }
        let bad = (counts[.wrongType] ?? 0) + (counts[.badValue] ?? 0)
        if bad > 0 { rows.append(info(ReviewPhrase(.importLeftOutBadSettings, ["count": .count(bad)]))) }
        if (counts[.badFile] ?? 0) > 0 { rows.append(info(ReviewPhrase(.importLeftOutBadShortcuts))) }
        return LeftOut(header: rows.isEmpty ? nil : ReviewPhrase(.importSectionLeftOut, ["count": .count(rows.count)]), rows: rows,
                       note: .importLeftOutNever, counts: counts)
    }
}

/// What the import did (frame I02): "Backup imported", what was imported and left out, the recipes that ask next, and
/// Undo Import while the import's undo record exists.
public struct ImportDone: Hashable, Sendable {
    public var title: ReviewKey
    public var body: ReviewKey
    /// "Imported: General settings, SpaceMouse Enterprise, …"
    public var imported: ReviewPhrase
    /// "Left out: n"; nil when nothing was.
    public var leftOut: ReviewPhrase?
    /// "n recipes ask for your approval next."; nil when none will.
    public var recipesWaiting: ReviewPhrase?
    /// "Undo Import does not take away recipes you approve.": with Undo and recipes waiting.
    public var recipesStay: ReviewPhrase?
    /// "Undo Import": only when `undo` has its undo record.
    public var undoButton: ReviewKey?
    /// "Done": the default button; Return and Escape press it.
    public var doneButton: ReviewKey
    /// The "before import" automatic backup whose undo record Undo Import uses; nil when there is none.
    public var undo: AutomaticBackups.Entry?

    public static func make(_ review: ImportReview, undo: AutomaticBackups.Entry?, recipesWaiting: Int) -> ImportDone {
        let labels = review.groups.filter(\.chosen).map(\.label)
        let left = review.leftOut.rows.count
        let undo = undo?.canUndo == true ? undo : nil
        return ImportDone(title: .importDoneTitle, body: .importDoneBody,
                          imported: ReviewPhrase(.importDoneImported, ["groups": .list(labels, .comma)]),
                          leftOut: left > 0 ? ReviewPhrase(.importDoneLeftOut, ["count": .count(left)]) : nil,
                          recipesWaiting: recipesWaiting > 0 ? ReviewPhrase(.importDoneRecipesWaiting, ["count": .count(recipesWaiting)]) : nil,
                          recipesStay: undo != nil && recipesWaiting > 0 ? ReviewPhrase(.importDoneRecipesStay) : nil,
                          undoButton: undo == nil ? nil : .importButtonUndo, doneButton: .done, undo: undo)
    }

    /// Undo Import for an automatic backup from the list (after a restart): nil when it has no undo record.
    public static func undoing(_ entry: AutomaticBackups.Entry) -> ImportDone? {
        guard entry.canUndo, entry.reason == .beforeImport else { return nil }
        return ImportDone(title: .importDoneTitle, body: .importDoneBody, imported: ReviewPhrase(.importDoneImported, ["groups": .list([], .comma)]),
                          leftOut: nil, recipesWaiting: nil, recipesStay: nil, undoButton: .importButtonUndo, doneButton: .done, undo: entry)
    }
}

/// What Undo Import did: what was put back, what was kept.
public struct ImportUndone: Hashable, Sendable {
    /// "Import undone."
    public var title: ReviewKey
    /// "{count} settings were put back as they were before the import."
    public var restored: ReviewPhrase
    /// "{count} of them you had changed since the import; those changes were replaced." nil when none.
    public var changedSince: ReviewPhrase?
    /// "The Claude shortcuts were put back." nil when the import did not change them.
    public var shortcuts: ReviewPhrase?
    /// "{count} recipes still waiting for your approval from this import were taken off the list." nil when none.
    public var cancelledRecipes: ReviewPhrase?
    /// "Every other setting stays as it is. Recipes you approved after the import stay."
    public var kept: ReviewPhrase

    public static func make(restored: Int, changedSince: Int, shortcuts: Bool, cancelledRecipes: Int) -> ImportUndone {
        ImportUndone(title: .importUndone, restored: ReviewPhrase(.importUndoneRestored, ["count": .count(restored)]),
                     changedSince: changedSince > 0 ? ReviewPhrase(.importUndoneChangedSince, ["count": .count(changedSince)]) : nil,
                     shortcuts: shortcuts ? ReviewPhrase(.importUndoneShortcuts) : nil,
                     cancelledRecipes: cancelledRecipes > 0 ? ReviewPhrase(.importUndoneCancelled, ["count": .count(cancelledRecipes)]) : nil,
                     kept: ReviewPhrase(.importUndoneKept))
    }
}

/// Names the keys of a backup's settings in the app's words, for the review rows (`Builder.Owner.backup`). The collector's
/// command names come from `BackupSettingCheck`: `pinned key 12`, `side key esc`, `button middle`, `pair shift+lock`,
/// `<layout id> key 4`, `<layout id> key fit` and, for the built blocks, `block <id>`. Every name the backup chose (a
/// layout id, a label, a key the app does not know) stays file text.
struct BackupOwner {
    /// The pseudo-target `BackupSettingCheck` gives a side key's or a button's keystroke to the app in front.
    static let frontApp = "the app in front"

    /// The device's settings key; nil for the built blocks.
    var device: String?
    var settings: [String: BackupValue]
    var library: [BuiltBlock]

    /// Where the key sits: "Pinned block, key 12", "Side key Esc", "Keys V1 then FIT", "Key 4 on the Safari screen".
    func place(_ command: String, context: ReviewContext) -> ReviewPhrase {
        if command.hasPrefix("pinned key ") {
            return ReviewPhrase(.importWherePinnedKey, ["key": key(String(command.dropFirst(11)), context)])
        }
        if command.hasPrefix("side key ") {
            return ReviewPhrase(.importWhereSideKey, ["key": key(String(command.dropFirst(9)), context)])
        }
        if command.hasPrefix("button ") {
            // A name the device's recipe gives says "button" itself ("Middle button").
            let button = key(String(command.dropFirst(7)), context)
            if case .system = button { return ReviewPhrase(.importWhereNamedButton, ["button": button]) }
            return ReviewPhrase(.importWhereButton, ["button": button])
        }
        if command.hasPrefix("pair "), let plus = command.firstIndex(of: "+") {
            let first = String(command[command.index(command.startIndex, offsetBy: 5)..<plus]), second = String(command[command.index(after: plus)...])
            return ReviewPhrase(.pointPairLabels, ["first": key(first, context), "second": key(second, context)])
        }
        if command.hasPrefix("block ") {
            let id = String(command.dropFirst(6))
            return ReviewPhrase(.pointBlockLabel, ["label": .file(library.first { $0.id == id }.map { .value($0.name) } ?? .identifier(id))])
        }
        if let device, let split = command.range(of: " key ", options: .backwards) {
            let id = String(command[..<split.lowerBound]), name = String(command[split.upperBound...])
            let app: ReviewValue = layout(device, id)?.app.map { .app(ReviewApp(bundleID: $0, name: context.appName($0))) }
                ?? .phrase(ReviewPhrase(.anyApp))
            return ReviewPhrase(.importWhereScreenKey, ["key": key(name, context), "app": app])
        }
        return ReviewPhrase(.pointKeyLabel, ["label": .file(.identifier(command))])
    }

    /// The key's own label when the layout gives one ("Paste"), else where it sits.
    func label(_ command: String, context: ReviewContext) -> ReviewValue {
        if let device, !command.hasPrefix("pinned "), !command.hasPrefix("side "), !command.hasPrefix("button "), !command.hasPrefix("pair "),
           let split = command.range(of: " key ", options: .backwards), let number = Int(command[split.upperBound...]),
           let layout = layout(device, String(command[..<split.lowerBound])),
           let block = layout.blocks.first(where: { $0.keys.contains(number) }) {
            if let text = block.labels[number], !text.isEmpty { return .file(.value(text)) }
            if let built = block.built, !built.label.isEmpty { return .file(.value(built.label)) }
        }
        return .phrase(place(command, context: context))
    }

    /// A key's name: a display key's number; a side key or button the device recipe names (the app's); else file text.
    func key(_ name: String, _ context: ReviewContext) -> ReviewValue {
        if let number = Int(name) { return .count(number) }
        if let device, let known = context.keyName(device, name) { return .system(.make(known)) }
        return .file(.value(name))
    }

    func layout(_ device: String, _ id: String) -> Layout? {
        guard case .json(let data)? = settings[LayoutStore.prefix + device + "." + id] else { return nil }
        let decoder = JSONDecoder()
        decoder.userInfo[Layout.storedIDKey] = id          // a context layout is stored without its id
        return try? decoder.decode(Layout.self, from: data)
    }
}
