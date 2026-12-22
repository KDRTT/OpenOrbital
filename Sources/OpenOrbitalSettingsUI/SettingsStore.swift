import AppKit
import OpenOrbitalCore
import OpenOrbitalProviders
import UniformTypeIdentifiers

/// Names shared by the app and the System Settings pane. They are part of the app's promise: never rename.
public enum SettingsLink {
    /// The app's defaults domain (its bundle id). The pane runs inside System Settings, so it opens this domain by name.
    public static let domain = "com.kdrtt.openorbital"
    /// Posted (distributed) after the pane or the app's window changed a setting; the app applies it.
    public static let settingsChanged = Notification.Name("com.kdrtt.openorbital.settingsChanged")
    /// Posted by the app after the devices or its state changed; open settings screens refresh.
    public static let statusChanged = Notification.Name("com.kdrtt.openorbital.statusChanged")

    /// Status keys the app writes for the settings screens.
    public static let connectedDevicesKey = "status.connectedDevices"
    public static let radialAvailableKey = "status.cadMouseRadialAvailable"
    public static let runningModeKey = "status.runningMode"
    public static let lastErrorKey = "status.lastError"
    public static let appRunningKey = "status.appRunning"
    /// [settingsKey: transport] of connected devices ("USB", "Bluetooth Low Energy").
    public static let transportsKey = "status.transports"
    public static let accessibilityKey = "status.accessibility"
    /// Absent when unknown.
    public static let smartScrollingKey = "status.cadMouseSmartScrolling"
    public static let driverInstalledKey = "status.driverInstalled"
    public static let profileAddedKey = "status.profileAdded"
    /// Last battery level read from the CadMouse (Int), and when (Date).
    public static let batteryKey = "status.cadMouseBattery"
    public static let batteryDateKey = "status.cadMouseBatteryDate"
    public static let firmwareKey = "status.cadMouseFirmware"
    /// Last battery level read from the SpaceMouse Wireless (Int), and when (Date).
    public static let wirelessBatteryKey = "status.spaceMouseWirelessBattery"
    public static let wirelessBatteryDateKey = "status.spaceMouseWirelessBatteryDate"
    /// [settingsKey: AddedDeviceState text] of the added devices ("listening", "refused:keyboard").
    public static let addedDevicesKey = "status.addedDevices"
    /// [settingsKey: percent] and [settingsKey: date] of the last battery levels of added devices.
    public static let addedBatteriesKey = "status.addedDeviceBatteries"
    public static let addedBatteryDatesKey = "status.addedDeviceBatteryDates"
    /// "off", "waiting" (listening, no client) or "connected" (SolidCraft is attached to the navigation bridge).
    public static let bridgeStateKey = "status.navBridge"
    /// What the connected program calls itself, when that is not SolidCraft ("": it gives no name); absent otherwise.
    public static let bridgeClaimKey = "status.navBridgeClaim"
    /// SolidCraft is open (Bool) and installed (Bool): with own screen mode and the bridge, whether to tell the user to
    /// turn on SolidCraft's "Navigate with a device app on this computer".
    public static let solidCraftRunningKey = "status.solidCraftRunning"
    public static let solidCraftInstalledKey = "status.solidCraftInstalled"
    /// Posted (distributed) by the app after it changed the added recipes; the pane reads them again
    /// (docs/history/PLAN-open-platform.md, "Notices between the app and the pane"; the name is stable).
    public static let recipesChanged = Notification.Name("com.kdrtt.openorbital.recipesChanged")
    /// Posted (distributed) by the pane: open the app's settings on General › Recipes (the name is stable).
    public static let showRecipes = Notification.Name("com.kdrtt.openorbital.showRecipes")

    public static func postRecipesChanged() {
        DistributedNotificationCenter.default().postNotificationName(recipesChanged, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Posted by a settings screen when it opens; the app answers with fresh status.
    public static let statusRequest = Notification.Name("com.kdrtt.openorbital.statusRequest")

    public static func requestStatus() {
        DistributedNotificationCenter.default().postNotificationName(statusRequest, object: nil, userInfo: nil, deliverImmediately: true)
    }

    public static func postSettingsChanged() {
        DistributedNotificationCenter.default().postNotificationName(settingsChanged, object: nil, userInfo: nil, deliverImmediately: true)
    }

    public static func postStatusChanged() {
        DistributedNotificationCenter.default().postNotificationName(statusChanged, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

/// The settings as the settings screens see them. Reads and writes the app's defaults and tells the app about every
/// change; it never touches a device. Used by the app's own settings window and by the System Settings pane.
@MainActor
public final class SettingsStore: ObservableObject {
    public let settings: AppSettings
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    @Published public private(set) var cadMouse: CadMouseSettings
    @Published public private(set) var enterpriseKeys: EnterpriseKeyActions
    @Published public private(set) var mode: AppMode
    @Published public private(set) var scrollInverted: Bool
    @Published public private(set) var usageWindow: UsageWindow
    @Published public private(set) var ledAttention: Bool
    @Published public private(set) var showSessions: Bool
    @Published public private(set) var connected: Set<String> = []
    @Published public private(set) var radialAvailable = false
    @Published public private(set) var runningMode: AppMode?
    @Published public private(set) var lastError: String?
    @Published public private(set) var appRunning = false
    @Published public private(set) var transports: [String: String] = [:]
    @Published public private(set) var accessibilityGranted = false
    @Published public private(set) var smartScrollingOn: Bool?
    @Published public private(set) var driverInstalled = false
    @Published public private(set) var profileAdded = false
    @Published public private(set) var battery: Int?
    @Published public private(set) var batteryDate: Date?
    @Published public private(set) var firmware: String?
    @Published public private(set) var bridgeState = "off"
    /// What became of each added device, by settings key.
    @Published public private(set) var addedDevices: [String: AddedDeviceState] = [:]
    @Published private var addedBatteries: [String: (percent: Int, date: Date?)] = [:]
    @Published public private(set) var bridgeClaim: String?
    @Published public private(set) var solidCraftRunning = false
    @Published public private(set) var solidCraftInstalled = false
    /// Whether SolidCraft gets the cap through the bridge now (own screen mode running, "Move SolidCraft's view" on).
    public var solidCraftLink: SolidCraftLink {
        SolidCraftLink.state(ownMode: runningMode == .own, bridgeOn: navBridge && bridgeState != "off", installed: solidCraftInstalled,
                             running: solidCraftRunning, connected: bridgeState == "connected")
    }
    /// The status line while a program is on the bridge. Any name is the program's own claim, so it is never stated as fact.
    public static func bridgeConnected(claim: String?) -> String {
        guard let claim else { return tr("settings.device.bridge.connected", "Connected") }
        if claim.isEmpty { return tr("settings.device.bridge.connectedNoName", "Connected: a program that gives no name") }
        return tr("settings.device.bridge.connectedAs", "Connected: a program that calls itself {name}", ["name": RecipeText.quote(claim, limit: 80)])
    }
    @Published public private(set) var bridgeAxes: BridgeAxes
    @Published public private(set) var navBridge: Bool
    /// "Let AI assistants help" (stage E). The app serves the helper while it is on; the pane only stores it.
    @Published public private(set) var assistantsEnabled: Bool
    @Published public private(set) var bridgeSpeed: Double
    @Published public private(set) var wireless: SpaceMouseWirelessSettings
    @Published public private(set) var wirelessBridgeAxes: BridgeAxes
    @Published public private(set) var wirelessBridgeSpeed: Double
    @Published public private(set) var wirelessBattery: Int?
    @Published public private(set) var wirelessBatteryDate: Date?
    /// The SpaceMouse Enterprise's layouts, focus settings and special actions (stage 4: Apps, Screen, Keys, Special).
    @Published public private(set) var layouts: DeviceLayouts
    @Published public private(set) var focus: FocusSettings
    @Published public private(set) var special: SpecialActions
    /// The blocks the user built (stage 4b), under `blocks.built`.
    @Published public private(set) var builtBlocks: [BuiltBlock]
    /// Which screen V1–V3 show (`layout.<device>._screenKeys`).
    @Published public private(set) var screenKeys: ScreenKeys
    /// Ids of the recipes switched off (`recipes.off`).
    @Published public private(set) var recipesOff: Set<String>
    /// A page the settings should switch to (a `ui.device` value, or `general`); the view takes it and clears it.
    @Published public var showPage: String?
    /// The settings' two parts (the window's toolbar tabs, the pane's segmented control): General, or the devices.
    /// Kept under `ui.section`, so the window and the pane open where the user left them.
    @Published public var section: SettingsSection { didSet { if section != oldValue { settings.defaults.set(section.rawValue, forKey: Self.sectionKey) } } }
    public static let sectionKey = "ui.section"
    /// The text lookup this store hands the stored language to (`general.language`): at start, and again whenever the
    /// pane or the app changed the setting (`reload`). macOS's own languages are read at start (a change of them is taken
    /// at the next launch).
    public let strings: Strings
    private let systemLanguages: () -> [String]
    /// Talks to the running app (distributed notifications); false in tests.
    private let linked: Bool
    /// Whether the app runs: macOS's answer, or what a snapshot asks for.
    private let isAppRunning: () -> Bool
    /// The recipes the settings show and switch (the app's or the pane's own registry).
    public let registry: RecipeRegistry
    /// The stored settings were saved by a newer Open Orbital (`settings.formatVersion` higher than this app knows): the
    /// settings show one line and write nothing (docs/history/DESIGN-stage-B.md 6.7).
    public var isReadOnly: Bool { SettingsFormat.isReadOnly(settings) }
    /// The device the layouts, focus and special actions are edited for.
    public static let layoutDevice = DeviceKind.spaceMouseEnterprise.settingsKey

    /// `defaults`: `.standard` inside the app, `UserDefaults(suiteName: SettingsLink.domain)` in the pane.
    /// `linked` false: no messages to or from the running app (tests).
    public init(defaults: UserDefaults, registry: RecipeRegistry = .shared, linked: Bool = true, strings: Strings = .shared,
                systemLanguages: @escaping () -> [String] = { Strings.preferredLanguages },
                isAppRunning: @escaping () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: SettingsLink.domain).isEmpty }) {
        settings = AppSettings(defaults: defaults)
        // Before the toolbar tabs, General was the device pop-up's first entry (`ui.device` = `general`).
        section = defaults.string(forKey: Self.sectionKey).flatMap(SettingsSection.init(rawValue:))
            ?? (defaults.string(forKey: "ui.device").map { $0 == "general" } == false ? .devices : .general)
        self.strings = strings
        self.systemLanguages = systemLanguages
        self.isAppRunning = isAppRunning
        LanguageSetting.apply(settings, to: strings, system: systemLanguages())
        self.linked = linked
        self.registry = registry
        let off = settings.recipesOff
        recipesOff = off
        registry.setSwitchedOff(off)
        cadMouse = settings.cadMouse
        enterpriseKeys = settings.enterpriseKeys
        mode = settings.mode
        scrollInverted = settings.scrollInverted
        usageWindow = settings.usageWindow
        ledAttention = settings.ledAttention
        showSessions = settings.showSessions
        bridgeAxes = settings.bridgeAxes
        navBridge = settings.navBridge
        assistantsEnabled = settings.assistantsEnabled
        bridgeSpeed = settings.bridgeSpeed
        wireless = settings.spaceMouseWireless
        wirelessBridgeAxes = settings.wirelessBridgeAxes
        wirelessBridgeSpeed = settings.wirelessBridgeSpeed
        layouts = DeviceLayouts.load(from: defaults, device: Self.layoutDevice,
                                     defaultScreens: ProviderScreens.all(device: Self.layoutDevice, showSessions: settings.showSessions))
        screenKeys = ScreenKeys.load(from: defaults, device: Self.layoutDevice)
        focus = FocusSettings.load(from: defaults, device: Self.layoutDevice)
        special = SpecialActions.load(from: defaults, device: Self.layoutDevice)
        builtBlocks = BuiltBlockLibrary.load(from: defaults)
        readStatus()
        if linked { SettingsLink.requestStatus() }
        let center = DistributedNotificationCenter.default()
        for name in [SettingsLink.statusChanged, SettingsLink.settingsChanged] where linked {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            })
        }
        // A recipe switched on or off changes what every tab lists: draw again.
        observers.append(NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        })
    }

    deinit {
        let center = DistributedNotificationCenter.default()
        for observer in observers { center.removeObserver(observer); NotificationCenter.default.removeObserver(observer) }
    }

    /// Reads everything again (another process may have changed it).
    public func reload() {
        settings.defaults.synchronize()
        if !appRunning && linked { SettingsLink.requestStatus() }
        cadMouse = settings.cadMouse
        enterpriseKeys = settings.enterpriseKeys
        mode = settings.mode
        scrollInverted = settings.scrollInverted
        usageWindow = settings.usageWindow
        ledAttention = settings.ledAttention
        showSessions = settings.showSessions
        bridgeAxes = settings.bridgeAxes
        navBridge = settings.navBridge
        assistantsEnabled = settings.assistantsEnabled
        bridgeSpeed = settings.bridgeSpeed
        wireless = settings.spaceMouseWireless
        wirelessBridgeAxes = settings.wirelessBridgeAxes
        wirelessBridgeSpeed = settings.wirelessBridgeSpeed
        recipesOff = settings.recipesOff
        registry.setSwitchedOff(recipesOff)
        LanguageSetting.apply(settings, to: strings, system: systemLanguages())
        let defaults = settings.defaults
        layouts = DeviceLayouts.load(from: defaults, device: Self.layoutDevice,
                                     defaultScreens: ProviderScreens.all(device: Self.layoutDevice, showSessions: settings.showSessions))
        screenKeys = ScreenKeys.load(from: defaults, device: Self.layoutDevice)
        focus = FocusSettings.load(from: defaults, device: Self.layoutDevice)
        special = SpecialActions.load(from: defaults, device: Self.layoutDevice)
        builtBlocks = BuiltBlockLibrary.load(from: defaults)
        readStatus()
    }

    private func readStatus() {
        let defaults = settings.defaults
        connected = Set(defaults.stringArray(forKey: SettingsLink.connectedDevicesKey) ?? [])
        radialAvailable = defaults.bool(forKey: SettingsLink.radialAvailableKey)
        runningMode = defaults.string(forKey: SettingsLink.runningModeKey).flatMap(AppMode.init(rawValue:))
        lastError = defaults.string(forKey: SettingsLink.lastErrorKey)
        appRunning = isAppRunning()
        transports = (defaults.dictionary(forKey: SettingsLink.transportsKey) as? [String: String]) ?? [:]
        accessibilityGranted = defaults.bool(forKey: SettingsLink.accessibilityKey)
        smartScrollingOn = defaults.object(forKey: SettingsLink.smartScrollingKey) as? Bool
        driverInstalled = defaults.bool(forKey: SettingsLink.driverInstalledKey)
        profileAdded = defaults.bool(forKey: SettingsLink.profileAddedKey)
        battery = defaults.object(forKey: SettingsLink.batteryKey) as? Int
        batteryDate = defaults.object(forKey: SettingsLink.batteryDateKey) as? Date
        firmware = defaults.string(forKey: SettingsLink.firmwareKey)
        wirelessBattery = defaults.object(forKey: SettingsLink.wirelessBatteryKey) as? Int
        wirelessBatteryDate = defaults.object(forKey: SettingsLink.wirelessBatteryDateKey) as? Date
        addedDevices = ((defaults.dictionary(forKey: SettingsLink.addedDevicesKey) as? [String: String]) ?? [:]).compactMapValues(AddedDeviceState.init(text:))
        let dates = defaults.dictionary(forKey: SettingsLink.addedBatteryDatesKey) as? [String: Date] ?? [:]
        addedBatteries = (defaults.dictionary(forKey: SettingsLink.addedBatteriesKey) as? [String: Int] ?? [:])
            .reduce(into: [:]) { $0[$1.key] = ($1.value, dates[$1.key]) }
        bridgeState = defaults.string(forKey: SettingsLink.bridgeStateKey) ?? "off"
        bridgeClaim = defaults.string(forKey: SettingsLink.bridgeClaimKey)
        solidCraftRunning = defaults.bool(forKey: SettingsLink.solidCraftRunningKey)
        solidCraftInstalled = defaults.bool(forKey: SettingsLink.solidCraftInstalledKey)
    }

    /// A device's last battery level, when the app has read one.
    public func battery(of kind: DeviceKind) -> (percent: Int, date: Date?)? {
        switch kind {
        case .cadMouseProWireless: battery.map { ($0, batteryDate) }
        case .spaceMouseWireless: wirelessBattery.map { ($0, wirelessBatteryDate) }
        default: addedBatteries[kind.settingsKey]
        }
    }

    /// "Bluetooth" or "USB" for a connected device.
    public func connection(_ kind: DeviceKind) -> String? {
        guard isConnected(kind) else { return nil }
        let transport = transports[kind.settingsKey] ?? ""
        if transport.localizedCaseInsensitiveContains("bluetooth") { return "Bluetooth" }
        return transport.isEmpty ? nil : transport
    }

    /// Buttons 4–6 of the CadMouse are free when 3DxWare's helper does not hold the mouse.
    public var cadMouseExtraButtonsFree: Bool { radialAvailable }

    public func isConnected(_ kind: DeviceKind) -> Bool { connected.contains(kind.settingsKey) }

    // MARK: Changes

    private func changed() {
        settings.defaults.synchronize()
        if linked { SettingsLink.postSettingsChanged() }
    }

    public func setCadMouse(_ value: CadMouseSettings) { guard !isReadOnly else { return }; cadMouse = value; settings.cadMouse = value; changed() }
    public func setEnterpriseKeys(_ value: EnterpriseKeyActions) { guard !isReadOnly else { return }; enterpriseKeys = value; settings.enterpriseKeys = value; changed() }
    /// The language row: nil is "Follow macOS". Stores `general.language` (nil removes it) and switches at once.
    public func setLanguage(_ tag: String?) { guard !isReadOnly else { return }; LanguageSetting.choose(tag, in: settings, strings: strings); changed() }
    public func setMode(_ value: AppMode) { guard !isReadOnly else { return }; mode = value; settings.mode = value; changed() }
    public func setScrollInverted(_ value: Bool) { guard !isReadOnly else { return }; scrollInverted = value; settings.scrollInverted = value; changed() }
    public func setUsageWindow(_ value: UsageWindow) { guard !isReadOnly else { return }; usageWindow = value; settings.usageWindow = value; changed() }
    public func setLEDAttention(_ value: Bool) { guard !isReadOnly else { return }; ledAttention = value; settings.ledAttention = value; changed() }
    public func setShowSessions(_ value: Bool) { guard !isReadOnly else { return }
        showSessions = value; settings.showSessions = value
        layouts.defaultScreens = ProviderScreens.all(device: Self.layoutDevice, showSessions: value)
        changed()
    }

    /// What a V key ("V1") shows: a recipe's layer id, "" for nothing, nil for the recipes' default.
    public func setScreenKey(_ key: String, to layer: String?) { guard !isReadOnly else { return }
        var value = screenKeys; value.set(key, to: layer)
        guard value != screenKeys else { return }
        screenKeys = value; value.save(to: settings.defaults, device: Self.layoutDevice); changed()
    }

    /// The V key that shows a layer, if any.
    public func screenKey(showing layer: String?) -> String? { layer.flatMap { screenKeys.key(showing: $0) } }

    public func setBridgeAxes(_ value: BridgeAxes) { guard !isReadOnly else { return }; bridgeAxes = value; settings.bridgeAxes = value; changed() }
    public func setBridgeSpeed(_ value: Double) { guard !isReadOnly else { return }; bridgeSpeed = value; settings.bridgeSpeed = value; changed() }
    public func setWireless(_ value: SpaceMouseWirelessSettings) { guard !isReadOnly else { return }; wireless = value; settings.spaceMouseWireless = value; changed() }
    public func setWirelessBridgeAxes(_ value: BridgeAxes) { guard !isReadOnly else { return }; wirelessBridgeAxes = value; settings.wirelessBridgeAxes = value; changed() }
    public func setWirelessBridgeSpeed(_ value: Double) { guard !isReadOnly else { return }; wirelessBridgeSpeed = value; settings.wirelessBridgeSpeed = value; changed() }
    public func setAssistantsEnabled(_ value: Bool) { guard !isReadOnly else { return }; assistantsEnabled = value; settings.assistantsEnabled = value; changed() }
    public func setNavBridge(_ value: Bool) { guard !isReadOnly else { return }; navBridge = value; settings.navBridge = value; changed() }

    /// SolidCraft's older port beside the socket (the motion stream).
    public var navBridgePort: Bool { settings.navBridgePort }
    public func setNavBridgePort(_ value: Bool) { guard !isReadOnly else { return }; objectWillChange.send(); settings.navBridgePort = value; changed() }

    // MARK: An app's own bar (docs/history/PLAN-app-layouts.md, "An app's own bar")

    /// The app's recipe that is on; nil for an app without one or whose recipe is off.
    public func appRecipe(_ app: String) -> AppRecipe? { registry.apps.first { $0.app == app } }

    /// The app recipe of an app, on or off, with its id and shown name; nil when no loaded recipe is for the app.
    public func anyAppRecipe(_ app: String) -> (id: String, name: String, on: Bool)? {
        registry.allRecipes.first { $0.app?.app == app }.map { ($0.id, $0.app!.shownName(registry: registry), !recipesOff.contains($0.id)) }
    }

    /// The apps of app recipes the user switched off: still listed under Apps, with their settings (frame A14).
    public var switchedOffRecipeApps: [String] {
        registry.allRecipes.filter { recipesOff.contains($0.id) }.compactMap { $0.app?.app }
    }

    /// What an app sets of a device's cap itself, and its change (nil fields: the device's).
    public func appCap(_ app: String, of kind: DeviceKind) -> AppCap { settings.appCap(of: kind, app: app) }
    public func setAppCap(_ value: AppCap, app: String, of kind: DeviceKind) { guard !isReadOnly else { return }
        guard value != appCap(app, of: kind) else { return }
        objectWillChange.send(); settings.setAppCap(value, of: kind, app: app); changed()
    }

    /// "Also in the background" for an app that speaks the motion stream; nil for an app whose recipe asks for no movement.
    public func streamBackground(app: String) -> Bool? {
        guard let motion = registry.apps.first(where: { $0.app == app })?.motion else { return nil }
        return settings.streamBackground(app: app) ?? motion.background
    }
    public func setStreamBackground(_ value: Bool, app: String) { guard !isReadOnly else { return }
        objectWillChange.send(); settings.setStreamBackground(value, app: app); changed()
    }

    /// The apps whose recipe asks for the cap's movement, with the axes it asks for (the recipe's order): the apps that
    /// have an axis table to set. An app without a recipe, or whose recipe is off, is not among them.
    public var streamAxisApps: [(app: String, name: String, axes: [StreamAxis])] {
        registry.apps.compactMap { recipe in
            recipe.motion.map { (recipe.app, Apps.name(recipe.app), $0.axes) }
        }
    }

    /// The app's axis table on a device: the user's, else the defaults.
    public func streamAxes(app: String, of kind: DeviceKind) -> StreamAxes {
        StreamAxes.load(from: settings.defaults, kind: kind, app: app)
    }

    /// Stores the table (the stream reads it at once); the defaults are stored as no table at all. Only for an app whose
    /// recipe asks for movement.
    public func setStreamAxes(_ value: StreamAxes, app: String, of kind: DeviceKind) { guard !isReadOnly else { return }
        guard streamAxisApps.contains(where: { $0.app == app }), value != streamAxes(app: app, of: kind) else { return }
        objectWillChange.send()
        if value == .defaults { StreamAxes.reset(in: settings.defaults, kind: kind, app: app) } else { value.save(to: settings.defaults, kind: kind, app: app) }
        changed()
    }

    /// The programs without a recipe that the user let receive the cap.
    public var streamApproved: [StreamApproval] { settings.streamApproved }
    /// The program must ask again; when it is connected the app closes it at once.
    public func withdrawStream(_ approval: StreamApproval) { guard !isReadOnly else { return }
        objectWillChange.send(); settings.withdrawStream(approval); changed()
    }

    /// Switches a recipe on or off. Its modules, commands and blocks go at once; keys that use them stay stored and show
    /// as unavailable until it is on again.
    public func setRecipe(_ id: String, on: Bool) { guard !isReadOnly else { return }
        var value = recipesOff
        if on { value.remove(id) } else { value.insert(id) }
        guard value != recipesOff else { return }
        recipesOff = value; settings.recipesOff = value
        registry.setSwitchedOff(value)
        layouts.defaultScreens = ProviderScreens.all(device: Self.layoutDevice, showSessions: showSessions)
        changed()
    }

    /// The built-in app recipes, with whether each is on (the Apps tab's switches).
    public var builtInRecipes: [(id: String, name: String, on: Bool)] {
        registry.allRecipes.filter { $0.source == .builtIn }.compactMap { recipe in
            recipe.app.map { (recipe.id, $0.shownName(registry: registry), !recipesOff.contains(recipe.id)) }
        }
    }

    /// The device recipe of a device page, with whether it is on (the Device tab's switch); nil when it is not loaded.
    public func deviceRecipe(_ kind: DeviceKind) -> (id: String, name: String, on: Bool)? {
        registry.device(settingsKey: kind.settingsKey).map { ($0.id, $0.shownName(registry: registry), !recipesOff.contains($0.id)) }
    }

    /// Changes the Enterprise's layouts (pure edits in `DeviceLayouts`) and saves them.
    public func editLayouts(_ change: (inout DeviceLayouts) -> Void) { guard !isReadOnly else { return }
        var value = layouts; change(&value)
        guard value != layouts else { return }
        layouts = value; value.save(to: settings.defaults); changed()
    }

    public func editFocus(_ change: (inout FocusSettings) -> Void) { guard !isReadOnly else { return }
        var value = focus; change(&value)
        guard value != focus else { return }
        focus = value; value.save(to: settings.defaults, device: Self.layoutDevice); changed()
    }

    public func editSpecial(_ change: (inout SpecialActions) -> Void) { guard !isReadOnly else { return }
        var value = special; change(&value)
        guard value != special else { return }
        special = value; value.save(to: settings.defaults, device: Self.layoutDevice); changed()
    }

    // MARK: Any device, by its settings key (stage D)

    /// A device's cap: its axes and speed in SolidCraft and the scroll direction.
    public func cap(of kind: DeviceKind) -> CapSettings { settings.cap(of: kind) }
    public func setCap(_ value: CapSettings, of kind: DeviceKind) {
        guard !isReadOnly, value != settings.cap(of: kind) else { return }
        objectWillChange.send()
        settings.setCap(value, of: kind)
        bridgeAxes = settings.bridgeAxes; bridgeSpeed = settings.bridgeSpeed; scrollInverted = settings.scrollInverted
        wirelessBridgeAxes = settings.wirelessBridgeAxes; wirelessBridgeSpeed = settings.wirelessBridgeSpeed
        changed()
    }

    /// A device's special actions, as its recipe and the user have them.
    public func pairs(of recipe: DeviceRecipe) -> DevicePairs { DevicePairs.load(from: settings.defaults, recipe: recipe) }
    public func editPairs(of recipe: DeviceRecipe, _ change: (inout DevicePairs) -> Void) { guard !isReadOnly else { return }
        let old = pairs(of: recipe)
        var value = old; change(&value)
        guard value != old else { return }
        objectWillChange.send()
        value.save(to: settings.defaults)
        special = SpecialActions.load(from: settings.defaults, device: Self.layoutDevice)
        changed()
    }

    /// The layouts the keys of a device run from: the Enterprise's, or an added device's own (keys only, no screen).
    public func layouts(of kind: DeviceKind) -> DeviceLayouts {
        kind.settingsKey == Self.layoutDevice ? layouts : DeviceLayouts.load(from: settings.defaults, device: kind.settingsKey)
    }
    public func editLayouts(of kind: DeviceKind, _ change: (inout DeviceLayouts) -> Void) { guard !isReadOnly else { return }
        guard kind.settingsKey != Self.layoutDevice else { editLayouts(change); return }
        let old = layouts(of: kind)
        var value = old; change(&value)
        guard value != old else { return }
        objectWillChange.send()
        value.save(to: settings.defaults); changed()
    }

    // MARK: Built blocks (stage 4b)

    /// Saves a block into the library (new or changed); every copy on a screen takes the change.
    public func saveBuiltBlock(_ block: BuiltBlock) { guard !isReadOnly else { return }
        var library = builtBlocks
        if let index = library.firstIndex(where: { $0.id == block.id }) { library[index] = block } else { library.append(block) }
        builtBlocks = library
        BuiltBlockLibrary.save(library, to: settings.defaults)
        var value = layouts
        if value.updateBuilt(block) > 0 { layouts = value; value.save(to: settings.defaults) }
        changed()
    }

    /// Removes a block from the library. Copies already on a screen stay (each carries its own definition).
    public func deleteBuiltBlock(_ id: String) { guard !isReadOnly else { return }
        builtBlocks.removeAll { $0.id == id }
        BuiltBlockLibrary.save(builtBlocks, to: settings.defaults)
        changed()
    }

    /// Icons picked lately, newest first (the icon picker's Recent), kept with the window's other `ui.` values.
    public static let recentIconsKey = "ui.recentIcons"
    public var recentIcons: [String] { settings.defaults.stringArray(forKey: Self.recentIconsKey) ?? [] }
    public func noteIconUsed(_ name: String) {
        settings.defaults.set(Array(([name] + recentIcons.filter { $0 != name }).prefix(18)), forKey: Self.recentIconsKey)
    }

    /// Saves the scope's screen, side keys and the built blocks they use to a `.openorbital-layout` file.
    public func exportLayout(_ scope: LayoutScope, name: String) -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name).\(LayoutFile.fileExtension)"
        panel.allowedContentTypes = [Self.layoutFileType]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { try layouts.exportFile(scope, name: name).encoded().write(to: url); return nil }
        catch { return tr("settings.store.exportLayout.failed", "Could not save the layout: {reason}", ["reason": error.localizedDescription]) }
    }

    /// Saves every screen of an app (its own and one for each mode it has a screen for), their side keys and the built
    /// blocks they use to one `.openorbital-layout` file of format version 2.
    public func exportScreenSet(app: String, name: String) -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name).\(LayoutFile.fileExtension)"
        panel.allowedContentTypes = [Self.layoutFileType]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let export = layouts.exportScreenSet(app: app, name: name)
        do { try export.file.encoded().write(to: url) }
        catch { return tr("settings.store.exportLayout.failed", "Could not save the layout: {reason}", ["reason": error.localizedDescription]) }
        // A file holds at most 33 screens: say which modes did not fit.
        guard !export.leftOut.isEmpty else { return nil }
        return tr("settings.store.exportScreens.leftOut", "Saved. A file holds at most 33 screens; these modes were left out: {modes}",
                  ["modes": export.leftOut.joined(separator: ", ")])
    }

    /// Where "Open a Screen File…" hands the chosen file: the app's `FileArrivals`, which reads it once, shows it on the
    /// review sheet and applies it only when approved. Nil in the System Settings pane, which never receives a file: there
    /// the button is not shown.
    public var screenFileReceiver: (@MainActor (URL, LayoutScope) -> Void)?

    /// True when "Open a Screen File…" is shown: in the app (a receiver is set), and not in read-only mode.
    public var canOpenScreenFiles: Bool { screenFileReceiver != nil && !isReadOnly }

    /// Where "Add Screens…" on an app's page goes: the app's `FileArrivals` shows the ready-made screens on the review sheet.
    /// Nil in the pane, as `screenFileReceiver`.
    public var readyScreensReceiver: (@MainActor (String) -> Void)?

    /// How many ready-made screens the app's page offers (0: no row).
    public func readyScreens(forApp app: String) -> Int {
        guard readyScreensReceiver != nil, !isReadOnly, appRecipe(app) != nil else { return 0 }
        return ReadyScreens.missing(forApp: app, in: layouts)?.screens.count ?? 0
    }

    /// Saves the shortcuts file the app needs for its keys where the user chooses. A message when that failed, or nil.
    public func saveShortcutsFile(forApp app: String) -> String? {
        guard let source = ReadyScreens.shortcutsFile(forApp: app) else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = source.lastPathComponent
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { try Data(contentsOf: source).write(to: url); return nil }
        catch { return tr("settings.apps.ready.shortcuts.failed", "Could not save the file: {reason}", ["reason": error.localizedDescription]) }
    }

    /// "Open a Screen File…": asks for a file and hands it to the review sheet, aimed at `scope` (its screen and side keys
    /// are what the sheet offers to replace). Nothing here reads the file or changes a setting.
    public func chooseScreenFile(into scope: LayoutScope) {
        guard !isReadOnly, let receive = screenFileReceiver else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.layoutFileType, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        receive(url, scope)
    }

    /// The one function that puts a screen file from outside into the settings: it replaces the approved scope's screen
    /// and side keys and adds the file's built blocks to the library. It takes only an `ApprovedScreenFile`, which
    /// `FileArrivals` makes after the review sheet's Replace; the bytes were read and checked once, before the sheet.
    /// A message for the user (blocks that did not fit), or nil.
    func importApprovedLayout(_ approved: ApprovedScreenFile) -> String? { guard !isReadOnly else { return nil }
        var library = builtBlocks
        var value = layouts
        let left = value.importFile(approved.file, into: approved.scope, library: &library)
        builtBlocks = library
        BuiltBlockLibrary.save(library, to: settings.defaults)
        layouts = value; value.save(to: settings.defaults); changed()
        if left == 0 { return nil }
        return StageBText.text("arrival.screenLeftOut", count: left)
    }

    /// The same for a version 2 file: every screen of one app, all in one change (all of them or, read-only, none). Its
    /// built blocks join the library once.
    func importApprovedScreenSet(_ approved: ApprovedScreenSet) -> String? { guard !isReadOnly else { return nil }
        var library = builtBlocks
        var value = layouts
        let left = value.importScreenSet(approved.file, library: &library)
        builtBlocks = library
        BuiltBlockLibrary.save(library, to: settings.defaults)
        layouts = value; value.save(to: settings.defaults); changed()
        if left == 0 { return nil }
        return StageBText.text("arrival.screenLeftOut", count: left)
    }

    static var layoutFileType: UTType { UTType(filenameExtension: LayoutFile.fileExtension, conformingTo: .json) ?? .json }

    /// Removes an app's layout and its focus settings (a built-in app goes back to its built-in screen and keys).
    public func removeApp(_ bundleID: String) { guard !isReadOnly else { return }
        editLayouts { $0.removeApp(bundleID) }
        editFocus { $0.removeApp(bundleID) }
    }

    /// Asks for an app (an `.app`, from the Applications folder first). Nil when cancelled or it has no bundle id.
    public func chooseApp(prompt: String) -> (id: String, name: String)? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = prompt
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        guard Self.acceptsAppID(id) else { return nil }
        return (id, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
    }

    /// True for an app id a layout may hold (`LayoutValidator.isAllowedBundleID`); else says so and is false, so the
    /// settings never store an id that a saved layout file could not hold.
    static func acceptsAppID(_ id: String) -> Bool {
        guard !LayoutValidator.isAllowedBundleID(id) else { return true }
        let alert = NSAlert()
        alert.messageText = tr("settings.store.badAppId.title", "This app can't be used")
        alert.informativeText = tr("settings.store.badAppId.detail", "Its id {id} has characters Open Orbital can't store (only letters, digits, dots and hyphens).",
                                   ["id": RecipeText.quote(id)])
        alert.runModal()
        return false
    }

    public func resetCadMouse() { setCadMouse(CadMouseSettings()) }

    public func removeExcludedApp(_ bundleID: String) {
        var value = cadMouse; value.excludedApps.removeAll { $0 == bundleID }; setCadMouse(value)
    }

    /// Asks for an app and adds it to the apps the CadMouse leaves alone.
    public func addExcludedApp() { guard !isReadOnly else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = tr("settings.store.leaveAlone", "Leave Alone")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              !cadMouse.excludedApps.contains(id), Self.acceptsAppID(id) else { return }
        var value = cadMouse; value.excludedApps.append(id); setCadMouse(value)
    }

    /// Saves the CadMouse settings as a small JSON file.
    public func exportCadMouse() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CadMouse settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scratch = UserDefaults(suiteName: "openorbital.export.\(UUID().uuidString)")!
        cadMouse.save(to: scratch)
        let values = scratch.dictionaryRepresentation().filter { $0.key.hasPrefix("device.") }
        if let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: url) }
    }

    public func importCadMouse() { guard !isReadOnly else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let scratch = UserDefaults(suiteName: "openorbital.import.\(UUID().uuidString)")!
        for (key, value) in values where key.hasPrefix("device.cadMouseProWireless.") { scratch.set(value, forKey: key) }
        setCadMouse(CadMouseSettings.load(from: scratch))
    }

    public func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SettingsLink.domain) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}


/// The settings' two parts: what is not one device (recipes, backup, startup, language, AI assistants), and the devices.
public enum SettingsSection: String, CaseIterable, Sendable {
    case general, devices

    /// The tab's name, also the window's title while it is chosen.
    public var title: String { StageBText.text("settings.window.tab." + rawValue) }
    /// The tab's symbol in the window's toolbar.
    public var symbol: String { self == .general ? "gearshape" : "computermouse" }
}
