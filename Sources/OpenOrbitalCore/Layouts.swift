import Foundation

// Layouts over apps (docs/history/PLAN-app-layouts.md, stage 2). Pure data and one pure resolver: no device, no AppKit.
// Everything here is stored in users' settings, so the text forms and the coding keys never change.

/// Where an action goes: a named app, or whichever app is in front.
public enum Target: Hashable, Sendable {
    case frontApp
    case app(String)

    /// "front", or the app's bundle id.
    public var text: String {
        switch self {
        case .frontApp: "front"
        case .app(let bundleID): bundleID
        }
    }

    public init(text: String) { self = text == "front" || text.isEmpty ? .frontApp : .app(text) }
}

/// A media key, as a keyboard's media keys send it.
public enum MediaKey: String, CaseIterable, Sendable {
    case playPause, next, previous, volumeUp, volumeDown, mute
}

/// What pressing a key does.
public enum Action: Hashable, Sendable {
    /// The key's own job: for a display key, what its block does there; for a side key, its built-in job.
    case builtIn
    /// Nothing.
    case nothing
    /// A module's command, by its stable id (`claude.newchat`, `music.playpause`).
    case command(String)
    /// A keystroke (`KeyShortcut` text such as "cmd+k") sent to a target.
    case keystroke(String, Target)
    case media(MediaKey)
    /// Opens an app (bundle id) or a link.
    case open(String)
    /// Shows a layer (a layout's id) over every app, until the user leaves it.
    case showLayer(String)
    /// One of the Mac's or Open Orbital's own actions (lock the Mac, sleep the display, hand back to 3DxWare).
    case system(SystemAction)

    /// The stored form: `builtin`, `none`, `command:<id>`, `key:<shortcut>@<target>`, `media:<key>`, `open:<thing>`,
    /// `layer:<id>`, `system:<action>`.
    public var text: String {
        switch self {
        case .builtIn: "builtin"
        case .nothing: "none"
        case .command(let id): "command:" + id
        case .keystroke(let keys, let target): "key:" + keys + "@" + target.text
        case .media(let key): "media:" + key.rawValue
        case .open(let thing): "open:" + thing
        case .showLayer(let id): "layer:" + id
        case .system(let action): "system:" + action.rawValue
        }
    }

    /// Nil for text this version does not understand (a newer version wrote it): the key then does its own job.
    public init?(text: String) {
        func rest(_ prefix: String) -> String? { text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : nil }
        if text == "builtin" { self = .builtIn }
        else if text == "none" { self = .nothing }
        else if let id = rest("command:"), !id.isEmpty { self = .command(id) }
        else if let body = rest("key:") {
            // The shortcut may itself contain "@" only as a key name, never as a separator: split at the last one.
            let parts = body.split(separator: "@", maxSplits: Int.max, omittingEmptySubsequences: false)
            let keys = parts.count > 1 ? parts.dropLast().joined(separator: "@") : body
            let target = parts.count > 1 ? Target(text: String(parts.last!)) : .frontApp
            guard KeyShortcut(keys) != nil else { return nil }
            self = .keystroke(keys, target)
        }
        else if let name = rest("media:"), let key = MediaKey(rawValue: name) { self = .media(key) }
        else if let thing = rest("open:"), !thing.isEmpty { self = .open(thing) }
        else if let id = rest("layer:"), !id.isEmpty { self = .showLayer(id) }
        else if let name = rest("system:"), let action = SystemAction(rawValue: name) { self = .system(action) }
        else { return nil }
    }
}

extension Action: Codable {
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        self = Action(text: text) ?? .builtIn
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// A part of a screen: it covers whole display keys (1, 2, 3 or 6 of the 6 × 2 grid), draws itself and says what each
/// of its keys does. `kind` names the module's block (`claude.chats`, `music.nowPlaying`), `action`, the plain
/// one-key block that shows its action, or `built`, a block the user built, which carries its definition (`built`).
public struct Block: Hashable, Sendable, Codable {
    public var kind: String
    /// Display keys 1...12, in reading order.
    public var keys: [Int]
    /// A key's action when it isn't the block's own (`builtIn` is never stored).
    public var actions: [Int: Action]
    /// A key's own label, drawn instead of its action's text (set in the settings; empty labels are never stored).
    public var labels: [Int: String]
    /// A built block's definition (kind `built`): a copy, so a layout or an exported file is complete by itself.
    public var built: BuiltBlock?

    public static let builtKind = "built"
    /// A one-key block that runs a key's own action.
    public static let actionKind = "action"
    /// The block kinds that belong to no recipe (no dot: a recipe's kinds are `<module>.<name>`). No module may be named
    /// like one of them (`RecipeValidator.reservedModules`), and the unavailable lookup never treats them as a module.
    /// `reservedBlockKindsAreRefusedAsModules` fails when a kind used in the code is missing here.
    public static let reservedKinds: Set<String> = [actionKind, builtKind]

    public init(kind: String, keys: [Int], actions: [Int: Action] = [:], labels: [Int: String] = [:], built: BuiltBlock? = nil) {
        self.kind = kind; self.keys = keys; self.actions = actions.filter { $0.value != .builtIn }
        self.labels = labels.filter { !$0.value.isEmpty }
        self.built = built
    }

    /// A block the user built, on `keys`.
    public static func built(_ block: BuiltBlock, keys: [Int]) -> Block { Block(kind: builtKind, keys: keys, built: block) }

    /// A one-key block that runs `action`.
    public static func action(_ action: Action, key: Int) -> Block { Block(kind: actionKind, keys: [key], actions: [key: action]) }

    /// What `key` does in this block (a built block: its action on every key).
    public func action(for key: Int) -> Action { actions[key] ?? built?.action ?? .builtIn }

    /// The display keys in grid order: the left group is 1 2 3 over 7 8 9, the right group 4 5 6 over 10 11 12.
    static let groups: [[[Int]]] = [[[1, 2, 3], [7, 8, 9]], [[4, 5, 6], [10, 11, 12]]]

    /// True when the keys form a shape a block may have: 1, 2 or 3 neighbours in one row of one group, or a whole group.
    public var hasValidShape: Bool {
        let sorted = keys.sorted()
        guard !sorted.isEmpty, Set(sorted).count == sorted.count else { return false }
        for group in Self.groups {
            if sorted == (group[0] + group[1]).sorted() { return true }
            for row in group {
                guard let first = row.firstIndex(of: sorted[0]), first + sorted.count <= row.count else { continue }
                if Array(row[first..<first + sorted.count]) == sorted { return true }
            }
        }
        return false
    }

    enum CodingKeys: String, CodingKey { case kind, keys, actions, labels, built }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        keys = try c.decode([Int].self, forKey: .keys)
        let stored = try c.decodeIfPresent([String: Action].self, forKey: .actions) ?? [:]
        actions = Dictionary(uniqueKeysWithValues: stored.compactMap { key, action in Int(key).map { ($0, action) } })
            .filter { $0.value != .builtIn }
        let storedLabels = try c.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
        labels = Dictionary(uniqueKeysWithValues: storedLabels.compactMap { key, label in Int(key).map { ($0, label) } })
            .filter { !$0.value.isEmpty }
        built = try? c.decodeIfPresent(BuiltBlock.self, forKey: .built)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(keys, forKey: .keys)
        if !actions.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: actions.map { (String($0.key), $0.value) }), forKey: .actions)
        }
        let shownLabels = labels.filter { !$0.value.isEmpty }
        if !shownLabels.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: shownLabels.map { (String($0.key), $0.value) }), forKey: .labels)
        }
        try c.encodeIfPresent(built, forKey: .built)
    }
}

/// What one device shows and does: blocks on its display keys and actions on its other keys. For one app, or for
/// Any Application (`app == nil`), the fallback. A layer is a layout shown over every app.
public struct Layout: Hashable, Sendable, Codable {
    public static let currentVersion = 1

    public var version: Int
    /// Stable id (`claude`, `music`, `any`, or a generated one for a layout the user made).
    public var id: String
    public var name: String
    /// The device's `DeviceKind.settingsKey`.
    public var device: String
    /// The app's bundle id; nil for Any Application (or for a layer).
    public var app: String?
    /// The app's mode this layout is for (`sketch`, `sheetmetal`; see `LayoutContext`); nil for the app's own layout.
    /// Only a layout with `app` has one. Stored under `layout.<device>.<app layout id>@<context>`.
    public var context: String?
    /// Shown over every app when chosen (V1, V2), never as an app's or Any Application's layout.
    public var isLayer: Bool
    /// In order: where two blocks cover the same key, the first one wins (`problems` reports it).
    public var blocks: [Block]
    /// Keys other than the display keys, by their stored name (`EnterpriseKeyID` raw values: `esc`, `fit`, …).
    public var keys: [String: Action]

    public init(id: String, name: String, device: String, app: String? = nil, context: String? = nil, isLayer: Bool = false,
                blocks: [Block] = [], keys: [String: Action] = [:]) {
        self.version = Self.currentVersion
        self.id = id; self.name = name; self.device = device; self.app = app; self.context = context; self.isLayer = isLayer
        self.blocks = blocks
        self.keys = keys.filter { $0.value != .builtIn }
    }

    enum CodingKeys: String, CodingKey { case version, id, name, device, app, context, isLayer = "layer", blocks, keys }

    /// A decoder's `userInfo` key: the id a context layout takes from its stored name.
    public static let storedIDKey = CodingUserInfoKey(rawValue: "openorbital.layout.storedID")!

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        // A context layout is stored without its id (see `encode`): its reader passes the id of the stored name.
        let hasID = c.contains(.id) ? !(try c.decodeNil(forKey: .id)) : false
        if !hasID, let storedID = decoder.userInfo[Self.storedIDKey] as? String {
            id = storedID
        } else {
            id = try c.decode(String.self, forKey: .id)
        }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        device = try c.decode(String.self, forKey: .device)
        app = try c.decodeIfPresent(String.self, forKey: .app)
        context = try? c.decodeIfPresent(String.self, forKey: .context)
        isLayer = try c.decodeIfPresent(Bool.self, forKey: .isLayer) ?? false
        blocks = try c.decodeIfPresent([Block].self, forKey: .blocks) ?? []
        keys = (try c.decodeIfPresent([String: Action].self, forKey: .keys) ?? [:]).filter { $0.value != .builtIn }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        // A context layout leaves its id out: its stored name says it (`LayoutStore.contextLayouts`), and an older version,
        // whose decoder requires an id, skips the value instead of reading it as the app's own layout (and never re-saves
        // or removes it).
        if context == nil { try c.encode(id, forKey: .id) }
        try c.encode(name, forKey: .name)
        try c.encode(device, forKey: .device)
        try c.encodeIfPresent(app, forKey: .app)
        // Only when present: a layout without a context is stored and exported byte for byte as before.
        try c.encodeIfPresent(context, forKey: .context)
        if isLayer { try c.encode(true, forKey: .isLayer) }
        try c.encode(blocks, forKey: .blocks)
        if !keys.isEmpty { try c.encode(keys, forKey: .keys) }
    }

    /// The first block covering `key`.
    public func block(covering key: Int) -> Block? { blocks.first { $0.keys.contains(key) } }

    /// What display key `key` does on this layout (`.builtIn` for its block's own job, or an empty key).
    public func action(forKey key: Int) -> Action { block(covering: key)?.action(for: key) ?? .builtIn }

    /// What is wrong with the layout, in words (empty when nothing is).
    public var problems: [String] {
        var out: [String] = []
        var seen: [Int: String] = [:]
        for block in blocks {
            if !block.hasValidShape { out.append(tr("error.layout.badShape", "{kind}: keys {keys} are not a block's shape", ["kind": block.kind, "keys": "\(block.keys)"])) }
            for key in block.keys {
                if !(1...12).contains(key) { out.append(tr("error.layout.noDisplayKey", "{kind}: no display key {key}", ["kind": block.kind, "key": "\(key)"])) }
                else if let other = seen[key] { out.append(tr("error.layout.keyTaken", "{kind}: key {key} is already {other}'s", ["kind": block.kind, "key": "\(key)", "other": other])) }
                else { seen[key] = block.kind }
            }
        }
        return out
    }
}

/// What a device does right now: one entry per display key that something covers, and the other keys' actions.
public struct ResolvedLayout: Equatable, Sendable {
    public struct DisplayKey: Equatable, Sendable {
        /// The block that draws this key.
        public var block: Block
        public var action: Action
        /// True when the block is pinned (it stays over every layout).
        public var pinned: Bool
    }

    /// The layout in use (the layer, the app's layout, or Any Application); nil when the device has none.
    public var layoutID: String?
    public var display: [Int: DisplayKey]
    /// Actions of the other keys; a key that isn't listed does its built-in job.
    public var keys: [String: Action]

    public func action(forDisplayKey key: Int) -> Action { display[key]?.action ?? .builtIn }
    public func action(forKey name: String) -> Action { keys[name] ?? .builtIn }
}

public enum LayoutResolver {
    /// Which layout a device uses: the layer when one is shown, else the front app's own layout, else Any Application.
    public static func base(layouts: [Layout], device: String, layer: String?, frontApp: String?) -> Layout? {
        let mine = layouts.filter { $0.device == device }
        if let layer, let shown = mine.first(where: { $0.id == layer }) { return shown }
        if let frontApp, let own = mine.first(where: { $0.app == frontApp && !$0.isLayer }) { return own }
        return mine.first { $0.app == nil && !$0.isLayer }
    }

    /// The layout with the pinned blocks on it: a pinned block replaces every block it overlaps, whole (a block never
    /// shows in part), and comes first.
    public static func withPinned(_ layout: Layout, _ pinned: [Block]) -> Layout {
        guard !pinned.isEmpty else { return layout }
        let taken = Set(pinned.flatMap(\.keys))
        var out = layout
        out.blocks = pinned + layout.blocks.filter { Set($0.keys).isDisjoint(with: taken) }
        return out
    }

    /// Display keys: the layout with the pinned blocks on it (`withPinned`); a key's own action wins over its block's.
    /// Other keys: the first of the front app's current `contexts` whose layout (in `contextLayouts`) sets the key, else
    /// the layout's action, else Any Application's, else the built-in job. A layer leaves the contexts out.
    public static func resolve(layouts: [Layout], device: String, layer: String? = nil, frontApp: String?,
                               pinned: [Block] = [], contexts: [String] = [], contextLayouts: [Layout] = []) -> ResolvedLayout {
        let base = base(layouts: layouts, device: device, layer: layer, frontApp: frontApp)
        let shown = base.map { withPinned($0, pinned) } ?? Layout(id: "", name: "", device: device, blocks: pinned)
        let pinnedKeys = Set(pinned.flatMap(\.keys))
        var display: [Int: ResolvedLayout.DisplayKey] = [:]
        for key in 1...12 {
            if let block = shown.block(covering: key) {
                display[key] = .init(block: block, action: block.action(for: key), pinned: pinnedKeys.contains(key))
            }
        }
        let fallback = layouts.first { $0.device == device && $0.app == nil && !$0.isLayer }
        var keys = fallback?.keys ?? [:]
        if let base, base.id != fallback?.id { keys.merge(base.keys) { _, own in own } }
        if layer == nil, let frontApp, !contexts.isEmpty {
            keys.merge(LayoutContext.keys(contextLayouts, device: device, app: frontApp, contexts: contexts)) { _, context in context }
        }
        return ResolvedLayout(layoutID: base?.id, display: display, keys: keys)
    }
}

extension Layout {
    /// What a display key does, for spotting doubles: its action (an action key, or a built block's action) or, for a
    /// module's live block, its kind. Nil for an empty key, a key that does nothing, and the keys of a block after its first.
    func doubleIdentity(of key: Int) -> String? {
        guard let block = block(covering: key) else { return nil }
        if block.kind == "action" {
            let action = block.action(for: key)
            return action == .builtIn || action == .nothing ? nil : "action:" + action.text
        }
        guard key == block.keys.min() else { return nil }
        if let built = block.built, built.action != .builtIn, built.action != .nothing { return "action:" + built.action.text }
        return block.built == nil ? "block:" + block.kind : nil
    }

    /// Display keys that do the same as another display key on this screen, each with those other keys (sorted). A block
    /// over several keys is reported at its first key.
    public func doubledKeys() -> [Int: [Int]] {
        var byIdentity: [String: [Int]] = [:]
        for key in 1...12 { if let id = doubleIdentity(of: key) { byIdentity[id, default: []].append(key) } }
        var result: [Int: [Int]] = [:]
        for keys in byIdentity.values where keys.count > 1 {
            for key in keys { result[key] = keys.filter { $0 != key } }
        }
        return result
    }
}
