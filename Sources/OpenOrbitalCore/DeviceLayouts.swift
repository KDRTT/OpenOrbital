import Foundation

// The settings' editing model for a device's layouts (docs/history/PLAN-app-layouts.md, stage 4). Pure: what the Screen, Keys
// and Apps tabs change, written under the names stage 2 stores and own mode reads (`LayoutStore`). No AppKit, no device.

/// Which layout the settings edit: the fallback, one app's, or one app's for one of its modes (a context).
public enum LayoutScope: Hashable, Sendable {
    case anyApp
    case app(String)
    /// The app's layout for one context (`LayoutContext`): its own screen and side keys, over the app's.
    case appContext(String, context: String)

    /// "any", the app's bundle id, or "<bundle id>@<context>" (the `ui.configure` value).
    public var text: String {
        switch self {
        case .anyApp: LayoutStore.anyID
        case .app(let bundleID): bundleID
        case .appContext(let bundleID, let context): bundleID + String(LayoutContext.separator) + context
        }
    }

    public init(text: String) {
        if let at = text.lastIndex(of: LayoutContext.separator) {
            let app = String(text[..<at]), context = String(text[text.index(after: at)...])
            // Only a well-formed one: anything else is what it always was (the app's bundle id as written).
            if !app.isEmpty, !app.contains(LayoutContext.separator), LayoutContext.isValid(context) {
                self = .appContext(app, context: context); return
            }
        }
        self = text == LayoutStore.anyID || text.isEmpty ? .anyApp : .app(text)
    }

    public var app: String? {
        switch self {
        case .anyApp: nil
        case .app(let id), .appContext(let id, _): id
        }
    }

    /// The context of an `.appContext` scope.
    public var context: String? { if case .appContext(_, let context) = self { context } else { nil } }
}

/// A device's layouts as the settings edit them.
public struct DeviceLayouts: Equatable, Sendable {
    public let device: String
    /// Stored layouts of this device (apps, Any Application, layers). Context layouts are not among them.
    public var layouts: [Layout]
    /// Stored context layouts of this device (`LayoutContext`): what the settings of today never show or change.
    public var contextLayouts: [Layout]
    /// Blocks that stay over every layout.
    public var pinned: [Block]
    /// The providers' default screens by layer id (`ProviderScreens.all`), shown while the user has not stored their own.
    public var defaultScreens: [String: Layout]

    public init(device: String, layouts: [Layout] = [], pinned: [Block] = [], defaultScreens: [String: Layout] = [:],
                contextLayouts: [Layout] = []) {
        self.device = device; self.layouts = layouts.filter { $0.device == device }; self.pinned = pinned
        self.defaultScreens = defaultScreens
        self.contextLayouts = contextLayouts.filter { $0.device == device && LayoutContext.isContextLayout($0) }
    }

    public static func load(from defaults: UserDefaults, device: String, defaultScreens: [String: Layout] = [:]) -> DeviceLayouts {
        DeviceLayouts(device: device, layouts: LayoutStore.layouts(in: defaults, device: device),
                      pinned: LayoutStore.pinned(in: defaults, device: device), defaultScreens: defaultScreens,
                      contextLayouts: LayoutStore.contextLayouts(in: defaults, device: device))
    }

    /// Writes every layout, removes the stored ones that are gone, and the pinned blocks. On the Enterprise, Any
    /// Application's side keys are also kept in the 0.1.0 keys (`device.spaceMouseEnterprise.key.*`) where they can say
    /// it, so an older version still finds them.
    public func save(to defaults: UserDefaults) {
        let ids = Set(layouts.map(\.id))
        for old in LayoutStore.layouts(in: defaults, device: device) where !ids.contains(old.id) {
            LayoutStore.remove(id: old.id, device: device, from: defaults)
        }
        for layout in layouts { LayoutStore.save(layout, to: defaults) }
        let contextIDs = Set(contextLayouts.map(\.id))
        for old in LayoutStore.contextLayouts(in: defaults, device: device) where !contextIDs.contains(old.id) {
            LayoutStore.remove(id: old.id, device: device, from: defaults)
        }
        for layout in contextLayouts { LayoutStore.save(layout, to: defaults) }
        LayoutStore.savePinned(pinned, device: device, to: defaults)
        if device == DeviceKind.spaceMouseEnterprise.settingsKey { oldEnterpriseKeys.save(to: defaults) }
    }

    /// Any Application's side keys in the 0.1.0 form: keystrokes to the front app and "nothing"; anything else does the
    /// key's own job there.
    public var oldEnterpriseKeys: EnterpriseKeyActions {
        var value = EnterpriseKeyActions()
        for (name, action) in layout(LayoutStore.anyID)?.keys ?? [:] {
            guard let key = EnterpriseKeyID(rawValue: name), key.isAssignable else { continue }
            switch action {
            case .nothing: value.actions[key] = .nothing
            case .keystroke(let text, .frontApp): if let shortcut = KeyShortcut(text) { value.actions[key] = .shortcut(shortcut) }
            default: break
            }
        }
        return value
    }

    func layout(_ id: String) -> Layout? {
        LayoutContext.isContextLayoutID(id) ? contextLayouts.first { $0.id == id } : layouts.first { $0.id == id }
    }

    mutating func update(_ id: String, made: Layout, _ change: (inout Layout) -> Void) {
        if LayoutContext.isContextLayoutID(id) {
            if let index = contextLayouts.firstIndex(where: { $0.id == id }) { change(&contextLayouts[index]) }
            else { var layout = made; change(&layout); contextLayouts.append(layout) }
            return
        }
        if let index = layouts.firstIndex(where: { $0.id == id }) { change(&layouts[index]) }
        else { var layout = made; change(&layout); layouts.append(layout) }
    }

    // MARK: Apps

    /// Apps with a stored layout of their own (not layers), sorted by name; then apps that have only context layouts
    /// (none before contexts existed), so an app with screens for its modes stays listed.
    public var addedApps: [String] {
        let own = layouts.filter { !$0.isLayer && $0.app != nil }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .compactMap(\.app)
        var onlyContexts: [String] = []
        for app in contextLayouts.compactMap(\.app) where !own.contains(app) && !onlyContexts.contains(app) { onlyContexts.append(app) }
        return own + onlyContexts.sorted()
    }

    /// The built-in modules' apps, then the added apps without a module: what the Apps tab and Configure list.
    public var apps: [String] {
        let builtIn = ModuleCatalog.all.map(\.app)
        return builtIn + addedApps.filter { !builtIn.contains($0) }
    }

    /// The stored name of an app's layout (what was shown when it was added).
    public func storedName(_ app: String) -> String? { layouts.first { $0.app == app && !$0.isLayer }?.name }

    /// Adds an empty layout for the app (listed at once; it changes nothing on the device until it has a key). False when
    /// the app already has one or is a built-in module's.
    @discardableResult
    public mutating func addApp(_ bundleID: String, name: String) -> Bool {
        // An app whose recipe is switched off is not added as a plain app: its layout would win over the recipe's screen
        // when the recipe is on again.
        guard !bundleID.isEmpty, !apps.contains(bundleID), Self.switchedOffRecipe(forApp: bundleID) == nil else { return false }
        layouts.append(Layout(id: bundleID, name: name, device: device, app: bundleID))
        return true
    }

    /// The app's layout gets Any Application's screen and side keys (a start to change from).
    public mutating func copyAnyApplication(into app: String) {
        guard let any = layout(LayoutStore.anyID) else { return }
        let screenID = screenLayoutID(.app(app)), keysID = keysLayoutID(.app(app))
        update(screenID, made: makeLayout(screenID, .app(app))) { $0.blocks = any.blocks }
        update(keysID, made: makeLayout(keysID, .app(app))) { $0.keys = any.keys }
    }

    /// Removes everything stored for the app: its layout, and a built-in app's stored screen (the built-in one comes
    /// back), and its layouts for its modes (the settings' confirmation says how many: `contextLayouts(forApp:)`). True
    /// when there was something to remove.
    @discardableResult
    public mutating func removeApp(_ app: String) -> Bool {
        let before = layouts.count + contextLayouts.count
        let layer = Self.recipeLayer(forApp: app)
        layouts.removeAll { ($0.app == app && !$0.isLayer) || ($0.isLayer && $0.id == layer) }
        contextLayouts.removeAll { $0.app == app }
        return layouts.count + contextLayouts.count != before
    }

    /// True when something is stored for the app (a layout, a built-in app's changed screen, or a layout for one of its
    /// modes).
    public func hasStoredLayout(_ app: String) -> Bool {
        let layer = Self.recipeLayer(forApp: app)
        return layouts.contains { ($0.app == app && !$0.isLayer) || ($0.isLayer && $0.id == layer) }
            || contextLayouts.contains { $0.app == app }
    }

    /// What the confirmation of `removeApp` adds about the app's mode screens ("" when it has none).
    public func contextRemovalNote(_ app: String) -> String {
        switch contextLayouts(forApp: app).count {
        case 0: ""
        case let count: " " + trPlural("action.layouts.removalNote.modes", count: count, one: "Its screen for one mode goes with it.", other: "Its screens for {count} modes go with it.", [:])
        }
    }

    // MARK: Where a scope's screen and side keys are stored

    /// The layout id the scope's screen is stored under: Any Application's, the module's layer for an app with a
    /// built-in screen (its screen is also that layer), else the app's own layout (its bundle id).
    public func screenLayoutID(_ scope: LayoutScope) -> String {
        switch scope {
        case .anyApp: LayoutStore.anyID
        case .app(let app): Self.recipeLayer(forApp: app) ?? app
        case .appContext(let app, let context): contextLayoutID(app: app, context: context)
        }
    }

    /// The id of the app's layout for a context: the stored one's (whatever the app's layout id was when it was made),
    /// else `<the app's screen layout id>@<context>`. One layout holds a context's screen and its side keys.
    public func contextLayoutID(app: String, context: String) -> String {
        contextLayouts.first { $0.app == app && $0.context == context }?.id
            ?? LayoutContext.layoutID(appLayoutID: screenLayoutID(.app(app)), context: context)
    }

    /// The layer of the app's recipe, also while the recipe is switched off: an edit made then lands on the recipe's
    /// screen, where it belongs when the recipe is on again.
    static func recipeLayer(forApp app: String) -> String? {
        ModuleCatalog.module(forApp: app)?.layerID ?? switchedOffRecipe(forApp: app)?.screen?.layer
    }

    static func switchedOffRecipe(forApp app: String) -> AppRecipe? {
        RecipeRegistry.current.switchedOffApps.first { $0.app == app }
    }

    /// The layout id the scope's side keys are stored under: Any Application's, else the app's own layout.
    public func keysLayoutID(_ scope: LayoutScope) -> String {
        switch scope {
        case .anyApp: LayoutStore.anyID
        case .app(let app): app
        case .appContext(let app, let context): contextLayoutID(app: app, context: context)
        }
    }

    private func makeLayout(_ id: String, _ scope: LayoutScope) -> Layout {
        switch scope {
        case .anyApp: return Layout(id: id, name: tr("action.layouts.anyApplication", "Any Application"), device: device)
        case .appContext(let app, let context):
            return Layout(id: id, name: ModuleCatalog.module(forApp: app)?.name ?? storedName(app) ?? Self.fallbackName(app),
                          device: device, app: app, context: context)
        case .app(let app):
            if let module = ModuleCatalog.module(forApp: app), id == module.layerID {
                var screen = defaultScreens[id] ?? Layout(id: id, name: module.name, device: device, isLayer: true)
                screen.device = device
                return screen
            }
            if let off = Self.switchedOffRecipe(forApp: app), id == off.screen?.layer {
                return Layout(id: id, name: off.name, device: device, isLayer: true)
            }
            return Layout(id: id, name: ModuleCatalog.module(forApp: app)?.name ?? storedName(app) ?? Self.fallbackName(app),
                          device: device, app: app)
        }
    }

    /// The last part of a bundle id, for an app whose name is not known.
    public static func fallbackName(_ bundleID: String) -> String { bundleID.split(separator: ".").last.map(String.init) ?? bundleID }

    // MARK: Screen

    /// The scope's screen as stored (a built-in app's built-in screen while none is stored); empty when there is none.
    public func screen(_ scope: LayoutScope) -> Layout {
        let id = screenLayoutID(scope)
        return layout(id) ?? makeLayout(id, scope)
    }

    /// True when the scope has a screen of its own (a built-in one counts); false: the device keeps what it showed.
    public func hasScreen(_ scope: LayoutScope) -> Bool { !screen(scope).blocks.isEmpty }

    /// The screen as the device shows it: with the pinned blocks on it.
    public func shownScreen(_ scope: LayoutScope) -> Layout { LayoutResolver.withPinned(screen(scope), pinned) }

    public func isPinned(_ key: Int) -> Bool { pinned.contains { $0.keys.contains(key) } }

    /// The block that draws `key` on the shown screen, and whether it is pinned.
    public func block(at key: Int, _ scope: LayoutScope) -> (block: Block, pinned: Bool)? {
        if let block = pinned.first(where: { $0.keys.contains(key) }) { return (block, true) }
        return screen(scope).block(covering: key).map { ($0, false) }
    }

    private mutating func editScreen(_ scope: LayoutScope, _ change: (inout Layout) -> Void) {
        let id = screenLayoutID(scope)
        update(id, made: makeLayout(id, scope), change)
    }

    /// Puts a one-key action on a display key. On a pinned key it changes the pinned key (every app); else the scope's
    /// screen. Whatever block covered the key goes, whole (a block never shows in part). `.builtIn` clears the key.
    public mutating func setDisplayKey(_ key: Int, to action: Action, label: String? = nil, in scope: LayoutScope) {
        guard (1...12).contains(key) else { return }
        guard action != .builtIn else { clearDisplayKey(key, in: scope); return }
        var block = Block.action(action, key: key)
        if let label = Self.cleanLabel(label) { block.labels[key] = label }
        if isPinned(key) {
            pinned = pinned.filter { !$0.keys.contains(key) } + [block]
        } else {
            editScreen(scope) { $0.blocks = $0.blocks.filter { !$0.keys.contains(key) } + [block] }
        }
    }

    /// Longest label a key takes (two short lines on the device).
    public static let labelLimit = 24

    static func cleanLabel(_ text: String?) -> String? {
        guard let text else { return nil }
        // The layout validator's rule for a label: the text rule, at most `labelLimit` Unicode scalars.
        let trimmed = RecipeText.fitted(text.trimmingCharacters(in: .whitespacesAndNewlines), limit: labelLimit)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Changes a key's own label (nil or empty: the action's text again). Only a one-key action block has one.
    public mutating func setLabel(_ label: String?, forKey key: Int, in scope: LayoutScope) {
        let clean = Self.cleanLabel(label)
        func change(_ blocks: inout [Block]) {
            guard let index = blocks.firstIndex(where: { $0.keys == [key] && $0.kind == "action" }) else { return }
            blocks[index].labels[key] = clean
        }
        if isPinned(key) { change(&pinned) } else { editScreen(scope) { change(&$0.blocks) } }
    }

    /// Empties a display key: the block covering it goes, whole (also a pinned one).
    public mutating func clearDisplayKey(_ key: Int, in scope: LayoutScope) {
        if isPinned(key) { pinned.removeAll { $0.keys.contains(key) }; return }
        guard screen(scope).block(covering: key) != nil else { return }
        editScreen(scope) { $0.blocks.removeAll { $0.keys.contains(key) } }
    }

    /// The keys a block of `size` keys covers when placed at `key`: a row of 1–3 neighbours in the key's group, starting at
    /// the key or moved left to fit; 6 is the key's whole group. Nil for a size no block has.
    public static func keys(forSize size: Int, at key: Int) -> [Int]? {
        guard (1...12).contains(key) else { return nil }
        let groups = [[[1, 2, 3], [7, 8, 9]], [[4, 5, 6], [10, 11, 12]]]
        guard let group = groups.first(where: { $0.flatMap { $0 }.contains(key) }) else { return nil }
        if size == 6 { return (group[0] + group[1]).sorted() }
        guard (1...3).contains(size), let row = group.first(where: { $0.contains(key) }) else { return nil }
        let start = min(row.firstIndex(of: key)!, row.count - size)
        return Array(row[start..<start + size])
    }

    /// Places a module's live block of `size` keys at `key` on the scope's screen (pinned blocks there go, whole). The
    /// keys it took, or nil when the block doesn't come in that size.
    @discardableResult
    public mutating func placeBlock(_ kind: String, size: Int, at key: Int, in scope: LayoutScope) -> [Int]? {
        if let known = ModuleCatalog.block(kind)?.block, !known.sizes.contains(size) { return nil }
        guard let keys = Self.keys(forSize: size, at: key) else { return nil }
        let taken = Set(keys)
        pinned.removeAll { !taken.isDisjoint(with: $0.keys) }
        editScreen(scope) { $0.blocks = $0.blocks.filter { taken.isDisjoint(with: $0.keys) } + [Block(kind: kind, keys: keys)] }
        return keys
    }

    // MARK: Built blocks (stage 4b)

    /// Places a built block at `key` on the scope's screen: its size in a row of the key's group, moved left to fit.
    /// What it covers goes, whole (pinned blocks too). The keys it took.
    @discardableResult
    public mutating func placeBuilt(_ built: BuiltBlock, at key: Int, in scope: LayoutScope) -> [Int]? {
        guard BuiltBlock.sizes.contains(built.size), let keys = Self.keys(forSize: built.size, at: key) else { return nil }
        let taken = Set(keys)
        pinned.removeAll { !taken.isDisjoint(with: $0.keys) }
        editScreen(scope) { $0.blocks = $0.blocks.filter { taken.isDisjoint(with: $0.keys) } + [Block.built(built, keys: keys)] }
        return keys
    }

    /// A built block changed in the library: every copy on a screen (and pinned) takes its new look and action. Each copy
    /// keeps its own size and place. How many copies changed.
    @discardableResult
    public mutating func updateBuilt(_ built: BuiltBlock) -> Int {
        var count = 0
        func change(_ blocks: inout [Block]) {
            for i in blocks.indices where blocks[i].built?.id == built.id {
                var copy = built
                copy.size = blocks[i].built!.size
                if blocks[i].built != copy { blocks[i].built = copy; count += 1 }
            }
        }
        for i in layouts.indices { change(&layouts[i].blocks) }
        for i in contextLayouts.indices { change(&contextLayouts[i].blocks) }
        change(&pinned)
        return count
    }

    /// The sizes the block on `key` can take: a module's block its sizes, a built block 1–3 keys, a one-key action 1.
    public func sizes(ofBlockAt key: Int, _ scope: LayoutScope) -> [Int] {
        guard let block = block(at: key, scope)?.block else { return [] }
        if block.kind == Block.builtKind { return BuiltBlock.sizes }
        return ModuleCatalog.block(block.kind)?.block.sizes ?? [block.keys.count]
    }

    /// Gives the block on `key` another size: it starts at its first key (moved left to fit) and takes what it then
    /// covers, whole. The keys it took, or nil when it doesn't come in that size.
    @discardableResult
    public mutating func resizeBlock(at key: Int, to size: Int, in scope: LayoutScope) -> [Int]? {
        guard let found = block(at: key, scope), sizes(ofBlockAt: key, scope).contains(size),
              let first = found.block.keys.min(), let keys = Self.keys(forSize: size, at: first) else { return nil }
        var block = found.block
        block.keys = keys
        block.built?.size = size
        block.actions = block.actions.filter { keys.contains($0.key) }
        block.labels = block.labels.filter { keys.contains($0.key) }
        let taken = Set(keys)
        if found.pinned {
            pinned = pinned.filter { $0 != found.block && taken.isDisjoint(with: $0.keys) } + [block]
        } else {
            pinned.removeAll { !taken.isDisjoint(with: $0.keys) }
            editScreen(scope) { $0.blocks = $0.blocks.filter { $0 != found.block && taken.isDisjoint(with: $0.keys) } + [block] }
        }
        return keys
    }

    /// The built blocks the scope's screen uses (each once, by id), for an export.
    public func builtBlocks(_ scope: LayoutScope) -> [BuiltBlock] {
        var seen = Set<String>()
        return screen(scope).blocks.compactMap(\.built).filter { seen.insert($0.id).inserted }
    }

    /// Keeps the block on `key` on every screen: it moves from the scope's screen into the pinned blocks (pinned blocks it
    /// overlaps go, whole).
    public mutating func pin(_ key: Int, from scope: LayoutScope) {
        guard !isPinned(key), let block = screen(scope).block(covering: key) else { return }
        let taken = Set(block.keys)
        pinned = pinned.filter { taken.isDisjoint(with: $0.keys) } + [block]
        editScreen(scope) { $0.blocks.removeAll { $0 == block } }
    }

    /// Stops keeping the block on `key` on every screen: it moves back into the scope's screen (what it covered there
    /// goes, whole).
    public mutating func unpin(_ key: Int, into scope: LayoutScope) {
        guard let block = pinned.first(where: { $0.keys.contains(key) }) else { return }
        pinned.removeAll { $0 == block }
        let taken = Set(block.keys)
        editScreen(scope) { $0.blocks = $0.blocks.filter { taken.isDisjoint(with: $0.keys) } + [block] }
    }

    /// The scope's screen goes back to how it was made: the built-in screen for a built-in app, else empty.
    public mutating func resetScreen(_ scope: LayoutScope) {
        let id = screenLayoutID(scope)
        let recipeLayers = Set(RecipeRegistry.current.allRecipes.compactMap { $0.app?.screen?.layer })
        if LayoutContext.isContextLayoutID(id) {
            if let index = contextLayouts.firstIndex(where: { $0.id == id }) { contextLayouts[index].blocks = [] }
        } else if recipeLayers.contains(id) { layouts.removeAll { $0.id == id && $0.isLayer } }
        else if let index = layouts.firstIndex(where: { $0.id == id }) { layouts[index].blocks = [] }
    }

    // MARK: Contexts (the settings screen for them comes later; these are what it needs)

    /// The app's context layouts, by context.
    public func contextLayouts(forApp app: String) -> [Layout] {
        contextLayouts.filter { $0.app == app }.sorted { ($0.context ?? "") < ($1.context ?? "") }
    }

    /// Makes the app's layout for a context, as a copy of the app's screen as the settings show it (a built-in app's
    /// built-in screen while none is stored). Its side keys start empty: each falls back to the app's, then to Any
    /// Application's. False for an id that isn't a context id, an empty app, or a context the app already has.
    @discardableResult
    public mutating func addContext(_ context: String, forApp app: String) -> Bool {
        guard LayoutContext.isValid(context), !app.isEmpty, !app.contains(LayoutContext.separator),
              !contextLayouts.contains(where: { $0.app == app && $0.context == context }) else { return false }
        let scope = LayoutScope.appContext(app, context: context)
        var layout = makeLayout(screenLayoutID(scope), scope)
        layout.blocks = screen(.app(app)).blocks
        contextLayouts.append(layout)
        return true
    }

    /// Removes the app's layout for a context (its screen and side keys). True when there was one.
    @discardableResult
    public mutating func removeContext(_ context: String, forApp app: String) -> Bool {
        let before = contextLayouts.count
        contextLayouts.removeAll { $0.app == app && $0.context == context }
        return contextLayouts.count != before
    }

    // MARK: Side keys

    /// What the scope sets for a side key (`.builtIn`: nothing set here).
    public func sideKey(_ name: String, in scope: LayoutScope) -> Action { layout(keysLayoutID(scope))?.keys[name] ?? .builtIn }

    /// What the key does in the scope, and where that comes from: the scope's own setting, else Any Application's (for an
    /// app), else nil (the key's built-in job).
    public func effectiveSideKey(_ name: String, in scope: LayoutScope) -> (action: Action, from: LayoutScope?) {
        let own = sideKey(name, in: scope)
        if own != .builtIn { return (own, scope) }
        // A context leaves a key to the app's own layout, then to Any Application.
        if case .appContext(let app, _) = scope, case let mine = sideKey(name, in: .app(app)), mine != .builtIn { return (mine, .app(app)) }
        if scope != .anyApp, case let any = sideKey(name, in: .anyApp), any != .builtIn { return (any, .anyApp) }
        return (.builtIn, nil)
    }

    /// Sets a side key in the scope; `.builtIn` removes the setting (an app then uses Any Application's).
    public mutating func setSideKey(_ name: String, to action: Action, in scope: LayoutScope) {
        let id = keysLayoutID(scope)
        if action == .builtIn, layout(id) == nil { return }
        update(id, made: makeLayout(id, scope)) { $0.keys[name] = action == .builtIn ? nil : action }
    }

    /// The scopes (Any Application and apps) that set this side key, with their action.
    public func sideKeyElsewhere(_ name: String) -> [(scope: LayoutScope, action: Action)] {
        var out: [(LayoutScope, Action)] = []
        if case let any = sideKey(name, in: .anyApp), any != .builtIn { out.append((.anyApp, any)) }
        for app in apps { if case let own = sideKey(name, in: .app(app)), own != .builtIn { out.append((.app(app), own)) } }
        return out
    }
}

// MARK: Focus settings, as the Apps tab changes them

public extension FocusSettings {
    /// Forgets an app: its behaviour and snap, and any part kept on it (that part follows again).
    mutating func removeApp(_ bundleID: String) {
        apps[bundleID] = nil
        for (part, focus) in parts where focus == .app(bundleID) { parts[part] = nil }
    }

    /// Keeps a part on an app, or lets it follow (only when it was kept on this app: turning off "Keep the cap on Xcode"
    /// doesn't free the cap from SolidCraft).
    mutating func keep(_ part: FocusPart, on bundleID: String, _ on: Bool) {
        if on { parts[part] = .app(bundleID) } else if parts[part] == .app(bundleID) { parts[part] = nil }
    }

    /// The app a part is kept on, if any.
    func keeper(of part: FocusPart) -> String? { if case .app(let app) = self.part(part) { app } else { nil } }
}
