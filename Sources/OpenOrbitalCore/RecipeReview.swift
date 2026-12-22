import Foundation

// The review sheet's model (docs/history/DESIGN-stage-B.md 2, 3 and 11; the FigCraft frames B01–B08 and their rulings; the
// wording of docs/STAGE-B-KEYS.md). One pure function makes everything the sheet shows from what is reviewed, where it
// came from, and a few lookups the app supplies. Nothing here opens a window, reads a file or asks macOS.

/// What the sheet reviews.
public enum ReviewSubject: Equatable, Sendable {
    /// A recipe that passed the validator (an app or device recipe; an update when its id is approved already).
    case recipe(ValidatedRecipe)
    /// A layout that passed `LayoutValidator` (`.incoming`), for a device (`settingsKey`) and the screen it replaces: Any
    /// Application, an app, or one mode of an app. A dropped file names its own; "Open a Screen File…" gives the scope the
    /// user was configuring.
    case layout(ValidatedLayout, device: String, scope: LayoutScope)
    /// A version 2 screen file that passed `LayoutValidator`: every screen of one app, each replacing that app's screen for
    /// its mode (or its own screen), on one sheet and added all together or not at all.
    case screens(ValidatedScreenSet, device: String)
    /// A recipe the validator refused: the sheet shows only the refusal.
    case refusedRecipe(RecipeError)
    /// A layout file the reader refused.
    case refusedLayout(LayoutFile.ReadError)
    /// A device recipe that arrived as a file: refused while `RecipeInbox.acceptsDeviceRecipes` is off.
    case deviceRecipeFromFile
}

/// Where the bytes came from.
public enum ReviewSource: Hashable, Sendable {
    /// How a file arrived (it follows the file name: "· opened from Finder").
    public enum Arrival: String, Hashable, Sendable {
        case finder, dropped, folder
        /// Made in the "Add a Device…" window (stage D); its name is the one the app gives the file.
        case addDevice
        /// The screens Open Orbital brings itself (`ReadyScreens`): only ones the user has nothing for, so nothing is replaced.
        case builtIn
    }

    /// A file, with its name from the file system.
    case file(name: String, arrival: Arrival)
    /// An AI assistant's proposal (stage E): its id, the name the assistant gives itself, and its message. In memory only.
    case proposal(id: String, client: String, message: String)

    public var isProposal: Bool { if case .proposal = self { true } else { false } }
}

/// What the app looks up for the sheet. Every closure is pure from the model's side; the app answers from macOS and its
/// settings. The defaults know nothing (no app installed, no device connected, nothing approved).
public struct ReviewContext: Sendable {
    /// An app's name from Launch Services; nil when it is not installed.
    public var appName: @Sendable (_ bundleID: String) -> String?
    /// A device's name by its `settingsKey`.
    public var deviceName: @Sendable (_ settingsKey: String) -> String?
    /// The name printed on a device's key (`esc` → "Esc").
    public var keyName: @Sendable (_ settingsKey: String, _ key: String) -> String?
    /// The name a connected device gives itself; nil when no such device is connected.
    public var connectedDevice: @Sendable (DeviceRecipe.Match) -> String?
    /// A loaded command's label (`solidcraft.fitAll` → "Fit all"); recipes' labels count as file text.
    public var commandLabel: @Sendable (_ commandID: String) -> String?
    /// How many of the user's keys run a command (for an update that removes it).
    public var keysUsing: @Sendable (_ commandID: String) -> Int
    /// The approved version of a recipe with this id; nil when it is not added. A recipe with an approved id is an update.
    public var approved: @Sendable (_ id: String) -> ValidatedRecipe?
    /// The screen the device shows now for a scope (Any Application, an app, or a mode of an app); nil when there is none.
    public var currentScreen: @Sendable (_ settingsKey: String, _ scope: LayoutScope) -> ReviewScreen?
    /// Whether an icon set's prefix already stands for icons: the app answers with `IconSetRecipe.prefixIsInUse` (its
    /// tombstones, the stored blocks' icon names, the loaded recipes). True adds the point `takesIconPrefix`.
    public var iconPrefixInUse: @Sendable (_ prefix: String, _ id: String) -> Bool
    /// A loaded recipe by id (switched on or off): what a language file translates. Nil when it is not loaded.
    public var loadedRecipe: @Sendable (_ id: String) -> ValidatedRecipe? = { _ in nil }
    /// The user's library of built blocks: what a screen adds to it is worked out as the import does (`LayoutFile.joining`).
    public var library: @Sendable () -> [BuiltBlock] = { [] }
    /// The added language files in use that translate a recipe: they change words its sheet quotes.
    public var overrides: @Sendable (_ id: String) -> [LanguageRecipe] = { _ in [] }
    /// The app's English texts, which a core language file replaces.
    public var appTexts: @Sendable () -> [String: LanguageRecipe.Entry] = { [:] }
    /// The language Open Orbital is shown in (`Strings.language`): the sheet quotes a recipe's own translations into it in
    /// full, because those are the words the user will read.
    public var shownLanguage: @Sendable () -> String = { Strings.english }

    public init(appName: @escaping @Sendable (String) -> String? = { _ in nil },
                deviceName: @escaping @Sendable (String) -> String? = { _ in nil },
                keyName: @escaping @Sendable (String, String) -> String? = { _, _ in nil },
                connectedDevice: @escaping @Sendable (DeviceRecipe.Match) -> String? = { _ in nil },
                commandLabel: @escaping @Sendable (String) -> String? = { _ in nil },
                keysUsing: @escaping @Sendable (String) -> Int = { _ in 0 },
                approved: @escaping @Sendable (String) -> ValidatedRecipe? = { _ in nil },
                currentScreen: @escaping @Sendable (String, LayoutScope) -> ReviewScreen? = { _, _ in nil },
                iconPrefixInUse: @escaping @Sendable (String, String) -> Bool = { _, _ in false }) {
        self.iconPrefixInUse = iconPrefixInUse
        self.appName = appName; self.deviceName = deviceName; self.keyName = keyName; self.connectedDevice = connectedDevice
        self.commandLabel = commandLabel; self.keysUsing = keysUsing; self.approved = approved; self.currentScreen = currentScreen
    }
}

/// Everything a review sheet shows, as keys and typed values.
public struct RecipeReview: Hashable, Sendable {
    /// The symbol left of the title. Fixed by the kind of sheet; never chosen by the file.
    public enum Symbol: String, Hashable, Sendable {
        case recipe, device, icons, language, update, refused, assistant
    }

    public var symbol: Symbol
    /// Fixed: never holds the recipe's name.
    public var title: ReviewKey
    /// Lines under the title: the intro, the assistant's source line, the update's recipe line, a screen's question, a
    /// refused file's name.
    public var headerLines: [ReviewLine]
    /// "1 of 3", top right, when several sheets wait.
    public var queue: ReviewPhrase?
    /// In the order the sheet shows them.
    public var regions: [ReviewRegion]
    /// Left of the buttons: "Only add recipes from people you trust."
    public var footnote: ReviewKey?
    public var buttons: ReviewButtons
    public var keyboard: ReviewKeyboard

    /// The point groups, in order.
    public var groups: [ReviewGroup] { regions.compactMap { if case .points(let group) = $0 { group } else { nil } } }

    /// True when the sheet has a row that needs attention or a red row (so no default button).
    public var needsAttention: Bool { buttons.defaultButton == nil && buttons.buttons.contains { $0.role == .confirm } }

    /// The sheet for a subject from a source. `queue`: this sheet's place and the count when several wait.
    public static func make(_ subject: ReviewSubject, source: ReviewSource, context: ReviewContext = ReviewContext(),
                            queue: (position: Int, total: Int)? = nil) -> RecipeReview {
        let builder = Builder(source: source, context: context)
        var review: RecipeReview
        switch subject {
        case .refusedRecipe(let error):
            review = builder.refused(code: error.code, path: error.path, phrase: Builder.phrase(for: error))
        case .refusedLayout(let error):
            review = builder.refused(code: error.code, path: error.path, phrase: Builder.phrase(for: error))
        case .deviceRecipeFromFile:
            review = builder.refused(code: RecipeProblem.UnreadableCode.deviceRecipeLater, path: nil,
                                     phrase: ReviewPhrase(.refusedDeviceRecipeLater))
        case .recipe(var recipe):
            // The validator cannot know which prefixes are taken; the app's lookup can.
            if let set = recipe.iconSet, context.iconPrefixInUse(set.prefix, set.id) {
                recipe.sensitivePoints.append(.takesIconPrefix(prefix: set.prefix))
            }
            if let approved = context.approved(recipe.id) {
                review = builder.update(recipe, approved: approved)
            } else {
                review = builder.newRecipe(recipe)
            }
        case .layout(let layout, let device, let scope):
            // Judged for the app whose screen it becomes, whatever the file says (stage E review, M2).
            let layout = LayoutValidator.judged(layout, for: scope)
            review = builder.layout(layout, device: device, scope: scope)
        case .screens(let set, let device):
            review = builder.screenSet(set, device: device)
        }
        if let queue, queue.total > 1 {
            review.queue = ReviewPhrase(.queuePosition, ["n": .count(queue.position), "total": .count(queue.total)])
        }
        return review
    }
}

// MARK: - The builder

struct Builder {
    let source: ReviewSource
    let context: ReviewContext

    /// What names a key in a sensitive point (`command` of `SensitivePoint`).
    enum Owner {
        case app(AppRecipe)
        case device(DeviceRecipe)
        case iconSet(IconSetRecipe)
        case language(LanguageRecipe)
        case layout(LayoutFile, device: String)
        /// A version 2 file: a point's key is named with its screen (`ScreenSetFile.siteName`), and named as that screen's
        /// file names it; a library block as the library names it.
        case screenSet(ScreenSetFile, device: String)
        /// A backup's settings: the keys named as the import sheet places them (step B11).
        case backup(BackupOwner)
    }

    /// Names shown before "and N more".
    static let shownNames = 5
    /// Up to this many names are all shown (so "and 1 more" never appears).
    static let allNamesUpTo = 6

    // MARK: Sheets

    func refused(code: String, path: String?, phrase: ReviewPhrase) -> RecipeReview {
        var header: [ReviewLine] = []
        // The file name after an app word, like everywhere else (F6).
        if case .file(let name, _) = source { header.append([.phrase(ReviewPhrase(.refusedFile, ["name": .file(.fileName(name))]))]) }
        let refusal = ReviewRefusal(code: code, path: path.map(FileText.identifier), phrase: phrase, closing: .refusedNothingAdded)
        let buttons = ReviewButtons(buttons: [.init(key: .ok, role: .dismiss)], escape: .dismiss, defaultButton: .dismiss, confirmDelay: 0)
        return RecipeReview(symbol: .refused, title: .titleRefused, headerLines: header, queue: nil, regions: [.refusal(refusal)],
                            footnote: nil, buttons: buttons, keyboard: Self.keyboard(buttons, reply: false))
    }

    func newRecipe(_ recipe: ValidatedRecipe) -> RecipeReview {
        let owner = Self.owner(recipe)
        let points = recipe.sensitivePoints
        var regions = pointRegions(points, owner: owner, isNew: { _ in false })
        // An icon set changes nothing but pictures, a language file nothing but texts: no "What it does" row about keys
        // (design 2.7).
        if recipe.iconSet != nil || recipe.language != nil { regions.removeAll { if case .points(let group) = $0 { group.kind == .whatItDoes } else { false } } }
        regions.append(.facts(adds(recipe)))
        regions += proposalRegions()
        regions.append(.fileBox(fileBox(recipe, update: false)))
        if source.isProposal { regions.append(.reply(Self.replyField)) }
        let symbol: RecipeReview.Symbol = source.isProposal ? .assistant
            : (recipe.device != nil ? .device : (recipe.iconSet != nil ? .icons : (recipe.language != nil ? .language : .recipe)))
        let title: ReviewKey = source.isProposal ? .titleRecipeFromAssistant : .titleAddRecipe
        var header: [ReviewLine] = []
        if let line = sourceLine { header.append(line) } else {
            let intro: ReviewKey = recipe.device != nil ? .introDeviceRecipe
                : (recipe.iconSet != nil ? .introIconSet : (recipe.language != nil ? .introLanguage : .introAppRecipe))
            header.append([.phrase(ReviewPhrase(intro))])
        }
        let buttons = recipeButtons(points: !points.isEmpty, risky: !recipe.risky.isEmpty)
        return RecipeReview(symbol: symbol, title: title, headerLines: header, queue: nil, regions: regions,
                            footnote: trustNote(!points.isEmpty), buttons: buttons, keyboard: Self.keyboard(buttons, reply: source.isProposal))
    }

    func update(_ recipe: ValidatedRecipe, approved: ValidatedRecipe) -> RecipeReview {
        let owner = Self.owner(recipe)
        let diff = RecipeDiff.between(approved: approved, update: recipe)
        var regions: [ReviewRegion] = []
        let risky = recipe.sensitivePoints.filter { $0.severity == .risky }
        if !risky.isEmpty {
            regions.append(.points(ReviewGroup(kind: .danger, header: ReviewPhrase(.riskyHeader),
                                               rows: risky.map { row($0, owner: owner, isNew: diff.newPoints.contains($0)) })))
        }
        // New points (orange and grey), then the author, then one line for what was approved before.
        var rows = pointRows(Self.readsDeviceFirst(diff.newPoints.filter { $0.severity != .risky }), owner: owner, isNew: { _ in true })
        if diff.authorChanged {
            rows.append(ReviewRow(kind: .authorChanged, mark: .warning, isNew: true,
                                  title: ReviewPhrase(.pointAuthorChanged, ["old": .file(.value(approved.recipe.header.author ?? "")),
                                                                            "new": .file(.value(recipe.recipe.header.author ?? ""))]),
                                  details: []))
        }
        let kept = diff.keptPoints.filter { $0.severity != .risky }
        let stillThere = kept.isEmpty ? [] : [stillThereRow(kept, owner: owner)]
        if rows.isEmpty, risky.contains(where: diff.newPoints.contains) {
            // A new red row: nothing orange is new, but "nothing changed" would be false (frame B11).
            if !stillThere.isEmpty { regions.append(.points(ReviewGroup(kind: .newPoints, header: nil, rows: stillThere))) }
        } else if rows.isEmpty {
            let nothing = ReviewRow(kind: .nothingNew, mark: .info, isNew: false, title: ReviewPhrase(.updateNothingNew), details: [])
            regions.append(.points(ReviewGroup(kind: .whatItDoes, header: ReviewPhrase(.sectionWhatItDoes), rows: [nothing] + stillThere)))
        } else {
            regions.append(.points(ReviewGroup(kind: .newPoints, header: ReviewPhrase(.updateNewHeader), rows: rows + stillThere)))
        }
        regions.append(.facts(changes(diff, approved: approved, update: recipe)))
        let unavailable = diff.commandsRemoved.compactMap { id -> ReviewRow? in
            let count = context.keysUsing(id)
            guard count > 0, let label = approved.app?.commands.first(where: { $0.id == id })?.label else { return nil }
            return ReviewRow(kind: .unavailableKey, mark: .info, isNew: false,
                             title: ReviewPhrase(.updateUnavailableNote, ["count": .count(count), "label": .file(.value(label))]), details: [])
        }
        if !unavailable.isEmpty { regions.append(.points(ReviewGroup(kind: .yourKeys, header: nil, rows: unavailable))) }
        regions += proposalRegions()
        regions.append(.fileBox(fileBox(recipe, update: true)))
        if source.isProposal { regions.append(.reply(Self.replyField)) }

        let line: ReviewLine = [.phrase(ReviewPhrase(.updateRecipeLine, [
            "name": .file(.value(recipe.recipe.header.name)), "old": .file(.value(approved.recipe.header.version ?? "")),
            "new": .file(.value(recipe.recipe.header.version ?? ""))]))]
        let header = (sourceLine.map { [$0] } ?? []) + [line]
        let attention = !recipe.sensitivePoints.isEmpty || diff.authorChanged
        let buttons: ReviewButtons
        if source.isProposal {
            buttons = recipeButtons(points: attention, risky: !risky.isEmpty)
        } else {
            buttons = ReviewButtons(buttons: [.init(key: .keepCurrent, role: .cancel), .init(key: .update, role: .confirm)], escape: .cancel,
                                    defaultButton: attention ? nil : .confirm, confirmDelay: risky.isEmpty ? 1 : 2)
        }
        return RecipeReview(symbol: source.isProposal ? .assistant : .update,
                            title: source.isProposal ? .titleRecipeFromAssistant : .titleUpdateRecipe, headerLines: header, queue: nil,
                            regions: regions, footnote: trustNote(attention), buttons: buttons,
                            keyboard: Self.keyboard(buttons, reply: source.isProposal))
    }

    func layout(_ layout: ValidatedLayout, device: String, scope: LayoutScope) -> RecipeReview {
        let owner = Owner.layout(layout.file, device: device)
        let points = layout.sensitivePoints
        let current = context.currentScreen(device, scope)
        let proposed = ReviewScreen(layout.file)
        let diff = LayoutDiff.between(current: current, proposed: proposed)
        var groups = pointRegions(points, owner: owner, isNew: { _ in false })
        // Red rows stay first; the pictures and the side keys come before the orange points (frame B07).
        var regions: [ReviewRegion] = []
        if case .points(let first) = groups.first, first.kind == .danger { regions.append(groups.removeFirst()) }
        regions.append(.screens(ReviewScreens(nowCaption: .layoutNow, proposedCaption: .layoutProposed, device: device, scope: scope, changes: diff)))
        regions += displayKeyRegions(diff, current: current, proposed: proposed, added: layout.file.joining(context.library()).added)
        let sideRows = sideKeyRows(diff, current: current, proposed: proposed, device: device)
        if !sideRows.isEmpty { regions.append(.points(ReviewGroup(kind: .sideKeys, header: ReviewPhrase(.layoutSideKeys), rows: sideRows))) }
        regions += groups
        regions += proposalRegions()
        if case .file(let name, let arrival) = source {
            regions.append(.fileBox(ReviewFileBox(header: .fileHeader, fields: [
                ReviewField(label: .fileName, lines: [[.file(.value(layout.file.name))]]), fileRow(name, arrival)])))
        }
        if source.isProposal { regions.append(.reply(Self.replyField)) }
        let appValue: ReviewValue = scope.app.map(appValue) ?? .phrase(ReviewPhrase(.anyApp))
        let deviceValue: ReviewValue = context.deviceName(device).map { .system(.make($0)) } ?? .file(.quotedIdentifier(device))
        // A mode's screen says which mode it replaces: its label from the app's recipe, else the id the user stored.
        let question: ReviewLine = if let app = scope.app, let mode = scope.context {
            [.phrase(ReviewPhrase(.layoutQuestionMode, ["app": appValue, "mode": AppModes.addedLabel(mode, forApp: app).map { .file(.value($0)) } ?? .system(.make(AppModes.label(mode, forApp: app))),
                                                        "device": deviceValue]))]
        } else {
            [.phrase(ReviewPhrase(.layoutQuestion, ["app": appValue, "device": deviceValue]))]
        }
        let header = (sourceLine.map { [$0] } ?? []) + [question]
        let risky = !layout.risky.isEmpty
        let buttons = ReviewButtons(buttons: [.init(key: source.isProposal ? .dontReplace : .cancel, role: source.isProposal ? .decline : .cancel),
                                              .init(key: .replace, role: .confirm)],
                                    escape: source.isProposal ? .decline : .cancel, defaultButton: nil,   // a screen decides what keys do: Return never applies one
                                   
                                    confirmDelay: risky ? 2 : 1)
        return RecipeReview(symbol: source.isProposal ? .assistant : .recipe,
                            title: source.isProposal ? .titleScreenFromAssistant : .titleOpenScreen, headerLines: header, queue: nil,
                            regions: regions, footnote: nil, buttons: buttons,
                            keyboard: Self.keyboard(buttons, reply: source.isProposal))
    }

    /// A version 2 file: all the screens of one app. Each screen is a part named by its mode, saying whether it replaces one
    /// of the user's screens or is new, with the version 1 sheet's rows for every display key and side key it changes (its
    /// label, what it did and what it does now, a link of the user's that goes) and its orange points. The points come from
    /// one collector over the whole file: the red rows come first, each once, saying on which screens it sits (a chain can
    /// span screens); the grey notes after the parts, also with their screens. The blocks the file adds to the library
    /// follow, with the points of those no screen uses. No pictures.
    func screenSet(_ set: ValidatedScreenSet, device: String) -> RecipeReview {
        let app = set.file.app
        let owner = Owner.screenSet(set.file, device: device)
        func modeValue(_ mode: String) -> ReviewValue {
            AppModes.addedLabel(mode, forApp: app).map { .file(.value($0)) } ?? .system(.make(AppModes.label(mode, forApp: app)))
        }
        func place(_ index: Int) -> ReviewLine {
            guard let mode = set.file.screens[index].context else { return [.phrase(ReviewPhrase(.layoutSetWhereOwn))] }
            return [.phrase(ReviewPhrase(.layoutSetWhereMode, ["mode": modeValue(mode)]))]
        }
        func placed(_ point: ScreenSetPoint) -> ReviewRow {
            var row = row(point.point, owner: owner, isNew: false)
            row.details += point.screens.map(place)
            return row
        }
        let danger = set.points.filter { $0.point.severity == .risky }.map(placed)
        var parts: [ReviewRegion] = []
        for (index, screen) in set.file.screens.enumerated() {
            let scope = ScreenSetFile.scope(of: screen)
            let current = context.currentScreen(device, scope)
            let replaces = current.map { !$0.blocks.isEmpty || !$0.keys.isEmpty } ?? false
            let proposed = ReviewScreen(screen)
            let diff = LayoutDiff.between(current: current, proposed: proposed)
            let header: ReviewPhrase
            if let mode = scope.context {
                header = ReviewPhrase(replaces ? .layoutSetModeReplaces : .layoutSetModeAdds, ["mode": modeValue(mode)])
            } else {
                header = ReviewPhrase(replaces ? .layoutSetOwnReplaces : .layoutSetOwnAdds)
            }
            var rows = displayKeyRows(diff, current: current, proposed: proposed) + sideKeyRows(diff, current: current, proposed: proposed, device: device)
            if rows.isEmpty { rows.append(ReviewRow(kind: .nothingNew, mark: .info, isNew: false, title: ReviewPhrase(.layoutSetNoChange), details: [])) }
            // An orange point names one key, so it sits on one screen.
            let ordinary = set.points.filter { $0.point.severity == .ordinary && $0.screens == [index] && !$0.library }.map(\.point)
            rows += pointRows(Self.readsDeviceFirst(ordinary), owner: owner, isNew: { _ in false })
            parts.append(.points(ReviewGroup(kind: .part, header: header, rows: rows)))
        }
        // The library: the blocks that join it, and the orange points of those no screen uses.
        var library = libraryRows(set.file.joining(context.library()).added)
        library += pointRows(set.points.filter { $0.point.severity == .ordinary && $0.screens.isEmpty }.map(\.point), owner: owner, isNew: { _ in false })
        if !library.isEmpty { parts.append(.points(ReviewGroup(kind: .library, header: ReviewPhrase(.layoutLibrary), rows: library))) }
        // Grey notes, wherever their keys sit.
        let notes = set.points.filter { $0.point.severity == .note }.map(placed)
        if !notes.isEmpty { parts.append(.points(ReviewGroup(kind: .notes, header: nil, rows: notes))) }

        var regions: [ReviewRegion] = []
        if !danger.isEmpty { regions.append(.points(ReviewGroup(kind: .danger, header: ReviewPhrase(.riskyHeader), rows: danger))) }
        regions += parts
        regions += proposalRegions()
        if case .file(let name, let arrival) = source {
            regions.append(.fileBox(ReviewFileBox(header: .fileHeader, fields: [
                ReviewField(label: .fileName, lines: [[.file(.value(set.file.name))]]), fileRow(name, arrival)])))
        }
        if source.isProposal { regions.append(.reply(Self.replyField)) }
        let deviceValue: ReviewValue = context.deviceName(device).map { .system(.make($0)) } ?? .file(.quotedIdentifier(device))
        var ours = false
        if case .file(_, .builtIn) = source { ours = true }
        let header = (sourceLine.map { [$0] } ?? []) + [[.phrase(ReviewPhrase(.layoutSetQuestion, ["app": appValue(app), "device": deviceValue]))]]
        let buttons = ReviewButtons(buttons: [.init(key: source.isProposal ? .dontReplace : .cancel, role: source.isProposal ? .decline : .cancel),
                                              .init(key: ours ? .addScreens : .replace, role: .confirm)],
                                    escape: source.isProposal ? .decline : .cancel, defaultButton: nil,   // screens decide what keys do
                                    confirmDelay: danger.isEmpty ? 1 : 2)
        return RecipeReview(symbol: source.isProposal ? .assistant : .recipe,
                            title: source.isProposal ? .titleScreensFromAssistant : .titleOpenScreens, headerLines: header, queue: nil,
                            regions: regions, footnote: nil, buttons: buttons, keyboard: Self.keyboard(buttons, reply: source.isProposal))
    }

    /// Every display key the screen changes, with its label and what it does (a key labelled "Save" may send ⌘Q), and every
    /// block it adds to the user's library. None is ever left out.
    func displayKeyRegions(_ diff: LayoutDiff, current: ReviewScreen?, proposed: ReviewScreen, added: [BuiltBlock]) -> [ReviewRegion] {
        var regions: [ReviewRegion] = []
        let keys = displayKeyRows(diff, current: current, proposed: proposed)
        if !keys.isEmpty { regions.append(.points(ReviewGroup(kind: .displayKeys, header: ReviewPhrase(.layoutDisplayKeys), rows: keys))) }
        let joins = libraryRows(added)
        if !joins.isEmpty { regions.append(.points(ReviewGroup(kind: .library, header: ReviewPhrase(.layoutLibrary), rows: joins))) }
        return regions
    }

    /// Every side key a screen changes: its name, what it did and what it does now, and a link of the user's that goes.
    func sideKeyRows(_ diff: LayoutDiff, current: ReviewScreen?, proposed: ReviewScreen, device: String) -> [ReviewRow] {
        diff.sideKeys.map { name in
            // A name the device recipe knows is the app's; any other is the file's, quoted after an app word (F2).
            let known = context.keyName(device, name)
            return ReviewRow(kind: .sideKeyChange, mark: .info, isNew: false,
                             title: ReviewPhrase(known == nil ? .layoutSideKeyChangeUnnamed : .layoutSideKeyChange, [
                                "key": known.map { .system(.make($0)) } ?? .file(.value(name)),
                                "old": .phrase(actionPhrase(current?.keys[name] ?? .builtIn)),
                                "new": .phrase(actionPhrase(proposed.keys[name] ?? .builtIn))]),
                             details: lostLink(current?.keys[name], proposed.keys[name]))
        }
    }

    /// The blocks a file adds to the library, each with what it does.
    func libraryRows(_ added: [BuiltBlock]) -> [ReviewRow] {
        added.map { block in
            ReviewRow(kind: .libraryBlock, mark: .info, isNew: false,
                      title: ReviewPhrase(.layoutLibraryBlock, ["name": .file(.value(block.name)),
                                                                "action": .phrase(actionPhrase(block.action == .builtIn ? .nothing : block.action))]),
                      details: [])
        }
    }

    /// Every display key a screen changes, with its label, what it did and what it does now, and a link of the user's that
    /// goes. None is ever left out.
    func displayKeyRows(_ diff: LayoutDiff, current: ReviewScreen?, proposed: ReviewScreen) -> [ReviewRow] {
        func block(_ key: Int, _ screen: ReviewScreen?) -> Block? { screen?.blocks.first { $0.keys.contains(key) } }
        func does(_ key: Int, _ block: Block?) -> ReviewPhrase {
            guard let block else { return actionPhrase(.nothing) }
            let action = block.action(for: key)
            if action == .builtIn, !Block.reservedKinds.contains(block.kind) {
                return ReviewPhrase(.layoutBlockItself, ["kind": .file(.quotedIdentifier(block.kind))])
            }
            return actionPhrase(action == .builtIn ? .nothing : action)
        }
        return diff.displayKeys.map { key -> ReviewRow in
            let old = block(key, current), new = block(key, proposed)
            var values: [String: ReviewValue] = ["key": .count(key), "old": .phrase(does(key, old)), "new": .phrase(does(key, new))]
            let label = new?.labels[key] ?? new?.built?.label ?? ""
            if !label.isEmpty { values["label"] = .file(.value(label)) }
            return ReviewRow(kind: .displayKeyChange, mark: .info, isNew: false,
                             title: ReviewPhrase(label.isEmpty ? .layoutDisplayKeyChange : .layoutDisplayKeyChangeLabelled, values),
                             details: lostLink(old?.action(for: key), new?.action(for: key)))
        }
    }

    /// The user's own link, in a line of its own, when the key no longer opens it: a new link to the same site would
    /// otherwise read as no change.
    func lostLink(_ old: Action?, _ new: Action?) -> [ReviewLine] {
        guard case .open(let link)? = old, old != new, !LayoutValidator.isAllowedBundleID(link) else { return [] }
        guard case .open(let other)? = new, !LayoutValidator.isAllowedBundleID(other) else {
            return [[.phrase(ReviewPhrase(.layoutLinkGoes, ["link": .file(.link(link))]))]]
        }
        // Two links: shown around the place where they differ, which may be far past where a link is cut.
        let (before, after) = FileText.links(link, other)
        return [[.phrase(ReviewPhrase(.layoutLinkGoes, ["link": .file(before)]))], [.phrase(ReviewPhrase(.layoutLinkNow, ["link": .file(after)]))]]
    }

    // MARK: Parts

    static func owner(_ recipe: ValidatedRecipe) -> Owner {
        switch recipe.recipe {
        case .app(let app): .app(app)
        case .device(let device): .device(device)
        case .icons(let set): .iconSet(set)
        case .language(let language): .language(language)
        }
    }

    /// The point groups of a subject: red first, then orange in the collector's order (or "What it does" when there is
    /// none), then grey notes.
    func pointRegions(_ points: [SensitivePoint], owner: Owner, isNew: (SensitivePoint) -> Bool) -> [ReviewRegion] {
        let risky = points.filter { $0.severity == .risky }
        let ordinary = points.filter { $0.severity == .ordinary }
        let notes = points.filter { $0.severity == .note }
        var regions: [ReviewRegion] = []
        if !risky.isEmpty {
            regions.append(.points(ReviewGroup(kind: .danger, header: ReviewPhrase(.riskyHeader),
                                               rows: risky.map { row($0, owner: owner, isNew: isNew($0)) })))
        }
        if !ordinary.isEmpty {
            let rows = pointRows(Self.readsDeviceFirst(ordinary), owner: owner, isNew: isNew)
            regions.append(.points(ReviewGroup(kind: .attention, header: ReviewPhrase(.sectionAttention, ["count": .count(rows.count)]),
                                               rows: rows)))
        } else if risky.isEmpty {
            let none = ReviewRow(kind: .nothingNeeded, mark: .info, isNew: false, title: ReviewPhrase(.noneTitle),
                                 details: [[.phrase(ReviewPhrase(.noneDetail))]])
            regions.append(.points(ReviewGroup(kind: .whatItDoes, header: ReviewPhrase(.sectionWhatItDoes), rows: [none])))
        }
        if !notes.isEmpty {
            regions.append(.points(ReviewGroup(kind: .notes, header: nil, rows: notes.map { row($0, owner: owner, isNew: isNew($0)) })))
        }
        return regions
    }

    /// The points about the whole recipe first among the ordinary ones: "Reads the device" (ruling 3), then an unknown
    /// driver and a built-in part (frames B13, B14); the rest in the collector's order.
    static func readsDeviceFirst(_ points: [SensitivePoint]) -> [SensitivePoint] {
        func rank(_ point: SensitivePoint) -> Int {
            switch point {
            case .replacesBuiltIn: -1
            case .readsDevice: 0
            case .unknownDriver: 1
            case .usesBuiltInPart, .takesIconPrefix, .changesAppTexts, .changesBuiltInTexts, .receivesMotionInBackground: 2
            default: 3
            }
        }
        return points.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// More than this many keystrokes to one app (or keys opening one app) make one row (design 2.2, ruling on B6).
    static let groupAbove = 3

    /// The rows of orange or grey points: points of one kind aimed at one app are one row when there are more than three
    /// of them (at the place of the first), each key on a line under it. Red points never come here.
    func pointRows(_ points: [SensitivePoint], owner: Owner, isNew: (SensitivePoint) -> Bool) -> [ReviewRow] {
        func groupKey(_ point: SensitivePoint) -> String? {
            switch point {
            case .keystrokeToOtherApp(_, _, let target): "keys " + target.lowercased() + (isNew(point) ? " new" : "")
            case .opens(_, let thing): "opens " + thing.lowercased() + (isNew(point) ? " new" : "")
            default: nil
            }
        }
        var members: [String: [SensitivePoint]] = [:]
        for point in points { if let key = groupKey(point) { members[key, default: []].append(point) } }
        var done = Set<String>()
        var rows: [ReviewRow] = []
        for point in points {
            guard let key = groupKey(point), let group = members[key], group.count > Self.groupAbove else {
                rows.append(row(point, owner: owner, isNew: isNew(point))); continue
            }
            guard done.insert(key).inserted else { continue }
            rows.append(groupedRow(group, owner: owner, isNew: isNew(point)))
        }
        return rows
    }

    /// One row for several keystrokes to one app, or several keys that open one app.
    func groupedRow(_ group: [SensitivePoint], owner: Owner, isNew: Bool) -> ReviewRow {
        var details: [ReviewLine] = []
        var target = ""
        var opens = false
        for point in group {
            switch point {
            case .keystrokeToOtherApp(let command, let keys, let app):
                target = app
                details.append([.phrase(keySends(command, keys, owner: owner))])
            case .opens(let command, let thing):
                target = thing; opens = true
                details.append([.phrase(keyDetail(command, owner: owner))])
            default: break
            }
        }
        let title = ReviewPhrase(opens ? .pointOpensAppGrouped : .pointKeystrokesGrouped, ["app": appValue(target), "count": .count(group.count)])
        return ReviewRow(kind: opens ? .opensApp : .keystrokeToOtherApp, mark: .warning, isNew: isNew, title: title, details: details)
    }

    /// The assistant's message box, for a proposal.
    func proposalRegions() -> [ReviewRegion] {
        guard case .proposal(_, _, let message) = source else { return [] }
        return [.assistantMessage(header: .assistantHeader, message: .message(message))]
    }

    var sourceLine: ReviewLine? {
        guard case .proposal(_, let client, _) = source else { return nil }
        return [.phrase(ReviewPhrase(.sourceAssistant, ["client": .file(.client(client))]))]
    }

    static let replyField = ReviewReplyField(label: .replyLabel, placeholder: .replyPlaceholder, limit: ReviewReply.limit)

    /// The trust note: a file with any point. A proposal names its source in its own line instead (frames B06, B07).
    func trustNote(_ points: Bool) -> ReviewKey? {
        if case .file = source, points { return .trustNote }
        return nil
    }

    func recipeButtons(points: Bool, risky: Bool) -> ReviewButtons {
        let decline: ReviewButtons.Button = source.isProposal ? .init(key: .dontAdd, role: .decline) : .init(key: .cancel, role: .cancel)
        return ReviewButtons(buttons: [decline, .init(key: .addRecipe, role: .confirm)], escape: decline.role,
                             defaultButton: points ? nil : .confirm, confirmDelay: risky ? 2 : 1)
    }

    static func keyboard(_ buttons: ReviewButtons, reply: Bool) -> ReviewKeyboard {
        ReviewKeyboard(escape: buttons.escape, returnKey: buttons.defaultButton, replyFieldTakesFirstEscape: reply)
    }

    func appValue(_ bundleID: String) -> ReviewValue { .app(ReviewApp(bundleID: bundleID, name: context.appName(bundleID))) }

    /// The built-in app recipe `id` for `app`, from the loaded recipes (the context's, else the registry in use); nil when
    /// none is: then the file replaces nothing.
    func replacedBuiltIn(_ id: String, app: String) -> AppRecipe? {
        let found = context.loadedRecipe(id) ?? RecipeRegistry.current.recipe(id: id)
        guard let found, found.source == .builtIn, let recipe = found.app, recipe.app == app else { return nil }
        return recipe
    }

    /// "“Home”, “Grip”, … and 2 more": all names up to six, else the first five and the count of the rest.
    ///
    /// For the view (the designer's fit check): five quoted names often do not fit one line of a 560-point sheet. The
    /// view cuts the list itself with "…" and keeps "and N more" visible after it.
    static func names(_ names: [String]) -> ReviewLine {
        if names.count <= allNamesUpTo { return [.list(names.map { .file(.value($0)) }, .comma)] }
        return [.list(names.prefix(shownNames).map { .file(.value($0)) }, .comma),
                .phrase(ReviewPhrase(.addsAndMore, ["count": .count(names.count - shownNames)]))]
    }

    // MARK: What it adds

    func adds(_ recipe: ValidatedRecipe) -> ReviewFacts {
        var fields: [ReviewField] = []
        switch recipe.recipe {
        case .app(let app):
            let name = context.appName(app.app)
            fields.append(ReviewField(label: .addsForApp, lines: [name == nil
                ? [.file(.identifier(app.app)), .phrase(ReviewPhrase(.addsNotInstalled))]
                : [.system(.make(name!)), .file(.identifier(app.app))]]))
            // The names, then what each command does in app words (F1: not only its label).
            fields.append(ReviewField(label: .addsCommands, lines: app.commands.isEmpty ? [[.phrase(ReviewPhrase(.addsNone))]]
                : [[.count(app.commands.count)] + Self.names(app.commands.map(\.label))] + app.commands.map {
                    [.phrase(ReviewPhrase(.addsCommandDoes, ["label": .file(.value($0.label)), "action": .phrase(runPhrase($0.run, ownApp: app.app))]))]
                }))
            if !app.blocks.isEmpty {
                let items: [ReviewValue] = app.blocks.map { block in
                    let keys = block.sizes.max() ?? 1
                    return .list([.file(.value(block.label)),
                                  .phrase(ReviewPhrase(.addsBlockKeys, ["count": .count(keys)]))], .plain)
                }
                fields.append(ReviewField(label: .addsBlocks, lines: [[.count(app.blocks.count), .list(items, .comma)]]))
            }
            fields += streamFacts(app)
            // Only when the recipe brings a screen (ruling 4).
            if let screen = app.screen {
                fields.append(ReviewField(label: .addsScreen, lines: [[.phrase(ReviewPhrase(.addsScreenOnKey, ["key": .file(.identifier(screen.key))]))]]))
            }
        case .language(let language):
            fields += languageFacts(language)
        case .icons(let set):
            fields.append(ReviewField(label: .addsPrefix, lines: [[.file(.quotedIdentifier(set.prefix))]]))
            fields.append(ReviewField(label: .addsIcons, lines: [set.icons.isEmpty ? [.phrase(ReviewPhrase(.addsNone))]
                : [.count(set.icons.count)] + Self.names(set.icons.map(\.name))]))
        case .device(let device):
            fields.append(ReviewField(label: .addsDevice, lines: [[.phrase(Self.ids(device.match))]]))
            // The names, then every key that does something by default and every pair, in app words (F1): a keystroke to
            // the app in front is no sensitive point, but the user sees it here.
            let doing = device.keys.filter { $0.defaultAction != .builtIn && $0.defaultAction != .nothing }
            fields.append(ReviewField(label: .addsKeys, lines: device.keys.isEmpty ? [[.phrase(ReviewPhrase(.addsNone))]]
                : [[.count(device.keys.count)] + Self.names(device.keys.map(\.label))] + doing.map {
                    [.phrase(ReviewPhrase(.addsKeyDoes, ["label": .file(.value($0.label)), "action": .phrase(actionPhrase($0.defaultAction))]))]
                }))
            if !device.pairs.isEmpty {
                fields.append(ReviewField(label: .addsPairs, lines: device.pairs.map { pair in
                    [.phrase(ReviewPhrase(.addsPairDoes, ["first": .file(.value(device.key(pair.first)?.label ?? pair.first)),
                                                         "second": .file(.value(device.key(pair.second)?.label ?? pair.second)),
                                                         "action": .phrase(actionPhrase(pair.run))]))]
                }))
            }
            let has = device.has
            var parts: [ReviewKey] = []
            if !device.keys.isEmpty { parts.append(.capabilityKeys) }
            if has.screen != nil { parts.append(.capabilityScreen) }
            if has.cap != nil { parts.append(.capabilityCap) }
            if has.wheel { parts.append(.capabilityWheel) }
            if has.pointer { parts.append(.capabilityPointer) }
            if !has.lights.isEmpty { parts.append(.capabilityLights) }
            if has.battery { parts.append(.capabilityBattery) }
            var lacks: [ReviewKey] = []
            if has.screen == nil { lacks.append(.capabilityNoScreen) }
            if has.cap == nil { lacks.append(.capabilityNoCap) }
            var line: ReviewLine = [parts.isEmpty ? .phrase(ReviewPhrase(.addsNone)) : .list(parts.map { .phrase(ReviewPhrase($0)) }, .dot)]
            if !lacks.isEmpty { line.append(.phrase(ReviewPhrase(.addsLacks, ["parts": .list(lacks.map { .phrase(ReviewPhrase($0)) }, .comma)]))) }
            fields.append(ReviewField(label: .addsHas, lines: [line]))
            fields.append(ReviewField(label: .addsDrawing, lines: [device.drawings.isEmpty ? [.phrase(ReviewPhrase(.addsNone))]
                : [.phrase(ReviewPhrase(.addsDrawingValue, ["count": .count(device.drawings.count),
                                                            "keys": .count(device.drawings.reduce(0) { $0 + $1.keys.count })]))]]))
            fields.append(ReviewField(label: .addsSettings, lines: [[.phrase(ReviewPhrase(.addsStoredAs,
                                                                                         ["key": .file(.quotedIdentifier(device.settingsKey))]))]]))
        }
        if let field = ownTranslations(recipe.recipe) { fields.append(field) }
        if let field = overrides(of: recipe.recipe) { fields.append(field) }
        return ReviewFacts(header: .sectionWhatItAdds, fields: fields)
    }

    /// The device's USB ids in app words, with its usage page and usage when it names them.
    static func ids(_ match: DeviceRecipe.Match) -> ReviewPhrase {
        let base: [String: ReviewValue] = ["vendor": .hex(match.vendorID), "product": .hex(match.productID)]
        guard let page = match.usagePage else { return ReviewPhrase(.addsDeviceIDsNoPage, base) }
        guard let usage = match.usage else { return ReviewPhrase(.addsDeviceIDs, base.merging(["page": .hex(page)]) { $1 }) }
        return ReviewPhrase(.addsDeviceIDsUsage, base.merging(["page": .hex(page), "usage": .hex(usage)]) { $1 })
    }

    // MARK: What changes

    func changes(_ diff: RecipeDiff, approved: ValidatedRecipe, update: ValidatedRecipe) -> ReviewFacts {
        var fields: [ReviewField] = []
        let noChange: ReviewLine = [.phrase(ReviewPhrase(.diffNoChange))]
        func count(_ n: Int, device: Bool) -> ReviewValue {
            if device { return .phrase(ReviewPhrase(.diffKeyCount, ["count": .count(n)])) }
            return .phrase(ReviewPhrase(.diffCommandCount, ["count": .count(n)]))
        }
        switch (approved.recipe, update.recipe) {
        case (.language, .language):
            fields += languageChanges(diff, approved: approved.language, update: update.language)
            if diff.otherChanged { fields.append(ReviewField(label: .diffAlso, lines: [[.phrase(ReviewPhrase(.diffOtherDetails))]])) }
        case (.icons, .icons):
            func count(_ n: Int) -> ReviewValue {
                .phrase(ReviewPhrase(.diffIconCount, ["count": .count(n)]))
            }
            fields.append(ReviewField(label: .diffAdded, lines: [diff.iconsAdded.isEmpty ? noChange : [count(diff.iconsAdded.count)] + Self.names(diff.iconsAdded)]))
            fields.append(ReviewField(label: .diffRemoved, lines: [diff.iconsRemoved.isEmpty ? noChange : [count(diff.iconsRemoved.count)] + Self.names(diff.iconsRemoved)]))
            fields.append(ReviewField(label: .diffChanged, lines: [diff.iconsChanged.isEmpty ? noChange
                : [count(diff.iconsChanged.count)] + Self.names(diff.iconsChanged.map(\.id))]))
            var also: [ReviewLine] = []
            if diff.prefixChanged, let before = approved.iconSet, let after = update.iconSet {
                also.append([.phrase(ReviewPhrase(.diffPrefixChanged, ["old": .file(.quotedIdentifier(before.prefix)), "new": .file(.quotedIdentifier(after.prefix))]))])
            }
            if diff.otherChanged { also.append([.phrase(ReviewPhrase(.diffOtherDetails))]) }
            if !also.isEmpty { fields.append(ReviewField(label: .diffAlso, lines: also)) }
        case (.device(let before), .device(let after)):
            let label = { (recipe: DeviceRecipe, id: String) in recipe.key(id)?.label ?? id }
            fields.append(ReviewField(label: .diffAdded, lines: [diff.keysAdded.isEmpty ? noChange
                : [count(diff.keysAdded.count, device: true)] + Self.names(diff.keysAdded.map { label(after, $0) })]))
            fields.append(ReviewField(label: .diffRemoved, lines: [diff.keysRemoved.isEmpty ? noChange
                : [count(diff.keysRemoved.count, device: true)] + Self.names(diff.keysRemoved.map { label(before, $0) })]))
            var changed: [ReviewLine] = diff.keysChanged.isEmpty ? [noChange] : [[count(diff.keysChanged.count, device: true)]]
            for change in diff.keysChanged {
                guard let old = before.key(change.id), let new = after.key(change.id) else { continue }
                let label = ReviewValue.file(.value(new.label))
                if change.label { changed.append([.phrase(ReviewPhrase(.diffKeyRenamed, ["old": .file(.value(old.label)), "new": label]))]) }
                if old.defaultAction != new.defaultAction {
                    changed.append([.phrase(ReviewPhrase(.diffKeyChangedAction, ["label": label, "old": .phrase(actionPhrase(old.defaultAction)),
                                                                                 "new": .phrase(actionPhrase(new.defaultAction))]))])
                } else if change.action {
                    changed.append([.phrase(ReviewPhrase(.diffKeyWorksDifferently, ["label": label]))])
                }
            }
            fields.append(ReviewField(label: .diffChanged, lines: changed))
            let keyLabel = { (recipe: DeviceRecipe, id: String) in ReviewValue.file(.value(recipe.key(id)?.label ?? id)) }
            func pairValues(_ recipe: DeviceRecipe, _ id: String) -> (ReviewValue, ReviewValue, DeviceRecipe.Pair?) {
                let pair = recipe.pairs.first { "\($0.first)+\($0.second)" == id }
                let parts = id.split(separator: "+").map(String.init)
                return (keyLabel(recipe, pair?.first ?? parts.first ?? id), keyLabel(recipe, pair?.second ?? parts.last ?? id), pair)
            }
            var pairs: [ReviewLine] = []
            for id in diff.pairsAdded {
                let (first, second, pair) = pairValues(after, id)
                pairs.append([.phrase(ReviewPhrase(.diffPairAdded, ["first": first, "second": second, "action": .phrase(actionPhrase(pair?.run ?? .nothing))]))])
            }
            for id in diff.pairsRemoved {
                let (first, second, _) = pairValues(before, id)
                pairs.append([.phrase(ReviewPhrase(.diffPairRemoved, ["first": first, "second": second]))])
            }
            for id in diff.pairsChanged {
                let (first, second, pair) = pairValues(after, id)
                let old = before.pairs.first { "\($0.first)+\($0.second)" == id }
                pairs.append([.phrase(ReviewPhrase(.diffPairChanged, ["first": first, "second": second,
                                                                      "old": .phrase(actionPhrase(old?.run ?? .nothing)),
                                                                      "new": .phrase(actionPhrase(pair?.run ?? .nothing))]))])
            }
            if !pairs.isEmpty { fields.append(ReviewField(label: .diffPairs, lines: pairs)) }
            var also: [ReviewLine] = []
            if diff.matchChanged {
                also.append([.phrase(ReviewPhrase(.diffMatchChanged, ["old": .phrase(Self.ids(before.match)), "new": .phrase(Self.ids(after.match))]))])
            }
            if diff.driverChanged {
                also.append([.phrase(ReviewPhrase(.diffDriverChanged, ["old": .file(.value(before.driver ?? "")), "new": .file(.value(after.driver ?? ""))]))])
            }
            if diff.capabilitiesChanged { also.append([.phrase(ReviewPhrase(.diffCapabilitiesChanged))]) }
            if diff.inputChanged { also.append([.phrase(ReviewPhrase(.diffInputChanged))]) }
            if diff.otherChanged { also.append([.phrase(ReviewPhrase(.diffOtherDetails))]) }
            if !also.isEmpty { fields.append(ReviewField(label: .diffAlso, lines: also)) }
        default:
            let before = approved.app, after = update.app
            let label = { (recipe: AppRecipe?, id: String) in recipe?.commands.first { $0.id == id }?.label ?? id }
            fields.append(ReviewField(label: .diffAdded, lines: [diff.commandsAdded.isEmpty ? noChange
                : [count(diff.commandsAdded.count, device: false)] + Self.names(diff.commandsAdded.map { label(after, $0) })]))
            fields.append(ReviewField(label: .diffRemoved, lines: [diff.commandsRemoved.isEmpty ? noChange
                : [count(diff.commandsRemoved.count, device: false)] + Self.names(diff.commandsRemoved.map { label(before, $0) })]))
            var changed: [ReviewLine] = diff.commandsChanged.isEmpty ? [noChange] : [[count(diff.commandsChanged.count, device: false)]]
            for change in diff.commandsChanged {
                guard let old = before?.commands.first(where: { $0.id == change.id }),
                      let new = after?.commands.first(where: { $0.id == change.id }) else { continue }
                let oldAction: Action? = if case .action(let a) = old.run { a } else { nil }
                let newAction: Action? = if case .action(let a) = new.run { a } else { nil }
                changed += changeLines(change, oldLabel: old.label, newLabel: new.label, old: .phrase(runPhrase(old.run, ownApp: before?.app)),
                                       new: .phrase(runPhrase(new.run, ownApp: after?.app)), oldAction: oldAction, newAction: newAction)
            }
            fields.append(ReviewField(label: .diffChanged, lines: changed))
            var blocks: [ReviewLine] = []
            let blockLabel = { (recipe: AppRecipe?, kind: String) in recipe?.blocks.first { $0.kind == kind }?.label ?? kind }
            blocks += diff.blocksAdded.map { [.phrase(ReviewPhrase(.diffBlockAdded, ["label": .file(.value(blockLabel(after, $0)))]))] }
            blocks += diff.blocksRemoved.map { [.phrase(ReviewPhrase(.diffBlockRemoved, ["label": .file(.value(blockLabel(before, $0)))]))] }
            blocks += diff.blocksChanged.map { [.phrase(ReviewPhrase(.diffBlockChanged, ["label": .file(.value(blockLabel(after, $0.id)))]))] }
            fields.append(ReviewField(label: .diffBlocks, lines: blocks.isEmpty ? [noChange] : blocks))
            var also: [ReviewLine] = []
            if diff.appChanged, let before, let after {
                also.append([.phrase(ReviewPhrase(.diffAppChanged, ["old": appValue(before.app), "new": appValue(after.app)]))])
            }
            if diff.providerChanged { also.append([.phrase(ReviewPhrase(.diffProviderChanged))]) }
            if diff.screenChanged { also.append([.phrase(ReviewPhrase(.diffScreenChanged))]) }
            also += streamChanges(diff, after: after)
            if diff.otherChanged { also.append([.phrase(ReviewPhrase(.diffOtherDetails))]) }
            if !also.isEmpty { fields.append(ReviewField(label: .diffAlso, lines: also)) }
        }
        if let field = translationChanges(diff, approved: approved.recipe, update: update.recipe) { fields.append(field) }
        if let field = overrides(of: update.recipe) { fields.append(field) }
        return ReviewFacts(header: .sectionWhatChanges, fields: fields)
    }

    /// One command's or key's change, in app words: renamed, what it runs, its icon.
    func changeLines(_ change: RecipeDiff.Change, oldLabel: String, newLabel: String, old: ReviewValue, new: ReviewValue,
                     oldAction: Action?, newAction: Action?) -> [ReviewLine] {
        var lines: [ReviewLine] = []
        let label = ReviewValue.file(.value(newLabel))
        if change.label { lines.append([.phrase(ReviewPhrase(.diffRenamed, ["old": .file(.value(oldLabel)), "new": label]))]) }
        if change.action {
            if case .keystroke(let a, .app(let appA))? = oldAction, case .keystroke(let b, .app(let appB))? = newAction, appA == appB {
                lines.append([.phrase(ReviewPhrase(.diffChangedRun, ["label": label, "old": .shortcut(of: a), "new": .shortcut(of: b),
                                                                     "app": appValue(appA)]))])
            } else {
                lines.append([.phrase(ReviewPhrase(.diffChangedAction, ["label": label, "old": old, "new": new]))])
            }
        }
        if change.icon { lines.append([.phrase(ReviewPhrase(.diffIconChanged, ["label": label]))]) }
        return lines
    }

    // MARK: The file box

    func fileBox(_ recipe: ValidatedRecipe, update: Bool) -> ReviewFileBox {
        let header = recipe.recipe.header
        var fields: [ReviewField] = [ReviewField(label: .fileName, lines: [[.file(.value(header.name))]])]
        if !update, let version = header.version { fields.append(ReviewField(label: .fileVersion, lines: [[.file(.value(version))]])) }
        if let device = recipe.device { fields.append(ReviewField(label: .fileBrand, lines: [[.file(.value(device.brand))]])) }
        if let author = header.author {
            fields.append(ReviewField(label: .fileAuthor, lines: [[.file(.value(author)), .phrase(ReviewPhrase(.fileAuthorClaim))]]))
        }
        fields.append(ReviewField(label: .fileLicence, lines: [[header.license.map { .file(.value($0)) } ?? .phrase(ReviewPhrase(.fileNoLicence))]]))
        if let app = recipe.app, !app.summary.isEmpty { fields.append(ReviewField(label: .fileAbout, lines: [[.file(.value(app.summary))]])) }
        if let basedOn = recipe.language?.basedOn { fields.append(ReviewField(label: .fileBasedOn, lines: [[.file(.value(basedOn))]])) }
        // An icon set's source: quoted file text, never a link.
        if let source = recipe.iconSet?.source { fields.append(ReviewField(label: .fileSource, lines: [[.file(.value(source))]])) }
        if case .file(let name, let arrival) = source { fields.append(fileRow(name, arrival)) }
        return ReviewFileBox(header: source.isProposal ? .fileHeaderProposal : .fileHeader, fields: fields)
    }

    func fileRow(_ name: String, _ arrival: ReviewSource.Arrival) -> ReviewField {
        let how: ReviewKey = switch arrival {
        case .finder: .arrivalFinder
        case .dropped: .arrivalDropped
        case .folder: .arrivalFolder
        case .addDevice: .arrivalAddDevice
        case .builtIn: .arrivalBuiltIn
        }
        return ReviewField(label: .fileFile, lines: [[.file(.fileName(name)), .phrase(ReviewPhrase(.fileSeparator)), .phrase(ReviewPhrase(how))]])
    }

    // MARK: Refusals

    /// A refusal as a key with its values: the table's sentence when it has one, else the code, the field and the refused
    /// value (quoted). Never the validator's English with file text inside.
    static func phrase(for error: RecipeError) -> ReviewPhrase {
        switch error {
        case .badValue("app", let value): return ReviewPhrase(.errorAppNotAllowed, ["value": .file(.value(value))])
        case .newerVersion(let version): return ReviewPhrase(.errorNewerFormat, ["format": .count(version)])
        case .unknownKind(let kind) where error.isNewerKind: return ReviewPhrase(.errorNewerKind, ["kind": .file(.value(kind))])
        default: return generic(code: error.code, path: error.path, value: excerpt(of: error))
        }
    }

    static func phrase(for error: LayoutFile.ReadError) -> ReviewPhrase {
        switch error {
        case .refused(let inner): phrase(for: inner)
        case .otherDevice(let device): generic(code: error.code, path: error.path, value: device)
        case .notALayout, .newerVersion: generic(code: error.code, path: error.path, value: nil)
        }
    }

    static func generic(code: String, path: String?, value: String?) -> ReviewPhrase {
        let code = ReviewValue.system(.make(code))
        guard let path else { return ReviewPhrase(.refusedGenericWhole, ["code": code]) }
        guard let value else { return ReviewPhrase(.refusedGeneric, ["code": code, "path": .file(.identifier(path))]) }
        return ReviewPhrase(.refusedGenericValue, ["code": code, "path": .file(.identifier(path)), "value": .file(.value(value))])
    }

    /// The file's own value a refusal is about, if it names one.
    static func excerpt(of error: RecipeError) -> String? {
        switch error {
        case .unknownKind(let value), .badID(let value), .reservedID(let value), .badValue(_, let value), .outsideModule(let value, _, _),
             .duplicate(let value, _), .badRun(let value, _), .badOpen(let value, _), .alreadyLoaded(let value, _),
             .reservedSettingsKey(let value), .readsKeyboardOrMouse(let value), .readsProtectedDevice(let value), .appleDevice(let value):
            value
        case .badBlockKeys(_, let reason), .badDevice(_, let reason): reason
        default: nil
        }
    }
}

// MARK: - Rows

extension Builder {
    /// The row of one sensitive point.
    func row(_ point: SensitivePoint, owner: Owner, isNew: Bool) -> ReviewRow {
        func make(_ kind: ReviewRow.Kind, _ mark: ReviewRow.Mark, _ title: ReviewPhrase, _ details: [ReviewLine]) -> ReviewRow {
            ReviewRow(kind: kind, mark: mark, isNew: isNew, title: title, details: details)
        }
        switch point {
        case .canPasteAndRun(let target, let steps):
            let browser = RiskyTargets.app(target)?.category == .browser
            let title = ReviewPhrase(browser ? .riskyOpenAddressTitle : .riskyPasteAndRunTitle, ["app": appValue(target)])
            let roles = steps.map { RiskyTargets.role(of: $0.keys) }
            var details: [ReviewLine]
            if !browser, steps.count == 2, roles == [.paste, .run] || roles == [.run, .paste], steps.allSatisfy({ labelled($0.command, owner: owner) }) {
                let paste = roles[0] == .paste ? steps[0] : steps[1], run = roles[0] == .paste ? steps[1] : steps[0]
                details = [[.phrase(ReviewPhrase(.riskyPasteAndRunKeys, [
                    "pasteLabel": label(paste.command, owner: owner), "pasteShortcut": .shortcut(of: paste.keys),
                    "runLabel": label(run.command, owner: owner), "runShortcut": .shortcut(of: run.keys)]))]]
            } else {
                details = steps.map { [.phrase(keySends($0.command, $0.keys, owner: owner, chain: true))] }
            }
            details.append([.phrase(ReviewPhrase(browser ? .riskyOpenAddressWhy : .riskyPasteAndRunWhy))])
            return make(browser ? .openAddress : .pasteAndRun, .risky, title, details)
        case .typesIntoRiskyApp(let command, let keys, let target):
            let why: ReviewKey = switch RiskyTargets.app(target)?.category {
            case .security: .riskyWhySecurity
            case .remoteControl: .riskyWhyRemoteControl
            case .deletesFiles: .riskyWhyDeletesFiles
            case .browser: .riskyWhyBrowser
            case .runsCommands, .hasTerminal, nil: .riskyWhyRunsCommands
            }
            return make(.typesIntoRiskyApp, .risky, ReviewPhrase(.riskyTypesIntoTitle, ["app": appValue(target), "shortcut": .shortcut(of: keys)]),
                        [[.phrase(keyDetail(command, owner: owner))], [.phrase(ReviewPhrase(why))]])
        case .keystrokeToOtherApp(let command, let keys, let target):
            let key: ReviewKey = if case .app = owner { .pointKeystrokeOtherApp } else { .pointKeystrokeToApp }
            return make(.keystrokeToOtherApp, .warning, ReviewPhrase(key, ["shortcut": .shortcut(of: keys), "app": appValue(target)]),
                        [[.phrase(keyDetail(command, owner: owner))]])
        case .opens(let command, let thing):
            return make(.opensApp, .warning, ReviewPhrase(.pointOpensApp, ["app": appValue(thing)]), [[.phrase(keyDetail(command, owner: owner))]])
        case .opensLink(let command, let link, let host, let encrypted):
            return make(.opensLink, .warning, ReviewPhrase(encrypted ? .pointOpensWebPage : .pointOpensWebPageUnencrypted, ["host": .host(of: host, in: link)]),
                        [[.file(.link(link))], [.phrase(keyDetail(command, owner: owner))]])
        case .startsEmail(let command, let address):
            return make(.startsEmail, .warning, ReviewPhrase(.pointStartsEmail, ["address": .file(.value(address))]),
                        [[.phrase(keyDetail(command, owner: owner))]])
        case .systemAction(let command, let action):
            let key: ReviewKey = switch action {
            case .lockMac: .pointLocksMac
            case .sleepDisplay: .pointSleepsDisplay
            case .handBack: .pointHandsBack
            }
            return make(.systemAction, .warning, ReviewPhrase(key), [[.phrase(keyDetail(command, owner: owner))]])
        case .readsDevice(let match):
            guard case .device(let device) = owner else {
                return make(.readsDevice, .warning, ReviewPhrase(.pointReadsDevice, ["ids": .file(.value(match))]), [])
            }
            let ids = ReviewValue.deviceIDs(vendor: device.match.vendorID, product: device.match.productID)
            let detail = context.connectedDevice(device.match).map { ReviewPhrase(.pointReadsDeviceConnected, ["name": .file(.value($0))]) }
                ?? ReviewPhrase(.pointReadsDeviceNotConnected)
            return make(.readsDevice, .warning, ReviewPhrase(.pointReadsDevice, ["ids": ids]), [[.phrase(detail)]])
        case .unknownDriver(let name):
            return make(.unknownDriver, .warning, ReviewPhrase(.pointUnknownDriver, ["name": .file(.value(name))]),
                        [[.phrase(ReviewPhrase(.pointUnknownDriverDetail))]])
        case .replacesBuiltIn(let id, let app):
            // The replaced recipe by its own (shipped) name and app, never a name the file chose (security review,
            // 2026-12-20). A `replaces` that names no built-in recipe for this app replaces nothing: it is set aside.
            guard let builtIn = replacedBuiltIn(id, app: app) else {
                return make(.replacesBuiltIn, .warning, ReviewPhrase(.pointReplacesNothing, ["id": .file(.identifier(id))]), [])
            }
            return make(.replacesBuiltIn, .warning,
                        ReviewPhrase(.pointReplacesBuiltIn, ["recipe": .system(.make(builtIn.shownName())), "app": appValue(builtIn.app)]),
                        [[.phrase(ReviewPhrase(.pointReplacesBuiltInDetail))]])
        case .usesBuiltInPart(let provider):
            return make(.usesBuiltInPart, .warning, ReviewPhrase(.pointUsesBuiltInPart, ["provider": .file(.value(provider))]), [])
        case .changesBuiltInTexts(let recipe):
            return make(.changesBuiltInTexts, .warning, ReviewPhrase(.pointChangesBuiltInTexts, ["recipe": .file(.identifier(recipe))]),
                        [[.phrase(ReviewPhrase(.pointChangesBuiltInTextsDetail))]])
        case .changesAppTexts(let language):
            return make(.changesAppTexts, .warning, ReviewPhrase(.pointChangesAppTexts, ["language": .file(.quotedIdentifier(language))]),
                        [[.phrase(ReviewPhrase(.pointChangesAppTextsDetail))]])
        case .receivesMotionInBackground(let app):
            return make(.receivesMotionInBackground, .warning, ReviewPhrase(.pointMotionInBackground, ["app": appValue(app)]),
                        [[.phrase(ReviewPhrase(.pointMotionInBackgroundDetail))]])
        case .takesIconPrefix(let prefix):
            return make(.takesIconPrefix, .warning, ReviewPhrase(.pointTakesIconPrefix, ["prefix": .file(.quotedIdentifier(prefix))]),
                        [[.phrase(ReviewPhrase(.pointTakesIconPrefixDetail))]])
        case .pasteAndRunInFront(let steps):
            return make(.pasteAndRunInFront, .none, ReviewPhrase(.noteFrontPasteRun),
                        steps.map { [.phrase(keySends($0.command, $0.keys, owner: owner, chain: true))] })
        }
    }

    /// "Still there: sends ⌘K to Safari (1 key), locks the Mac (1 key)": points approved before, grouped by what they say.
    func stillThereRow(_ points: [SensitivePoint], owner: Owner) -> ReviewRow {
        var order: [ReviewPhrase] = []
        var counts: [ReviewPhrase: Int] = [:]
        for point in points {
            guard let short = shortForm(point, owner: owner) else { continue }
            if counts[short] == nil { order.append(short) }
            counts[short, default: 0] += point.keyCount
        }
        let items: [ReviewValue] = order.map { short in
            if [.shortMotionInBackground, .shortChangesAppTexts, .shortChangesBuiltInTexts, .shortReplacesBuiltIn].contains(short.key) { return .phrase(short) }   // about the whole file, not a key
            return .phrase(ReviewPhrase(.shortKeyCount, ["point": .phrase(short), "count": .count(counts[short]!)]))
        }
        return ReviewRow(kind: .stillThere, mark: .none, isNew: false, title: ReviewPhrase(.updateStillThere, ["points": .list(items, .comma)]), details: [])
    }

    /// The short form of an approved point; nil for a red one (those stay full rows).
    func shortForm(_ point: SensitivePoint, owner: Owner) -> ReviewPhrase? {
        switch point {
        case .canPasteAndRun, .typesIntoRiskyApp: nil
        case .keystrokeToOtherApp(_, let keys, let target): ReviewPhrase(.shortSendsTo, ["shortcut": .shortcut(of: keys), "app": appValue(target)])
        case .opens(_, let thing): ReviewPhrase(.shortOpensApp, ["app": appValue(thing)])
        case .opensLink(_, let link, let host, _): ReviewPhrase(.shortOpensWebPage, ["host": .host(of: host, in: link)])
        case .startsEmail(_, let address): ReviewPhrase(.shortStartsEmail, ["address": .file(.value(address))])
        case .systemAction(_, .lockMac): ReviewPhrase(.shortLocksMac)
        case .systemAction(_, .sleepDisplay): ReviewPhrase(.shortSleepsDisplay)
        case .systemAction(_, .handBack): ReviewPhrase(.shortHandsBack)
        case .readsDevice(let match):
            if case .device(let device) = owner {
                ReviewPhrase(.shortReadsDevice, ["ids": .deviceIDs(vendor: device.match.vendorID, product: device.match.productID)])
            } else {
                ReviewPhrase(.shortReadsDevice, ["ids": .file(.value(match))])
            }
        case .unknownDriver(let name): ReviewPhrase(.shortUnknownDriver, ["name": .file(.value(name))])
        case .replacesBuiltIn(_, let app): ReviewPhrase(.shortReplacesBuiltIn, ["app": appValue(app)])
        case .usesBuiltInPart(let provider): ReviewPhrase(.shortUsesBuiltInPart, ["provider": .file(.value(provider))])
        case .changesBuiltInTexts(let recipe): ReviewPhrase(.shortChangesBuiltInTexts, ["recipe": .file(.identifier(recipe))])
        case .changesAppTexts: ReviewPhrase(.shortChangesAppTexts)
        case .takesIconPrefix(let prefix): ReviewPhrase(.shortTakesIconPrefix, ["prefix": .file(.quotedIdentifier(prefix))])
        case .receivesMotionInBackground: ReviewPhrase(.shortMotionInBackground)
        case .pasteAndRunInFront: ReviewPhrase(.shortFrontPasteRun)
        }
    }

    /// "Key “Help”": the key or command a point is about, named by the file's label (quoted) or the device's key name.
    func keyDetail(_ command: String, owner: Owner) -> ReviewPhrase {
        if case .screenSet(let set, let device) = owner { let (inner, name) = Self.resolve(command, set, device); return keyDetail(name, owner: inner) }
        switch owner {
        case .app, .iconSet, .language:
            return ReviewPhrase(.pointKeyLabel, ["label": label(command, owner: owner)])
        case .device(let device):
            if command.hasPrefix("pair "), let pair = device.pairs.first(where: { "pair \($0.first)+\($0.second)" == command }) {
                return ReviewPhrase(.pointPairLabels, ["first": .file(.value(device.key(pair.first)?.label ?? pair.first)),
                                                       "second": .file(.value(device.key(pair.second)?.label ?? pair.second))])
            }
            return ReviewPhrase(.pointKeyLabelDefault, ["label": label(command, owner: owner)])
        case .layout(let file, _):
            if command.hasPrefix("block "), let built = file.allBuiltBlocks.first(where: { "block \($0.id)" == command }) {
                return ReviewPhrase(.pointBlockLabel, ["label": .file(.value(built.name))])
            }
            return ReviewPhrase(.pointKeyLabel, ["label": label(command, owner: owner)])
        case .screenSet: preconditionFailure("resolved above")
        case .backup(let backup):
            return backup.place(command, context: context)
        }
    }

    /// The owner that names a key of a version 2 file: its screen's file (with the key's own name), else the library.
    static func resolve(_ command: String, _ set: ScreenSetFile, _ device: String) -> (Owner, String) {
        if let (place, name) = ScreenSetFile.split(site: command), case .screen(let context) = place,
           let screen = set.screens.first(where: { $0.context == context }) {
            return (.layout(screen, device: device), name)
        }
        return (.layout(LayoutFile(name: set.name, app: set.app, device: device, blocks: [], keys: [:], builtBlocks: set.builtBlocks), device: device), command)
    }

    /// True when a key has a label to quote; a backup's key without one is named by its place ("Side key Esc").
    func labelled(_ command: String, owner: Owner) -> Bool { if case .phrase = label(command, owner: owner) { false } else { true } }

    /// "Key “Paste” sends ⌘V", or by its place: "Side key Esc: sends ⌘V" (never "Key side key Esc").
    func keySends(_ command: String, _ keys: String, owner: Owner, chain: Bool = false) -> ReviewPhrase {
        let name = label(command, owner: owner)
        guard labelled(command, owner: owner) else { return ReviewPhrase(.pointPlaceAndShortcut, ["place": name, "shortcut": .shortcut(of: keys)]) }
        return ReviewPhrase(chain ? .riskyChainStep : .pointKeyAndShortcut, ["label": name, "shortcut": .shortcut(of: keys)])
    }

    /// The name of the key or command a point's `command` names.
    func label(_ command: String, owner: Owner) -> ReviewValue {
        if case .screenSet(let set, let device) = owner { let (inner, name) = Self.resolve(command, set, device); return label(name, owner: inner) }
        switch owner {
        case .app(let app):
            return .file(app.commands.first { $0.id == command }.map { .value($0.label) } ?? .identifier(command))
        case .iconSet, .language:
            return .file(.identifier(command))
        case .device(let device):
            if command.hasPrefix("key "), let key = device.key(String(command.dropFirst(4))) { return .file(.value(key.label)) }
            if command.hasPrefix("pair "), let pair = device.pairs.first(where: { "pair \($0.first)+\($0.second)" == command }) {
                return .list([.file(.value(device.key(pair.first)?.label ?? pair.first)),
                              .file(.value(device.key(pair.second)?.label ?? pair.second))], .comma)
            }
            return .file(.identifier(command))
        case .layout(let file, let device):
            guard command.hasPrefix("key ") else {
                if command.hasPrefix("block "), let built = file.allBuiltBlocks.first(where: { "block \($0.id)" == command }) {
                    return .file(.value(built.name))
                }
                return .file(.identifier(command))
            }
            let name = String(command.dropFirst(4))
            if let number = Int(name) {
                if let block = file.blocks.first(where: { $0.keys.contains(number) }) {
                    if let text = block.labels[number] { return .file(.value(text)) }
                    if let built = block.built, !built.label.isEmpty { return .file(.value(built.label)) }
                    if case .command(let id) = block.action(for: number), let text = context.commandLabel(id) { return .file(.value(text)) }
                }
                return .count(number)
            }
            // A side key's name the device recipe knows is the app's; any other is the file's (F2).
            return context.keyName(device, name).map { .system(.make($0)) } ?? .file(.value(name))
        case .screenSet: preconditionFailure("resolved above")
        case .backup(let backup):
            return backup.label(command, context: context)
        }
    }

    /// An action in app words ("⌘G to Robot Arm", "Escape to the app in front", “Fit all”). `ownApp`: a recipe's own
    /// app, named "its own app".
    func actionPhrase(_ action: Action, ownApp: String? = nil) -> ReviewPhrase {
        if case .keystroke(let keys, .app(let app)) = action, let ownApp, app.lowercased() == ownApp.lowercased() {
            return ReviewPhrase(.actionKeystrokeToOwnApp, ["shortcut": .shortcut(of: keys)])
        }
        return switch action {
        case .builtIn: ReviewPhrase(.actionBuiltIn)
        case .nothing: ReviewPhrase(.actionNothing)
        case .command(let id): ReviewPhrase(.actionCommand, ["label": .file(context.commandLabel(id).map(FileText.value) ?? .identifier(id))])
        case .keystroke(let keys, .frontApp): ReviewPhrase(.actionKeystrokeToFront, ["shortcut": .shortcut(of: keys)])
        case .keystroke(let keys, .app(let app)): ReviewPhrase(.actionKeystroke, ["shortcut": .shortcut(of: keys), "app": appValue(app)])
        case .media(let key): ReviewPhrase(.actionMedia, ["key": .mediaKey(key)])
        case .open(let thing):
            if let link = RecipeValidator.parseLink(thing, schemes: ["https", "http", "mailto"]) {
                switch link.place {
                case .web(let host, _): ReviewPhrase(.actionOpenLink, ["host": .host(of: host, in: thing)])
                case .email(let address): ReviewPhrase(.actionEmail, ["address": .file(.value(address))])
                }
            } else if LayoutValidator.isAllowedBundleID(thing) {
                ReviewPhrase(.actionOpenApp, ["app": appValue(thing)])
            } else {
                ReviewPhrase(.actionOpenLink, ["host": .file(.link(thing))])
            }
        case .showLayer(let id): ReviewPhrase(.actionScreen, ["name": .file(.identifier(id))])
        case .system(let system): ReviewPhrase(.actionSystem, ["action": .systemAction(system)])
        }
    }

    func runPhrase(_ run: AppRecipe.Run, ownApp: String? = nil) -> ReviewPhrase {
        switch run {
        case .provider: ReviewPhrase(.actionProvider)
        case .stream: ReviewPhrase(.actionStream)
        case .action(let action): actionPhrase(action, ownApp: ownApp)
        }
    }
}

extension SensitivePoint {
    /// How many keys a point stands for (a chain: its steps).
    var keyCount: Int {
        switch self {
        case .canPasteAndRun(_, let steps), .pasteAndRunInFront(let steps): steps.count
        case .readsDevice, .unknownDriver, .usesBuiltInPart: 1
        default: 1
        }
    }
}
