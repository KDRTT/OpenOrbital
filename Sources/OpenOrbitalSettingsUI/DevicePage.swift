import Foundation
import OpenOrbitalCore

// What a device's settings page shows, from its recipe (docs/history/DESIGN-device-recipe.md, "Settings tabs from `has`" and
// "Stage D, part 2"). Pure: the views draw these lists and decide nothing about a device themselves, so a test can say
// what each device gets.

/// A tab of a device page. The raw values are stored under `ui.…Tab` and never change; the shown title is `title`.
enum DeviceTab: String, CaseIterable, Identifiable {
    case device = "Device", apps = "Apps", screen = "Screen", keys = "Keys", special = "Special", scrolling = "Scrolling", cap = "Cap",
         buttons = "Buttons", tools = "Tools"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .device: tr("settings.device.enterprise.tab.device", "Device")
        case .apps: tr("settings.device.enterprise.tab.apps", "Apps")
        case .screen: tr("settings.device.enterprise.tab.screen", "Screen")
        case .keys: tr("settings.device.enterprise.tab.keys", "Keys")
        case .special: tr("settings.device.enterprise.tab.special", "Special")
        case .scrolling: tr("settings.device.cadMouse.tab.scrolling", "Scrolling")
        case .cap: tr("settings.device.enterprise.tab.cap", "Cap")
        case .buttons: tr("settings.device.cadMouse.tab.buttons", "Buttons")
        case .tools: tr("settings.device.enterprise.tab.tools", "Tools")
        }
    }
}

/// A segment of an app's own bar. The raw values (`overview`, `screen`, …) are stored under `ui.appTab.<settingsKey>`; the
/// shown title is `title(for:)`.
enum AppPart: String, CaseIterable, Identifiable {
    case overview, screen, keys, special, cap
    var id: String { rawValue }

    /// The segment a tab of the device bar became (a tab stored before the app bar).
    init?(tab: DeviceTab) {
        switch tab {
        case .screen: self = .screen
        case .keys: self = .keys
        case .special: self = .special
        case .cap: self = .cap
        default: return nil
        }
    }
    /// The keys' part is "Buttons" on a device without a screen, as its tab was.
    func title(for page: DevicePage) -> String {
        switch self {
        case .overview: tr("settings.apps.tab.overview", "Overview")
        case .screen: DeviceTab.screen.title
        case .keys: page.hasScreen ? DeviceTab.keys.title : DeviceTab.buttons.title
        case .special: DeviceTab.special.title
        case .cap: DeviceTab.cap.title
        }
    }
}

/// What the cap does in an app, from its recipe (never from its name): SolidCraft's provider moves the view through the
/// navigation bridge; a recipe that asks for `motion` receives the movement over the stream; Claude's provider scrolls
/// when the cap is tilted; anything else gets nothing (`StandaloneController.capMoved`: modules first, then the stream,
/// then tilt scrolling).
enum CapRole: Hashable {
    case bridge, stream, scroll, none

    /// The role of an app on a device that can do `roles`. `recipe`: the app's recipe that is on; nil for none.
    static func of(_ recipe: AppRecipe?, roles: Set<CapRole>) -> CapRole {
        guard let recipe else { return .none }
        let role: CapRole = recipe.provider == "solidcraft" ? .bridge : recipe.motion != nil ? .stream : recipe.provider == "claude" ? .scroll : .none
        return roles.contains(role) ? role : .none
    }
}

/// Where the Apps tab opens and which segment, per device (`ui.appsPage`, `ui.appTab.<settingsKey>`). A tab stored before
/// the app bar (Screen, Keys, Special or Cap under `ui.enterpriseTab` …) becomes Apps on the page of the scope in
/// `ui.configure` (Any Application unless an app was chosen there), on that segment. Window state only: `ui.*` is never
/// in a backup.
enum RememberedPlace {
    static let appsPageKey = "ui.appsPage"
    static func appTabKey(_ device: String) -> String { "ui.appTab." + device }

    /// Turns an older stored tab of a device with an app bar into the new place. True when something changed.
    @discardableResult
    /// `buttonsAreKeys`: the device's Buttons tab was its keys in layouts (an added device), now the keys' segment.
    static func migrate(_ defaults: UserDefaults, tabKey: String, device: String, hasAppBar: Bool, buttonsAreKeys: Bool = false) -> Bool {
        guard hasAppBar, let stored = defaults.string(forKey: tabKey),
              let tab = DeviceTab(rawValue: stored), let part = AppPart(tab: tab) ?? (buttonsAreKeys && tab == .buttons ? .keys : nil)
        else { return false }
        defaults.set(DeviceTab.apps.rawValue, forKey: tabKey)
        defaults.set(part.rawValue, forKey: appTabKey(device))
        defaults.set(true, forKey: appsPageKey)
        return true
    }
}

struct DevicePage {
    let recipe: DeviceRecipe

    var kind: DeviceKind { DeviceKind(settingsKey: recipe.settingsKey) }
    var driver: DeviceDrivers.Driver? { recipe.knownDriver }
    /// Read by the app's generic reader, from a recipe alone (no core driver).
    var isAdded: Bool { driver == nil }
    var hasScreen: Bool { recipe.has.screen != nil && driver?.screen != nil }

    /// The tabs the recipe gives the device (`DeviceRecipe.tabs`), before the parts that belong to apps move under Apps.
    var recipeTabs: [DeviceTab] { recipe.tabs.compactMap(DeviceTab.init(rawValue:)) }

    /// The device bar. A device with at least two parts that can differ per app (`appParts`) gets Apps, and those parts move
    /// under each app's own bar (docs/history/PLAN-app-layouts.md, "An app's own bar"); the others keep their tabs.
    var tabs: [DeviceTab] {
        guard hasAppBar else { return recipeTabs }
        let moved: Set<DeviceTab> = keyStore == .layouts ? [.apps, .screen, .keys, .special, .cap, .buttons] : [.apps, .screen, .keys, .special, .cap]
        let rest = recipeTabs.filter { !moved.contains($0) }
        return [.device, .apps] + rest.filter { $0 != .device }
    }

    /// The parts of the device that can differ per app, in the app bar's order: the screen, keys whose actions are in
    /// layouts, special actions, the cap.
    var appParts: [AppPart] {
        var parts: [AppPart] = []
        if hasScreen { parts.append(.screen) }
        if keyStore == .layouts && !recipe.keys.isEmpty { parts.append(.keys) }
        if recipeTabs.contains(.special) { parts.append(.special) }
        if recipe.has.cap != nil { parts.append(.cap) }
        return parts
    }

    /// Apps with their own bar: only for two parts or more (a bar of one segment is never shown).
    var hasAppBar: Bool { appParts.count >= 2 }

    /// Moves an older stored tab of this device to the app bar's place (`RememberedPlace`).
    func migrateRememberedTab(_ defaults: UserDefaults) {
        RememberedPlace.migrate(defaults, tabKey: DeviceSettingsView.tabKey(recipe.settingsKey), device: recipe.settingsKey,
                                hasAppBar: hasAppBar, buttonsAreKeys: keyStore == .layouts)
    }

    /// The segments of an app's bar: Overview first for an app, not for Any Application (it has no follow behaviour).
    func appBar(anyApp: Bool) -> [AppPart] { anyApp ? appParts : [.overview] + appParts }

    /// What the cap can do in an app on this device: the SpaceMouse Wireless only drives SolidCraft; the others also feed
    /// the motion stream, and scroll when tilted (`capScrolls`).
    var capRoles: Set<CapRole> {
        if keyStore == .wireless { return [.bridge] }
        return capScrolls ? [.bridge, .stream, .scroll] : [.bridge, .stream]
    }
    /// The tab a page opens on the first time: what the device is for.
    var firstTab: DeviceTab { hasScreen || isAdded ? .device : tabs.first { $0 != .device } ?? .device }

    /// The rows of the Device tab, in order.
    enum Row: String {
        /// Own Screen or 3DxWare, for a device with a screen.
        case mode
        case connection, battery, firmware, productID
        /// 3DxWare is installed.
        case threeDxWare
        /// What became of an added device that can't be used.
        case problem
        case recipeSwitch
    }
    var deviceRows: [Row] {
        var rows: [Row] = hasScreen ? [.mode, .connection] : [.connection]
        if recipe.has.battery { rows.append(.battery) }
        if recipe.has.pointer { rows.append(.firmware) }
        rows.append(hasScreen ? .threeDxWare : .productID)
        if isAdded { rows.append(.problem) }
        return rows + [.recipeSwitch]
    }

    /// The Cap tab also turns the scroll direction around. The SpaceMouse Wireless only drives SolidCraft.
    var capScrolls: Bool { hasScreen || isAdded }

    /// Where the actions of the keys are stored, and so what edits them.
    enum KeyStore { case layouts, cadMouse, wireless }
    var keyStore: KeyStore {
        switch driver {
        case DeviceDrivers.cadMouse: .cadMouse
        case DeviceDrivers.receiver: .wireless
        default: .layouts
        }
    }

    /// The checks of the Tools tab.
    enum Check: String { case accessibility, threeDxWare, profile, smartScrolling, extraButtons }
    var checks: [Check] {
        switch driver {
        case DeviceDrivers.enterprise: [.accessibility, .threeDxWare, .profile]
        case DeviceDrivers.cadMouse: [.accessibility, .smartScrolling, .extraButtons]
        default: []
        }
    }

    /// How wide a drawing is on the page: several share the column.
    func width(of drawing: LineArtDrawing) -> CGFloat {
        let wide = drawing.size.width > drawing.size.height * 1.2, tall = drawing.size.width < drawing.size.height * 0.8
        if wide { return 270 }
        return recipe.drawings.count > 1 ? 210 : (tall ? 250 : 220)
    }
}

extension DeviceRecipe {
    /// What a key does when nothing is assigned, in one sentence, as the settings say it.
    func does(_ key: Key) -> String {
        switch key.job {
        case .key: shownDoes(ofKey: key.id) ?? tr("action.keyDoes.nothingYet", "Does nothing yet.")
        case .screenKey: tr("action.keyDoes.runsCommand", "Runs the command shown on the screen above it.")
        case .showScreen: tr("action.keyDoes.showsScreen", "Shows the screen chosen for it under Apps › Layers over all apps.")
        case .lock: knownDriver == nil ? tr("action.keyDoes.locksApp", "Locks the device to the app in front.")
            : tr("action.keyDoes.lock", "Locks the cap to the app in front. In SolidCraft it locks rotation.")
        }
    }

    /// A pair the settings start a new special action with: a key that does nothing alone and starts no pair yet, then the
    /// first ordinary key.
    var newPair: KeyPair? {
        let free = keys.filter { key in key.canHold && !pairs.contains { $0.first == key.id } }
        guard let first = free.first(where: \.modifier) ?? free.first(where: { $0.job == .key }) ?? keys.first(where: \.canHold),
              let second = keys.first(where: { $0.job == .key && $0.id != first.id }) ?? keys.first(where: { $0.id != first.id }) else { return nil }
        return KeyPair(first.id, second.id)
    }

    /// "No key slowed", or "Fit acts on release".
    func slowedNote(_ pair: KeyPair) -> String {
        key(pair.first)?.modifier == true ? tr("action.special.noKeySlowed", "No key slowed")
            : tr("action.special.actsOnRelease", "{key} acts on release", ["key": shownLabel(ofKey: pair.first) ?? pair.first])
    }

    /// Why a pair can't be added to `pairs`, in words; nil when it can.
    func problem(adding pair: KeyPair, to pairs: DevicePairs) -> String? {
        let first = shownLabel(ofKey: pair.first) ?? pair.first, second = shownLabel(ofKey: pair.second) ?? pair.second
        if pair.first == pair.second { return tr("action.special.problem.sameKey", "Pick two different keys.") }
        if !pairs.isValid(pair) {
            return tr("action.special.problem.cannotStart", "{key} can't be held for a pair: the device doesn't report it while another key is down, or it acts while held.", ["key": first])
        }
        if pairs.actions[pair] != nil || pairs.defaults[pair] != nil {
            return tr("action.special.problem.duplicate", "{first} then {second} is already in the list.", ["first": first, "second": second])
        }
        return nil
    }
}
