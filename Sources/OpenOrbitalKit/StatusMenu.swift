import Foundation

// The menu-bar menu as plain values, built from the recipes, the mode, own mode's state and the settings. The app only
// turns it into menu items and routes the actions. No app is named here: an app's line and its switches come from the
// recipe's name and its provider's `quickSwitches`, a device's from its recipe and its driver's.

/// A V key that shows a screen (for the menu's Screen submenu).
public struct ScreenChoice: Equatable, Sendable {
    /// "V1", "V2", "V3".
    public var key: String
    /// The layer id it shows.
    public var layer: String
    /// The name of the recipe whose screen it is.
    public var name: String

    public init(key: String, layer: String, name: String) { self.key = key; self.layer = layer; self.name = name }
}

/// What the Lock key would do now (own mode).
public enum LockChoice: Equatable, Sendable {
    /// Release the lock into this app (its name).
    case unlock(app: String)
    /// Lock into the app in front (its name).
    case lock(app: String)
    /// A module takes the Lock key; the title says what it does ("Lock Rotation").
    case module(title: String)
    /// No app to lock into (none known in front, or Open Orbital itself).
    case nothing
}

/// What a menu item does. The app routes each to the same call the device or the settings screens use.
public enum MenuAction: Hashable, Sendable {
    case chooseMode(AppMode)
    /// Show the screen of this V key ("V1").
    case showScreen(key: String)
    case followApps
    case toggleLock
    case setShowSessions(Bool)
    case setUsageWindow(UsageWindow)
    case setLEDAttention(Bool)
    case setScrollInverted(Bool)
    case setCadMouseSmoothScrolling(Bool)
    /// Open the settings window on this device's page (its recipe's settings key).
    case openDeviceSettings(String)
    case openSettings, openSetup, toggleStartAtLogin, openAbout, quit
    /// Help: the diagnostic report (shown, then saved where the user chooses) and the app's log in the Finder.
    case saveDiagnosticReport, showLog
    /// Stage B: "Add Recipe…" (an open panel), and the line for files waiting in the Recipes folder (General › Recipes;
    /// the app never opens a review by itself for those).
    case addRecipe, showWaitingRecipes
    /// Stage E: opens the review sheet of an AI assistant's proposal (its id). Only this click opens one.
    case reviewProposal(String)
    /// Stage E: opens the window where the user answers an assistant's request (`w-…` to watch a device, `m-…` to read an
    /// app's menus), or sees the session that runs. Only this click opens one.
    case answerAssistant(String)
}

/// A waiting proposal as the menu names it.
public struct ProposalLine: Equatable, Sendable {
    public var id: String
    public var title: String
    public init(id: String, title: String) { self.id = id; self.title = title }

    /// `appName`: an app's name from macOS, nil when it is not installed. A recipe's name is the assistant's text: quoted,
    /// cleaned and cut, and isolated so it cannot turn the line around.
    public init(_ proposal: Proposal, appName: (String) -> String?) {
        func isolated(_ text: FileText) -> String {
            text.form == .quoted ? "“\u{2068}" + text.display.dropFirst().dropLast() + "\u{2069}”" : "\u{2068}" + text.display + "\u{2069}"
        }
        id = proposal.id
        switch proposal.content {
        case .recipe(let recipe, _):
            title = tr("menu.proposals.recipe", "Review {name} from Your Assistant…", ["name": isolated(.value(recipe.recipe.header.name))])
        case .layout(_, _, let scope):
            title = scope.app.map { app in
                tr("menu.proposals.screen", "Review a New {app} Screen from Your Assistant…", ["app": appName(app) ?? isolated(.identifier(app))])
            } ?? tr("menu.proposals.screenAnyApp", "Review a New Any Application Screen from Your Assistant…")
        case .screens(let set, _):
            title = tr("menu.proposals.screens", "Review New {app} Screens from Your Assistant…", ["app": appName(set.file.app) ?? isolated(.identifier(set.file.app))])
        }
    }
}

extension ProposalLine {
    /// A text from outside, quoted and isolated so it cannot turn the line around.
    static func isolated(_ text: FileText) -> String {
        text.form == .quoted ? "“\u{2068}" + text.display.dropFirst().dropLast() + "\u{2069}”" : "\u{2068}" + text.display + "\u{2069}"
    }

    /// An assistant asks to watch a device (`watch_device`).
    public static func watchRequest(_ id: String) -> ProposalLine {
        ProposalLine(id: id, title: tr("assistant.watch.menu.asks", "Your Assistant Asks to Learn a Device’s Keys…"))
    }

    /// A session runs: the line opens its window, where Stop is.
    public static func watching(_ id: String, device: String) -> ProposalLine {
        ProposalLine(id: id, title: tr("assistant.watch.menu.watching", "Your Assistant Is Watching {name}…", ["name": isolated(.value(device))]))
    }

    /// An assistant asks to read an app's menus (`read_app_menus`). `app`: the app's name from macOS, else its bundle id.
    public static func menusRequest(_ id: String, app: String?, bundleID: String) -> ProposalLine {
        ProposalLine(id: id, title: tr("assistant.menus.menu.asks", "Your Assistant Asks to Read {app}’s Menus…",
                                       ["app": app ?? isolated(.identifier(bundleID))]))
    }
}

/// One line of the menu. With `children` it opens a submenu.
public struct MenuItem: Equatable, Sendable {
    public var title: String
    /// Text at the right ("V1", "USB", "82 %").
    public var trailing: String?
    public var checked: Bool
    public var enabled: Bool
    public var action: MenuAction?
    /// The key equivalent with ⌘ ("," or "q").
    public var key: String
    public var children: [MenuItem]
    public var isSeparator: Bool

    public init(_ title: String, trailing: String? = nil, checked: Bool = false, enabled: Bool = true, action: MenuAction? = nil,
                key: String = "", children: [MenuItem] = [], isSeparator: Bool = false) {
        self.title = title; self.trailing = trailing; self.checked = checked; self.enabled = enabled; self.action = action
        self.key = key; self.children = children; self.isSeparator = isSeparator
    }

    public static let separator = MenuItem("", enabled: false, isSeparator: true)

    /// This item's title and every title in its submenus.
    public var allTitles: [String] { (isSeparator ? [] : [title] + (trailing.map { [$0] } ?? [])) + children.flatMap(\.allTitles) }
}

/// A setting worth one click in the menu, supplied by a provider or a driver.
public struct QuickSwitch: Equatable, Sendable {
    public var title: String
    public var on: Bool
    public var enabled: Bool
    public var action: MenuAction

    public init(_ title: String, on: Bool, enabled: Bool = true, action: MenuAction) {
        self.title = title; self.on = on; self.enabled = enabled; self.action = action
    }

    var item: MenuItem { MenuItem(title, checked: on, enabled: enabled, action: action) }
}

public extension BuiltInProvider {
    /// The provider's quick switches for the menu; `plan` is the Claude plan the usage tile read (nil when unknown).
    func quickSwitches(settings: AppSettings, plan: String?) -> [QuickSwitch] {
        switch self {
        case .claude:
            let shown = UsageWindow.shown(chosen: settings.usageWindow, plan: plan)
            let fiveHourExists = UsageWindow.shown(chosen: .fiveHour, plan: plan) == .fiveHour
            return [QuickSwitch(tr("menu.claude.chatsOnKeys", "Chats on the Keys"), on: settings.showSessions, action: .setShowSessions(!settings.showSessions)),
                    QuickSwitch(tr("menu.claude.usageFiveHour", "Usage: 5-Hour Limit"), on: shown == .fiveHour, enabled: fiveHourExists, action: .setUsageWindow(.fiveHour)),
                    QuickSwitch(tr("menu.claude.usageWeekly", "Usage: Weekly Limit"), on: shown == .weekly, action: .setUsageWindow(.weekly)),
                    QuickSwitch(tr("menu.claude.pulseRing", "Pulse the Ring"), on: settings.ledAttention, action: .setLEDAttention(!settings.ledAttention))]
        case .music, .solidcraft:
            return []
        }
    }
}

public extension DeviceDrivers.Driver {
    /// The driver's quick switches for the menu.
    func quickSwitches(settings: AppSettings) -> [QuickSwitch] {
        switch self {
        case DeviceDrivers.enterprise:
            return [QuickSwitch(tr("menu.enterprise.reverseScroll", "Reverse Scroll Direction"), on: settings.scrollInverted, action: .setScrollInverted(!settings.scrollInverted))]
        case DeviceDrivers.cadMouse:
            let on = settings.cadMouse.smoothScrolling
            return [QuickSwitch(tr("menu.cadMouse.smoothScrolling", "Smooth Scrolling"), on: on, action: .setCadMouseSmoothScrolling(!on))]
        default:
            return []
        }
    }
}

public enum StatusMenu {
    /// Everything the menu is built from.
    public struct Input {
        public var mode: ModeController.State
        public var lastError: String?
        /// Connected devices: settings key → transport ("USB", "Bluetooth Low Energy"; "" when unknown).
        public var connected: [String: String]
        /// Battery levels the app knows: settings key → percent.
        public var batteries: [String: Int]
        /// Own mode's V-key screens, the layer shown (nil: the screen follows the apps) and what the Lock key would do.
        public var screens: [ScreenChoice]
        public var shownLayer: String?
        public var lock: LockChoice?
        /// The Claude plan the usage tile read; nil when unknown.
        public var plan: String?
        public var startAtLogin: Bool
        public var settings: AppSettings
        public var registry: RecipeRegistry
        /// Recipe files in the Recipes folder that wait for the user's review (stage B: a line opens General › Recipes).
        public var waitingRecipes = 0
        /// Proposals of AI assistants that wait for the user, oldest first (stage E).
        public var proposals: [ProposalLine] = []
        /// An assistant's requests that wait for the user, and a session that runs (stage E).
        public var requests: [ProposalLine] = []

        public init(mode: ModeController.State, lastError: String? = nil, connected: [String: String] = [:], batteries: [String: Int] = [:],
                    screens: [ScreenChoice] = [], shownLayer: String? = nil, lock: LockChoice? = nil, plan: String? = nil,
                    startAtLogin: Bool = false, settings: AppSettings, registry: RecipeRegistry = .shared) {
            self.mode = mode; self.lastError = lastError; self.connected = connected; self.batteries = batteries
            self.screens = screens; self.shownLayer = shownLayer; self.lock = lock; self.plan = plan
            self.startAtLogin = startAtLogin; self.settings = settings; self.registry = registry
        }
    }

    /// The menu's sections, top to bottom; the app puts a separator between two sections.
    public static func build(_ input: Input) -> [[MenuItem]] {
        let devices = connectedDevices(input)
        let own = input.mode == .running(.own)

        var status = [MenuItem(statusLine(input, devices: devices), enabled: false)]
        if let error = input.lastError { status.append(MenuItem(tr("menu.status.error", "⚠︎ {error}", ["error": error]), enabled: false)) }

        var screen: [MenuItem] = []
        if own, !input.screens.isEmpty {
            var children = [MenuItem(tr("menu.screen.followsApps", "Follows the Apps"), checked: input.shownLayer == nil, action: .followApps)]
            children += input.screens.map {
                MenuItem($0.name, trailing: $0.key, checked: input.shownLayer == $0.layer, action: .showScreen(key: $0.key))
            }
            screen.append(MenuItem(tr("menu.screen.title", "Screen"), children: children))
        }
        if own, let lock = input.lock {
            switch lock {
            case .unlock(let app): screen.append(MenuItem(tr("menu.lock.unlockFrom", "Unlock from {app}", ["app": app]), action: .toggleLock))
            case .lock(let app): screen.append(MenuItem(tr("menu.lock.lockTo", "Lock to {app}", ["app": app]), action: .toggleLock))
            case .module(let title): screen.append(MenuItem(title, action: .toggleLock))
            case .nothing: screen.append(MenuItem(tr("menu.lock.noApp", "Lock to App in Front"), enabled: false, action: .toggleLock))
            }
        }

        let ownAvailable = DeviceDrivers.enterprise.isOn(in: input.registry)
        let mode = [MenuItem(tr("menu.mode.title", "Mode"), children: [
            MenuItem(tr("menu.mode.useOwnScreen", "Own Screen"), checked: own, enabled: ownAvailable, action: .chooseMode(.own)),
            MenuItem(tr("menu.mode.useOfficial", "3DxWare"), checked: input.mode == .running(.official), action: .chooseMode(.official))])]

        var things: [MenuItem] = devices.map { device in
            let switches = device.knownDriver?.quickSwitches(settings: input.settings) ?? []
            return MenuItem(device.shownName(registry: input.registry), trailing: trailing(device.settingsKey, input),
                            children: switches.map(\.item) + [MenuItem(tr("menu.device.settings", "Settings…"), action: .openDeviceSettings(device.settingsKey))])
        }
        for app in input.registry.apps {
            let switches = app.provider.flatMap(BuiltInProvider.init(rawValue:))?.quickSwitches(settings: input.settings, plan: input.plan) ?? []
            if !switches.isEmpty { things.append(MenuItem(app.shownName(registry: input.registry), children: switches.map(\.item))) }
        }

        var recipes = input.requests.map { MenuItem($0.title, action: .answerAssistant($0.id)) }
            + input.proposals.map { MenuItem($0.title, action: .reviewProposal($0.id)) }
        if input.waitingRecipes > 0 {
            recipes.append(MenuItem(StageBText.text("menu.recipes.waiting", count: input.waitingRecipes),
                                    action: .showWaitingRecipes))
        }
        recipes.append(MenuItem(StageBText.text("menu.recipes.add"), action: .addRecipe))

        let general = [MenuItem(tr("menu.general.settings", "Settings…"), action: .openSettings, key: ","),
                       MenuItem(tr("menu.general.setupGuide", "Setup Guide…"), action: .openSetup),
                       MenuItem(tr("menu.general.help", "Help"), children: [
                           MenuItem(tr("menu.help.saveReport", "Save Diagnostic Report…"), action: .saveDiagnosticReport),
                           MenuItem(tr("menu.help.showLog", "Show Log in Finder"), action: .showLog)]),
                       MenuItem(tr("menu.general.startAtLogin", "Start at Login"), checked: input.startAtLogin, action: .toggleStartAtLogin),
                       MenuItem(tr("menu.general.about", "About Open Orbital"), action: .openAbout)]
        let quit = [MenuItem(tr("menu.quit", "Quit Open Orbital"), action: .quit, key: "q")]

        return [status, screen, mode, things, recipes, general, quit].filter { !$0.isEmpty }
    }

    /// The connected devices whose recipe is on: the one with a screen first, then by name.
    static func connectedDevices(_ input: Input) -> [DeviceRecipe] {
        input.registry.devices
            .filter { input.connected[$0.settingsKey] != nil }
            .sorted { a, b in
                let screenA = a.knownDriver?.screen != nil, screenB = b.knownDriver?.screen != nil
                return screenA != screenB ? screenA : a.name < b.name
            }
    }

    /// "SpaceMouse Enterprise · Own screen": the device that has the screen (else the first connected one, by its recipe's
    /// own name) and the mode; the device's name as shown.
    static func statusLine(_ input: Input, devices: [DeviceRecipe]) -> String {
        guard case .running(let mode) = input.mode else { return tr("menu.status.stopped", "Stopped") }
        guard let device = devices.first else { return tr("menu.status.noDevice", "No device connected") }
        let name = device.shownName(registry: input.registry)
        return mode == .own ? tr("menu.status.deviceOwnScreen", "{device} · Own screen", ["device": name])
            : tr("menu.status.deviceOfficial", "{device} · 3DxWare", ["device": name])
    }

    /// The battery level when the app knows it, else the transport ("Bluetooth" for any kind of Bluetooth).
    static func trailing(_ settingsKey: String, _ input: Input) -> String? {
        if let battery = input.batteries[settingsKey] { return tr("menu.device.battery", "{percent} %", ["percent": "\(battery)"]) }
        let transport = input.connected[settingsKey] ?? ""
        if transport.localizedCaseInsensitiveContains("bluetooth") { return tr("menu.device.bluetooth", "Bluetooth") }
        return transport.isEmpty ? nil : transport
    }
}
