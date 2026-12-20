import Foundation

// Special actions of any device with a recipe, by key id: hold one key, press another (docs/history/DESIGN-device-recipe.md,
// "Stage D, part 2"). `SpecialActions` is the same for the Enterprise alone, by its own key names; both read and write the
// same stored names for it. Pure data and the stored settings.

/// Hold `first`, press `second`: two key ids of one device's recipe.
public struct KeyPair: Hashable, Sendable {
    public var first: String
    public var second: String
    public init(_ first: String, _ second: String) { self.first = first; self.second = second }
    public init(_ pair: SpecialPair) { self.init(pair.first.rawValue, pair.second.rawValue) }

    /// "shift.lock", as in the settings key (a key id holds no dot).
    public var text: String { first + "." + second }
    public init?(text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts.allSatisfy({ RecipeValidator.matches($0, RecipeValidator.keyPattern) }) else { return nil }
        self.init(parts[0], parts[1])
    }
}

/// Which pair of one device runs which action: the recipe's pairs, changed by what the user stored.
public struct DevicePairs: Equatable, Sendable {
    /// Only pairs the recipe's keys allow, and never `.builtIn` or `.nothing` (a pair that is off is not in here).
    public private(set) var actions: [KeyPair: Action]
    /// The recipe's own pairs.
    public let defaults: [KeyPair: Action]
    /// Per app (bundle id): a pair of its own, or `.nothing` for one of Any Application's pairs that is off in that app
    /// (`special.<device>.pair.<first>.<second>.app.<bundle>`, an added device's `device.<device>.pair.….app.<bundle>`).
    public private(set) var apps: [String: [KeyPair: Action]] = [:]
    private let device: String
    private let keys: [DeviceRecipe.Key]

    public init(recipe: DeviceRecipe) {
        device = recipe.settingsKey; keys = recipe.keys
        defaults = Dictionary(recipe.pairs.map { (KeyPair($0.first, $0.second), $0.run) }, uniquingKeysWith: { a, _ in a })
        actions = defaults
    }

    /// A pair the device can report: two of its keys, and the first may be held.
    public func isValid(_ pair: KeyPair) -> Bool {
        pair.first != pair.second && keys.contains { $0.id == pair.first && $0.canHold } && keys.contains { $0.id == pair.second }
    }

    /// Sets a pair's action; nil, `.nothing` or `.builtIn` turns the pair off. Invalid pairs are ignored.
    public mutating func set(_ action: Action?, for pair: KeyPair) {
        guard isValid(pair) else { return }
        if let action, action != .builtIn, action != .nothing { actions[pair] = action } else { actions[pair] = nil }
    }

    // MARK: Per app

    /// Sets what a pair does in one app: an action of its own, `.nothing` to turn one of Any Application's pairs off there,
    /// nil to follow Any Application again. Invalid pairs are ignored.
    public mutating func setApp(_ action: Action?, for pair: KeyPair, app: String) {
        guard isValid(pair) else { return }
        var own = apps[app] ?? [:]
        if let action, action != .builtIn { own[pair] = action } else { own[pair] = nil }
        apps[app] = own.isEmpty ? nil : own
    }

    /// Every pair one app changes (its own and the ones it turned off).
    public func appActions(_ app: String) -> [KeyPair: Action] { apps[app] ?? [:] }

    /// Removes everything an app changed: it follows Any Application again.
    public mutating func resetApp(_ app: String) { apps[app] = nil }

    /// The pairs that run while `app` has the keys: Any Application's, changed by the app's own. nil: Any Application's.
    public func effective(for app: String?) -> [KeyPair: Action] {
        Self.merged(actions, app.flatMap { apps[$0] } ?? [:])
    }

    /// Any Application's pairs with one app's changes on top (`.nothing` turns a pair off).
    public static func merged(_ any: [KeyPair: Action], _ overrides: [KeyPair: Action]) -> [KeyPair: Action] {
        var value = any
        for (pair, action) in overrides {
            if action == .nothing || action == .builtIn { value[pair] = nil } else { value[pair] = action }
        }
        return value
    }

    /// Where a pair of an app's list comes from.
    public enum Source: Hashable, Sendable {
        /// One of Any Application's pairs, as Any Application has it.
        case fromAny
        /// One of Any Application's pairs, turned off in this app.
        case offHere
        /// A pair only this app has (or one it gives another action).
        case onlyHere
    }

    /// One line of an app's list: Any Application's pairs that are on (each from Any Application or off here), then the
    /// app's own.
    public struct AppRow: Hashable, Sendable {
        public var pair: KeyPair
        /// What runs in the app; nil when the pair is off there.
        public var action: Action?
        public var source: Source
    }

    public func appRows(_ app: String) -> [AppRow] {
        let own = apps[app] ?? [:]
        let order = keyOrder
        let inherited = actions.keys.sorted(by: order).map { pair -> AppRow in
            switch own[pair] {
            case nil: AppRow(pair: pair, action: actions[pair], source: .fromAny)
            case .nothing?, .builtIn?: AppRow(pair: pair, action: nil, source: .offHere)
            case let action?: AppRow(pair: pair, action: action, source: .onlyHere)
            }
        }
        let added = own.filter { actions[$0.key] == nil && $0.value != .nothing && $0.value != .builtIn }.keys.sorted(by: order)
            .map { AppRow(pair: $0, action: own[$0], source: .onlyHere) }
        return inherited + added
    }

    /// The apps that change any pair, by bundle id.
    public var appsWithOwn: [String] { apps.keys.sorted() }

    private var keyOrder: (KeyPair, KeyPair) -> Bool {
        let keys = keys
        func place(_ id: String) -> Int { keys.firstIndex { $0.id == id } ?? keys.count }
        return { (place($0.first), place($0.second)) < (place($1.first), place($1.second)) }
    }

    /// The keys that may be held first, in the recipe's order.
    public var firstKeys: [DeviceRecipe.Key] { keys.filter(\.canHold) }
    public var differsFromDefaults: Bool { actions != defaults }

    /// One line of the settings' list. `action` is nil when it is off (only a default pair can be off and listed).
    public struct Row: Hashable, Sendable {
        public var pair: KeyPair
        public var action: Action?
        public var isDefault: Bool
        public var isOn: Bool { action != nil }
    }

    /// The recipe's pairs (on or off) first, then the user's own, each group in the recipe's key order.
    public var rows: [Row] {
        func place(_ id: String) -> Int { keys.firstIndex { $0.id == id } ?? keys.count }
        let order: (KeyPair, KeyPair) -> Bool = { (place($0.first), place($0.second)) < (place($1.first), place($1.second)) }
        return defaults.keys.sorted(by: order).map { Row(pair: $0, action: actions[$0], isDefault: true) }
            + actions.keys.filter { defaults[$0] == nil }.sorted(by: order).map { Row(pair: $0, action: actions[$0], isDefault: false) }
    }

    // MARK: Stored

    /// The Enterprise's pairs keep their stored names; an added device's are `device.<device>.pair.<first>.<second>`.
    static func prefix(device: String) -> String {
        device == DeviceKind.spaceMouseEnterprise.settingsKey ? SpecialActions.pairPrefix(device: device) : "device." + device + ".pair."
    }

    /// The recipe's pairs, changed by what is stored: an action's text, `none` for one of them that is off. Unknown text (a
    /// newer version wrote it), an action that can't run and pairs the recipe's keys don't allow are skipped.
    public static func load(from settings: UserDefaults, recipe: DeviceRecipe) -> DevicePairs {
        var value = DevicePairs(recipe: recipe)
        let prefix = prefix(device: recipe.settingsKey)
        for (key, stored) in settings.dictionaryRepresentation() where key.hasPrefix(prefix) {
            guard let text = stored as? String, let action = Action(text: text) else { continue }
            let rest = String(key.dropFirst(prefix.count))
            if let found = appPair(rest) { value.setApp(action, for: found.0, app: found.1) }
            else if let pair = KeyPair(text: rest) { value.set(action, for: pair) }
        }
        return value
    }

    /// The text after a device's pair prefix of an app's pair: "shift.lock.app.com.example.cad" → (shift + lock, the app).
    static let appInfix = ".app."
    static func appPair(_ rest: String) -> (KeyPair, String)? {
        guard let range = rest.range(of: appInfix), let pair = KeyPair(text: String(rest[..<range.lowerBound])) else { return nil }
        let app = String(rest[range.upperBound...])
        guard StoredKeys.isDotted(Substring(app), maxLength: 155) else { return nil }
        return (pair, app)
    }

    /// The pairs each app changes on a device, without its recipe (own mode's controller has the Enterprise's keys by name):
    /// bundle id → pair → action (`.nothing`: off in that app). `isValid` says which pairs the device can report.
    public static func loadApps(from settings: UserDefaults, device: String, isValid: (KeyPair) -> Bool) -> [String: [KeyPair: Action]] {
        let prefix = prefix(device: device)
        var apps: [String: [KeyPair: Action]] = [:]
        for (key, stored) in settings.dictionaryRepresentation() where key.hasPrefix(prefix) {
            guard let text = stored as? String, let action = Action(text: text), action != .builtIn,
                  let found = appPair(String(key.dropFirst(prefix.count))), isValid(found.0) else { continue }
            apps[found.1, default: [:]][found.0] = action
        }
        return apps
    }

    /// Stores only what differs from the recipe's pairs. A stored pair the recipe no longer allows stays as it is.
    public func save(to settings: UserDefaults) {
        let prefix = Self.prefix(device: device)
        let stored = settings.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }.compactMap { KeyPair(text: String($0.dropFirst(prefix.count))) }
        for pair in Set(stored).union(defaults.keys).union(actions.keys) where isValid(pair) {
            let key = prefix + pair.text
            if actions[pair] == defaults[pair] { settings.removeObject(forKey: key) }
            else { settings.set((actions[pair] ?? .nothing).text, forKey: key) }
        }
        // Each app's own pairs: written as they are, and a stored one the app no longer has goes.
        for key in settings.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            guard let found = Self.appPair(String(key.dropFirst(prefix.count))), isValid(found.0), apps[found.1]?[found.0] == nil else { continue }
            settings.removeObject(forKey: key)
        }
        for (app, own) in apps {
            for (pair, action) in own { settings.set(action.text, forKey: prefix + pair.text + Self.appInfix + app) }
        }
    }
}
