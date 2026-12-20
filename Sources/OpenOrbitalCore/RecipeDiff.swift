import Foundation

// What an update changes (docs/history/DESIGN-stage-B.md 2.5, step B6), and what a proposed screen changes (11.1). Compared by
// stable ids: command ids, block kinds, a device's key ids. The review sheet (`RecipeReview`) turns this into app
// sentences; this type holds ids and flags only, so nothing here is drawn as is.

/// The difference between the approved version of a recipe and an update.
public struct RecipeDiff: Hashable, Sendable {
    /// One thing (command, block or device key) that is in both versions and differs.
    public struct Change: Hashable, Sendable {
        /// Its id: a command id, a block kind, a device key id (pattern-checked by the validator).
        public var id: String
        public var label: Bool
        /// What it runs (a command's `run`, a block's keys and sizes, a device key's default action).
        public var action: Bool
        /// Its icon (a command's line icon or SF Symbol, a block's symbol).
        public var icon: Bool
    }

    /// Ids, in the update's order (removed: in the approved version's order).
    public var commandsAdded: [String] = []
    public var commandsRemoved: [String] = []
    public var commandsChanged: [Change] = []
    public var blocksAdded: [String] = []
    public var blocksRemoved: [String] = []
    public var blocksChanged: [Change] = []
    /// A device recipe's keys.
    public var keysAdded: [String] = []
    public var keysRemoved: [String] = []
    public var keysChanged: [Change] = []
    /// The update's sensitive points the approved version did not have (in the update's order).
    public var newPoints: [SensitivePoint] = []
    /// The update's sensitive points the approved version had already.
    public var keptPoints: [SensitivePoint] = []
    /// The `author` differs: always a new point (the usual sign of someone else's file with the same id).
    public var authorChanged = false
    /// A device recipe's pairs, by "first+second".
    public var pairsAdded: [String] = []
    public var pairsRemoved: [String] = []
    public var pairsChanged: [String] = []
    /// A device recipe: the device it reads (vendor, product, usage page, usage), its driver, what it has, how its reports
    /// are read (`input`, as a whole).
    public var matchChanged = false
    public var driverChanged = false
    public var capabilitiesChanged = false
    public var inputChanged = false
    /// An icon set's icons, by name; a changed icon draws differently (`action`) or has other tags (`label`).
    public var iconsAdded: [String] = []
    public var iconsRemoved: [String] = []
    public var iconsChanged: [Change] = []
    /// An icon set's prefix: every key that names its icons changes with it.
    public var prefixChanged = false
    /// A language file's texts, by key (sorted): added, removed, or with another text.
    public var textsAdded: [String] = []
    public var textsRemoved: [String] = []
    public var textsChanged: [String] = []
    /// An app or device recipe's own `translations`, per language that differs (sorted by language, keys sorted).
    public struct TranslationChange: Hashable, Sendable {
        public var language: String
        /// Texts that are new or say something else.
        public var set: [String]
        public var removed: [String]
    }
    public var translationsChanged: [TranslationChange] = []
    /// An app recipe: its app, its provider, its screen.
    public var appChanged = false
    public var providerChanged = false
    public var screenChanged = false
    /// An app recipe of format version 2: what it receives from the cap, and its modes.
    public var motionChanged = false
    public var contextsChanged = false
    /// The developer team whose signature proves the app.
    public var teamChanged = false
    /// The safety net: the two versions differ (beyond name, version, author and licence, which the sheet shows
    /// elsewhere) and nothing above names it. The sheet then says "Other details changed", never "no change".
    public var otherChanged = false

    /// True when nothing that needs attention changed: no new sensitive point and the same author.
    public var nothingNeedingAttentionChanged: Bool { newPoints.isEmpty && !authorChanged }

    /// True when nothing that the recipe does changed (only its name, version, author or licence, if anything).
    public var contentUnchanged: Bool {
        commandsAdded.isEmpty && commandsRemoved.isEmpty && commandsChanged.isEmpty && blocksAdded.isEmpty
            && blocksRemoved.isEmpty && blocksChanged.isEmpty && keysAdded.isEmpty && keysRemoved.isEmpty && keysChanged.isEmpty
            && pairsAdded.isEmpty && pairsRemoved.isEmpty && pairsChanged.isEmpty && !matchChanged && !driverChanged
            && iconsAdded.isEmpty && iconsRemoved.isEmpty && iconsChanged.isEmpty && !prefixChanged
            && textsAdded.isEmpty && textsRemoved.isEmpty && textsChanged.isEmpty && translationsChanged.isEmpty
            && !capabilitiesChanged && !inputChanged && !appChanged && !providerChanged && !screenChanged
            && !motionChanged && !contextsChanged && !teamChanged && !otherChanged
    }

    /// Compares an update with the approved version. A point counts as kept only when the approved version had exactly
    /// the same point (same command, keys and target): anything else is new.
    public static func between(approved: ValidatedRecipe, update: ValidatedRecipe) -> RecipeDiff {
        var diff = RecipeDiff()
        let old = approved.sensitivePoints
        for point in update.sensitivePoints {
            if old.contains(point) { diff.keptPoints.append(point) } else { diff.newPoints.append(point) }
        }
        diff.authorChanged = approved.recipe.header.author != update.recipe.header.author
        switch (approved.recipe, update.recipe) {
        case (.app(let before), .app(let after)):
            compare(before.commands, after.commands, id: \.id, into: &diff.commandsAdded, &diff.commandsRemoved, &diff.commandsChanged) {
                Change(id: $1.id, label: $0.label != $1.label, action: $0.run != $1.run || $0.hint != $1.hint,
                       icon: $0.icon != $1.icon || $0.symbol != $1.symbol)
            }
            compare(before.blocks, after.blocks, id: \.kind, into: &diff.blocksAdded, &diff.blocksRemoved, &diff.blocksChanged) {
                Change(id: $1.kind, label: $0.label != $1.label, action: $0.sizes != $1.sizes || $0.keys != $1.keys || $0.live != $1.live, icon: $0.symbol != $1.symbol)
            }
            diff.appChanged = before.app != after.app
            diff.providerChanged = before.provider != after.provider || before.callsForUser != after.callsForUser
            diff.screenChanged = before.screen != after.screen
            diff.motionChanged = before.motion != after.motion
            diff.contextsChanged = before.contexts != after.contexts
            diff.teamChanged = before.team != after.team
        case (.device(let before), .device(let after)):
            // Every field of a key but its label counts as what it does (job, cell, default, flags, its sentence).
            compare(before.keys, after.keys, id: \.id, into: &diff.keysAdded, &diff.keysRemoved, &diff.keysChanged) {
                var same = $0
                same.label = $1.label
                return Change(id: $1.id, label: $0.label != $1.label, action: same != $1, icon: false)
            }
            var pairsChanged: [Change] = []
            compare(before.pairs, after.pairs, id: { "\($0.first)+\($0.second)" }, into: &diff.pairsAdded, &diff.pairsRemoved, &pairsChanged) {
                Change(id: "\($1.first)+\($1.second)", label: false, action: $0 != $1, icon: false)
            }
            diff.pairsChanged = pairsChanged.map(\.id)
            diff.matchChanged = before.match != after.match
            diff.driverChanged = before.driver != after.driver
            diff.capabilitiesChanged = before.has != after.has
            diff.inputChanged = before.input != after.input
            // The point's text leaves out the usage: a changed match makes "Reads the device" new.
            if diff.matchChanged {
                let reads = diff.keptPoints.filter { if case .readsDevice = $0 { true } else { false } }
                diff.keptPoints.removeAll { reads.contains($0) }
                diff.newPoints = reads + diff.newPoints
            }
        case (.icons(let before), .icons(let after)):
            compare(before.icons, after.icons, id: \.name, into: &diff.iconsAdded, &diff.iconsRemoved, &diff.iconsChanged) {
                Change(id: $1.name, label: $0.tags != $1.tags, action: $0.paths != $1.paths || $0.filled != $1.filled, icon: false)
            }
            diff.prefixChanged = before.prefix != after.prefix
        case (.language(let before), .language(let after)):
            diff.textsAdded = after.texts.keys.filter { before.texts[$0] == nil }.sorted()
            diff.textsRemoved = before.texts.keys.filter { after.texts[$0] == nil }.sorted()
            diff.textsChanged = after.texts.keys.filter { before.texts[$0] != nil && before.texts[$0] != after.texts[$0] }.sorted()
        case (.app(let before), .device(let after)):
            diff.commandsRemoved = before.commands.map(\.id); diff.blocksRemoved = before.blocks.map(\.kind); diff.keysAdded = after.keys.map(\.id)
        case (.device(let before), .app(let after)):
            diff.keysRemoved = before.keys.map(\.id); diff.commandsAdded = after.commands.map(\.id); diff.blocksAdded = after.blocks.map(\.kind)
        default:
            // Another kind (refused on approval, ruling 7): the safety net below says something changed.
            break
        }
        let oldTexts = approved.recipe.ownTranslations, newTexts = update.recipe.ownTranslations
        for language in Set(oldTexts.keys).union(newTexts.keys).sorted() {
            let before = oldTexts[language] ?? [:], after = newTexts[language] ?? [:]
            let change = TranslationChange(language: language, set: after.keys.filter { before[$0] != after[$0] }.sorted(),
                                           removed: before.keys.filter { after[$0] == nil }.sorted())
            if !change.set.isEmpty || !change.removed.isEmpty { diff.translationsChanged.append(change) }
        }
        // The safety net: compare the whole recipes, with the header (shown elsewhere) made equal.
        var before = approved.recipe
        switch (before, update.recipe) {
        case (.app(var a), .app(let b)): a.header = b.header; before = .app(a)
        case (.device(var a), .device(let b)): a.header = b.header; before = .device(a)
        case (.language(var a), .language(let b)): a.header = b.header; a.texts = b.texts; before = .language(a)
        case (.icons(let a), .icons(let b)):
            before = .icons(IconSetRecipe(header: b.header, prefix: a.prefix, source: a.source, grid: a.grid, icons: a.icons,
                                          translations: a.translations))
        default: break
        }
        if before != update.recipe, diff.contentUnchanged { diff.otherChanged = true }
        return diff
    }

    private static func compare<T>(_ before: [T], _ after: [T], id: (T) -> String, into added: inout [String], _ removed: inout [String],
                                   _ changed: inout [Change], change: (T, T) -> Change) {
        let old = Dictionary(before.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let new = Set(after.map(id))
        for item in after {
            guard let previous = old[id(item)] else { added.append(id(item)); continue }
            let difference = change(previous, item)
            if difference.label || difference.action || difference.icon { changed.append(difference) }
        }
        removed = before.map(id).filter { !new.contains($0) }
    }
}

/// What a layout on a device holds, for comparing a proposed screen with the current one.
public struct ReviewScreen: Hashable, Sendable {
    public var blocks: [Block]
    /// Side keys by their stored name.
    public var keys: [String: Action]

    public init(blocks: [Block], keys: [String: Action]) { self.blocks = blocks; self.keys = keys.filter { $0.value != .builtIn } }
    public init(_ layout: Layout) { self.init(blocks: layout.blocks, keys: layout.keys) }
    public init(_ file: LayoutFile) { self.init(blocks: file.blocks, keys: file.keys) }
}

/// Which keys a proposed screen changes: data for marking the "Now" and "Proposed" pictures, and for the side-key rows.
public struct LayoutDiff: Hashable, Sendable {
    /// Display keys (1…12) whose block, action, label or look differ.
    public var displayKeys: [Int]
    /// Side keys (stored names, pattern-checked) whose action differs, sorted.
    public var sideKeys: [String]

    public var isEmpty: Bool { displayKeys.isEmpty && sideKeys.isEmpty }

    /// Compares the current screen (nil: none yet, so every key the proposal sets changes) with the proposed one.
    public static func between(current: ReviewScreen?, proposed: ReviewScreen) -> LayoutDiff {
        let now = current ?? ReviewScreen(blocks: [], keys: [:])
        func look(_ screen: ReviewScreen, _ key: Int) -> Block? {
            guard let block = screen.blocks.first(where: { $0.keys.contains(key) }) else { return nil }
            // What decides the key's look and action: the block's kind and keys, its action and label on this key, a
            // built block's definition.
            return Block(kind: block.kind, keys: block.keys, actions: [key: block.action(for: key)],
                         labels: block.labels[key].map { [key: $0] } ?? [:], built: block.built)
        }
        let keys = Set(now.blocks.flatMap(\.keys) + proposed.blocks.flatMap(\.keys))
        let display = keys.sorted().filter { look(now, $0) != look(proposed, $0) }
        let names = Set(now.keys.keys).union(proposed.keys.keys)
        let side = names.sorted().filter { (now.keys[$0] ?? .builtIn) != (proposed.keys[$0] ?? .builtIn) }
        return LayoutDiff(displayKeys: display, sideKeys: side)
    }
}
