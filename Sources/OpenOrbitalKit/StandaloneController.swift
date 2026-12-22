import AppKit
import OpenOrbitalCore
import OpenOrbitalDrawing

/// The screen and the keys of the SpaceMouse Enterprise, as seen by the standalone controller.
/// Implemented by the IOUSBHost/HID target (TDxDirect); faked in tests.
@MainActor
public protocol DirectDevice: AnyObject {
    /// Full redraw. `pixels` = 640×150 values in the device format. False when the write failed.
    func write(frame pixels: [UInt16]) -> Bool
    func setBrightness(_ percent: Int)
    func close()
}

/// An added device's cap: which device, and what the user set for it.
struct CapSource: Equatable {
    var device: String
    /// The device's own values (Any Application).
    var settings: CapSettings
    /// What apps set of the cap on this device themselves (`AppSettings.appCaps`).
    var apps: [String: AppCap] = [:]

    /// The cap in one app: the app's own values, else the device's.
    func settings(forApp app: String?) -> CapSettings { app.flatMap { apps[$0] }.map(settings.applying) ?? settings }
}

/// Our own mode: the daemon owns the screen and reads keys and cap itself.
/// The controller owns the device: key and cap events, the pressed keys, the lock into an app, the locked Mac and
/// the redraws. What a key or the cap does for an app is in the modules (`OwnModule`); hand-back is in the menu.
@MainActor
public final class StandaloneController {
    /// What the device side needs from the Mac. A module's own needs are its own hooks (`ClaudeHooks`).
    public struct Hooks {
        /// Posts a keystroke to an app.
        public var send: (KeyShortcut, pid_t) -> Bool
        /// Scrolls an app by pixels.
        public var scroll: (Int, pid_t) -> Void
        public var handBack: () -> Void
        /// Monotonic clock.
        public var now: () -> TimeInterval
        /// The process of a running app, by bundle id (nil when it isn't running).
        public var pid: (String) -> pid_t?
        /// Posts a media key as a keyboard's media keys do. False when it couldn't be posted.
        public var media: (MediaKey) -> Bool
        /// Opens an app (bundle id) or a link. False when it couldn't be opened.
        public var open: (String) -> Bool
        /// Locks the Mac or sleeps the display (`MacActions`; the hand-back is `handBack`). False when it couldn't.
        public var system: (SystemAction) -> Bool
        /// The Mac's "Reduce motion" setting: a pulsing tile is then drawn steadily, in its brighter state.
        public var reduceMotion: () -> Bool
        public init(send: @escaping (KeyShortcut, pid_t) -> Bool, scroll: @escaping (Int, pid_t) -> Void,
                    handBack: @escaping () -> Void, now: @escaping () -> TimeInterval,
                    pid: @escaping (String) -> pid_t? = { _ in nil }, media: @escaping (MediaKey) -> Bool = { _ in false },
                    open: @escaping (String) -> Bool = { _ in false }, system: @escaping (SystemAction) -> Bool = { _ in false },
                    reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
            self.send = send; self.scroll = scroll; self.handBack = handBack; self.now = now
            self.pid = pid; self.media = media; self.open = open; self.system = system; self.reduceMotion = reduceMotion
        }
    }

    private let device: DirectDevice
    let hooks: Hooks
    /// False when there is no device with a screen (`AddedDevicesController`): nothing is drawn, no screen is chosen, and
    /// nothing that only feeds a screen runs.
    let drawsScreen: Bool
    /// The modules, in the order they are asked. Set once, right after `init` (see `StandaloneController+BuiltIn`).
    var modules: [OwnModule] = []
    /// Reads the Enterprise's reports as its recipe describes them: one down and one up per key, and the cap's axes.
    private var reader: InputReportReader?
    private var cap = CapMotion()
    /// Special actions: hold one key, press another. A first key of a pair acts on its release.
    private var pairs = PairDetector()
    /// The device's special actions (from the settings).
    public var specialActions = SpecialActions() { didSet { refreshPairs() } }
    /// The pairs each app changes (bundle id → pair → action, `.nothing` = off there): `DevicePairs.loadApps`.
    public var appPairs: [String: [KeyPair: Action]] = [:] { didSet { refreshPairs() } }
    /// What apps set of the Enterprise's cap themselves (`AppSettings.appCaps`): the scroll direction in the app that scrolls.
    public var capApps: [String: AppCap] = [:]
    /// The Lock key went down (its own job: the app locks the device into the app in front, or releases it).
    public var onLockKey: (() -> Void)?
    private let settings: UserDefaults
    static let invertKey = "scrollInverted"
    private var scroller = ScrollMapper()
    /// Timing of redraws, logged with CSM_DEBUG=1 (to find what delays the cap).
    var redrawTimes: [Double] = []
    /// The screen state. Modules write their own part of it.
    var state = ScreenState()
    private var drawn: ScreenState?
    /// True while a module takes the cap for itself (tilt scrolling Claude); otherwise SolidCraft's bridge has it.
    var capTakenByModule: Bool { modules.contains { $0.tiltScrollPID != nil } }
    /// SolidCraft is the cap's app (in front, locked into, or the cap kept on it): only then does the navigation bridge
    /// get the cap, the view keys and the Lock key (task A6).
    public var solidCraftHasCap: Bool { capApp == ModuleCatalog.solidCraftApp }
    /// The motion stream's clients, while own mode serves them (docs/DESIGN-motion-stream.md, "The server").
    var stream: StreamHub? {
        didSet {
            guard stream !== oldValue else { return }
            oldValue?.onContext = nil; oldValue?.onLive = nil; oldValue?.onUnavailable = nil
            state.liveValues = [:]
            stream?.onContext = { [weak self] ids, app in self?.setContext(ids, forApp: app) }
            stream?.onUnavailable = { [weak self] commands, app in self?.setUnavailable(commands, forApp: app) }
            stream?.onLive = { [weak self] values in self?.state.liveValues = values }
            syncStream()
        }
    }
    /// The key whose press is being handled, for a command that has to hear its release too (the stream's keys).
    private(set) var holder: String?
    private var front: (bundleID: String, pid: pid_t, name: String?)?
    private var locked: (bundleID: String, pid: pid_t, name: String?)?
    /// Called when the lock changes (the lock LED follows it).
    public var onLockChanged: ((Bool) -> Void)?
    /// Our own app never locks onto itself.
    public var ignoredBundleIDs: Set<String> = ["com.kdrtt.openorbital"]
    private var tick: Timer?
    /// Setting: tilt forward scrolls up instead of down (follows the user's idea of "natural" scrolling).
    public private(set) var scrollInverted = false
    public private(set) var framesWritten = 0
    /// Optional diagnostics (the standalone app logs them to stderr).
    public var debug: ((String) -> Void)?
    /// Optional key log (one line per key event, with the monotonic clock `clock_gettime(CLOCK_MONOTONIC)` and the outcome).
    public var keyTrace: ((String) -> Void)?
    private var tiltEvents = 0, scrollsSent = 0

    /// The recipes this controller follows: a provider's module runs only while a recipe in use names that provider.
    public let registry: RecipeRegistry
    /// Makes the module of a provider; nil for a provider this build has none for (set by `StandaloneController+BuiltIn`).
    var makeModule: ((String) -> OwnModule?)?
    /// The order the providers' modules are asked in (SolidCraft's bridge first, as before recipes).
    static let providerOrder = BuiltInProvider.allCases.map(\.rawValue)
    private var started = false
    /// SolidCraft's bridge and cap settings, kept here so a SolidCraft module made later (its recipe switched on) gets them.
    var bridgeLink: NavBridgeLink?
    var bridgeSettings: (axes: BridgeAxes, speed: Double)?
    /// The Claude screen's chats setting, for a Claude module made later.
    var showSessionsSetting = true
    /// Changes a provider's usage window, by provider (set when its module is made, dropped when it goes, so nothing
    /// of a switched-off provider stays alive).
    var usageWindowSetters: [String: (UsageWindow) -> Void] = [:]
    nonisolated(unsafe) private var registryObserver: NSObjectProtocol?

    /// A controller without modules. `StandaloneController+BuiltIn` has the initialiser that adds the built-in ones.
    init(bare device: DirectDevice, hooks: Hooks, settings: UserDefaults, registry: RecipeRegistry = .shared, drawsScreen: Bool = true) {
        self.device = device; self.hooks = hooks; self.settings = settings; self.registry = registry; self.drawsScreen = drawsScreen
        scrollInverted = settings.bool(forKey: Self.invertKey)
        reader = Self.enterpriseRecipe(in: registry).flatMap { try? InputReportReader($0) }
        registryObserver = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: nil) { [weak self] _ in
            if Thread.isMainThread { MainActor.assumeIsolated { self?.recipesChanged() } }
            else { DispatchQueue.main.async { MainActor.assumeIsolated { self?.recipesChanged() } } }
        }
    }

    /// The recipe the Enterprise is read with: the one in use that names its driver. Own mode runs only with one
    /// (`OwnRoute.isAvailable`) and the registry lets no added recipe name the driver beside the built-in one; a registry
    /// without it (tests) falls back on the built-in recipe, so a controller always reads its device.
    static func enterpriseRecipe(in registry: RecipeRegistry) -> DeviceRecipe? {
        registry.devices(driver: DeviceDrivers.enterprise.name).first { $0.input != nil }
            ?? registry.device(settingsKey: device) ?? RecipeRegistry.shared.device(settingsKey: device)
    }

    deinit {
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
    }

    /// Brings the modules in line with the recipes in use: a provider whose recipe went off stops and goes, one whose
    /// recipe came on is made (and started when the controller runs). Modules without a provider stay as they are. Also
    /// marks the blocks and commands of recipes switched off, set aside or removed as unavailable on the screen.
    func syncModules() {
        state.unavailable = registry.unavailableModules
        refreshGreyKeys()
        refreshProviderLabels()
        guard let makeModule else { return }
        let wanted = registry.providers
        let have = modules.compactMap(\.provider)
        let next = Self.providerOrder.filter(wanted.contains)
        var made: [OwnModule] = []
        if next != have {
            let wasLocked = isLocked
            let gone = modules.filter { $0.provider.map { !wanted.contains($0) } ?? false }
            gone.forEach { $0.stop() }                      // also drops a lock of its own (SolidCraft's rotation lock)
            for name in gone.compactMap(\.provider) { usageWindowSetters[name] = nil }
            defer { if isLocked != wasLocked { onLockChanged?(isLocked) } }
            let kept = modules.filter { $0.provider == nil && !($0 is RecipeModule) }
            let providers: [OwnModule] = next.compactMap { name in
                if let existing = modules.first(where: { $0.provider == name }) { return existing }
                guard let module = makeModule(name) else { return nil }
                made.append(module)
                return module
            }
            modules = kept + providers + modules.filter { $0 is RecipeModule }
            if started { made.forEach { $0.start() } }
            if let active = locked ?? front { made.forEach { $0.activeAppChanged(bundleID: active.bundleID, pid: active.pid) } }
        }
        syncRecipeModule()
        // The screen a V key showed may be gone: show what the first V key shows, or let the display follow the apps.
        if let chosen = chosenLayer, !recipeLayers.contains(chosen) { chosenLayer = nil }
        if chosenLayer == nil {
            chosenLayer = ScreenKeys.names.lazy.compactMap { self.assignedLayer($0) }.first
            if chosenLayer == nil { layerShown = false }
        }
        refreshDefaultScreen()
        applyFocus()
        stream?.refresh()
    }

    /// The recipe module runs while a recipe in use has something for it (after the providers' modules, so they keep their
    /// `provider` commands); it follows every change of the recipes.
    private func syncRecipeModule() {
        let existing = modules.lazy.compactMap { $0 as? RecipeModule }.first
        if RecipeModule.snapshot(of: registry, modules: modules).isEmpty {
            guard let existing else { return }
            existing.stop()
            modules.removeAll { $0 === existing }
            return
        }
        let module = existing ?? RecipeModule(host: self)
        if existing == nil {
            modules.append(module)
            if started { module.start() }
        }
        module.refresh()
    }

    /// A provider's look of its recipe's keys changed (SolidCraft's rotation lock): the recipe module draws them again.
    func refreshRecipeKeys() { modules.lazy.compactMap { $0 as? RecipeModule }.first?.refresh() }

    private func refreshProviderLabels() {
        let labels = Self.providerLabels(in: registry)
        if state.providerLabels != labels { state.providerLabels = labels }
    }

    /// The labels of the commands a provider runs and draws, as their recipes show them in the chosen language.
    public static func providerLabels(in registry: RecipeRegistry) -> [String: String] {
        var labels: [String: String] = [:]
        for app in registry.recipes.compactMap(\.app) {
            for command in app.commands { if case .provider = command.run { labels[command.id] = app.shownLabel(command, registry: registry) } }
        }
        return labels
    }

    /// The name of the recipe switched off, set aside or removed that has this command, if any.
    private func switchedOffRecipe(command id: String) -> String? { registry.unavailableCommand(id)?.recipe }

    /// Changes and remembers the scroll direction.
    public func setScrollInverted(_ value: Bool) {
        scrollInverted = value
        settings.set(value, forKey: Self.invertKey)
    }

    public func start() {
        started = true
        modules.forEach { $0.start() }
        guard drawsScreen else { return }
        device.setBrightness(100)
        redrawIfNeeded()
        tick = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.redrawIfNeeded() }
        }
    }

    public func stop() {
        started = false
        // A stopped controller follows no recipe switch (it would make modules and start their pollers again).
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
        registryObserver = nil
        modules.forEach { $0.stop() }
        tick?.invalidate(); tick = nil
        device.close()
    }

    /// Frontmost app changed (nil when unknown). While the device is locked into an app, that app stays the active one.
    public func frontmostChanged(bundleID: String?, pid: pid_t?, name: String? = nil) {
        if let bundleID, let pid { front = (bundleID, pid, name) } else { front = nil }
        refreshActiveApp()
    }

    /// Locked into an app, or a module holds its own lock (SolidCraft's rotation lock): the lock LED follows this.
    public var isLocked: Bool { locked != nil || modules.contains { $0.holdsLock } }

    /// The lock key: lock into the app that is in front now, or release. Returns true when it is locked afterwards.
    @discardableResult
    public func toggleLock() -> Bool {
        guard !state.macLocked else { return false }
        // A lock into an app is always released first (a module could otherwise keep the Lock key for itself).
        if locked != nil {
            locked = nil
            refreshActiveApp()
            onLockChanged?(isLocked)
            return isLocked
        }
        // A module can take the Lock key for itself.
        for module in modules { if let result = module.toggleLock() { return result } }
        if let front, !ignoredBundleIDs.contains(front.bundleID) { locked = front }
        else { state.note = tr("device.controller.note.nothingToLock", "Nothing to lock into"); return false }
        refreshActiveApp()
        onLockChanged?(locked != nil)
        return locked != nil
    }

    /// The app the device works for: the one it is locked into, else the one in front.
    var activeApp: String? { (locked ?? front)?.bundleID }

    private func refreshActiveApp() {
        let active = locked ?? front
        modules.forEach { $0.activeAppChanged(bundleID: active?.bundleID, pid: active?.pid) }
        state.lockedAppName = locked.map { $0.name ?? $0.bundleID }
        state.frontApp = active?.bundleID
        scroller.reset()
        applyFocus()
    }

    // MARK: Focus (docs/history/PLAN-app-layouts.md, stage 3)

    /// The device's focus settings (from the settings).
    public var focusSettings = FocusSettings() { didSet { applyFocus() } }
    /// What each part of the device followed last.
    private(set) var focusState = FocusState()
    /// True while the screen of `chosenLayer` is shown as a layer (over every app). The display starts following the apps:
    /// a layer is shown only once the user picked it.
    private(set) var layerShown = false
    /// The layer a V key picked last (attention can show another one for a while); at the start, what V1 shows: the screen
    /// until an app with one comes to the front (`showDisplay`), not a layer over the apps.
    private var chosenLayer: String?
    /// Which screen V1, V2 and V3 show (from the settings).
    public var screenKeys = ScreenKeys() {
        didSet {
            // `applySettings` sets this on every settings change: an unchanged value changes nothing (it must not bring a
            // layer the user left back over the app).
            guard screenKeys != oldValue else { return }
            // Before the user picked a screen, or when the one picked is no V key's any more: what the first V key shows
            // takes its place. Whether the display shows a layer or follows the apps stays as it is.
            let assigned = ScreenKeys.names.compactMap(assignedLayer)
            if !layerPicked || chosenLayer.map({ !assigned.contains($0) }) ?? true {
                chosenLayer = nil; syncModules()
            }
        }
    }

    /// True once a V key or an action picked a screen, or a V key left one.
    private var layerPicked = false

    /// The layers of the recipes in use: what a V key can show.
    private var recipeLayers: Set<String> { Set(registry.modules.compactMap(\.layerID)) }

    /// The layer a V key ("V1") shows, when its recipe is in use.
    private func assignedLayer(_ key: String) -> String? {
        guard let layer = screenKeys.layer(for: key, modules: registry.modules), recipeLayers.contains(layer) else { return nil }
        return layer
    }

    /// "V1", "V2", "V3" for those keys.
    static func screenKeyName(_ key: EnterpriseKeyID) -> String? {
        switch key {
        case .v1: "V1"
        case .v2: "V2"
        case .v3: "V3"
        default: nil
        }
    }
    /// The app whose module calls for the user right now, and whether the user dismissed that call (any V key).
    private var calling: String?
    private var callDismissed = false
    /// The call that the focus uses: none once the user dismissed it.
    private var attention: String? { callDismissed ? nil : calling }
    /// True while the display shows an app's layout because its module calls for the user.
    var snapped: Bool { attention.map { focusSettings.app($0).attentionSnap && displayFocus == .app($0) } ?? false }
    /// The app the cap's focus is on (its module, else SolidCraft's bridge, gets the cap).
    private(set) var capApp: String?
    /// The app whose layout the side keys use; nil for Any Application.
    private(set) var keysApp: String?
    /// What the display shows (for tests and the debug log).
    private(set) var displayFocus: FocusSource = .anyApp

    /// The layer the display shows, when one is shown.
    private var shownLayerID: String? {
        guard layerShown else { return nil }
        return chosenLayer
    }

    /// The process the cap goes to for `bundleID`: the active app's when it is that app, else the running app's.
    func pid(ofCapApp bundleID: String) -> pid_t? {
        if let active = locked ?? front, active.bundleID == bundleID { return active.pid }
        return hooks.pid(bundleID)
    }

    /// Which apps have a layout for which part: the display, the modules' screens and the stored app layouts with
    /// blocks; the side keys, the stored app layouts with keys. The cap is left out: every app has a cap behaviour.
    private var focusLayouts: [FocusPart: Set<String>] {
        let own = layouts.filter { $0.device == Self.device && !$0.isLayer }
        // An app has a screen through its module's default screen, or a stored screen on its recipe's layer.
        let stored = Set(layouts.filter { $0.isLayer && !$0.blocks.isEmpty }.map(\.id))
        let screens = modules.compactMap { $0.layerID != nil && $0.defaultScreen != nil ? $0.appBundleID : nil }
            + registry.modules.compactMap { module in module.layerID.map(stored.contains) == true ? module.app : nil }
        // An app also has a screen, or side keys, while its current context has them.
        let contextScreens = contexts.keys.filter { contextScreen(for: $0) != nil }
        let contextKeys = contexts.keys.filter { !LayoutContext.keys(contextLayouts, device: Self.device, app: $0, contexts: contexts[$0]!).isEmpty }
        return [.display: Set(own.filter { !$0.blocks.isEmpty }.compactMap(\.app) + screens + contextScreens),
                .keys: Set(own.filter { !$0.keys.isEmpty }.compactMap(\.app) + contextKeys)]
    }

    /// Asks the focus resolver which layout each part uses, and shows it.
    func applyFocus() {
        let input = FocusInput(frontApp: front?.bundleID, lock: locked?.bundleID, attention: attention, layer: shownLayerID,
                               settings: focusSettings, layouts: focusLayouts)
        let sources = FocusResolver.resolve(input, state: &focusState, parts: [.display, .keys, .cap])
        let wasLocked = isLocked, hadCap = solidCraftHasCap
        if case .app(let app)? = sources[.cap] { capApp = app } else { capApp = nil }
        if hadCap, !solidCraftHasCap { solidCraft?.capLeft() }
        // SolidCraft's rotation lock shows only while SolidCraft has the cap: the LED follows the cap (A6 review, B1).
        if isLocked != wasLocked { onLockChanged?(isLocked) }
        if case .app(let app)? = sources[.keys] { keysApp = app } else { keysApp = nil }
        displayFocus = sources[.display] ?? .anyApp
        showDisplay(displayFocus)
        syncStream()
    }

    /// The navigation bridge got or lost its client: whether SolidCraft's bridge takes the cap's movement changed with it, and
    /// the stream's clients must hear it (`active`), not only at the next change of app or lock.
    func bridgeClientChanged() { syncStream() }

    /// Tells the stream who has the cap now. Cheap: nothing happens while nothing changed.
    func syncStream() {
        guard let stream else { return }
        let active = locked ?? front
        stream.rotationLocked = solidCraft?.rotationLocked ?? false
        stream.update(StreamSituation(app: capApp, pid: active?.bundleID == capApp ? active?.pid : nil, locked: locked != nil,
                                      macLocked: state.macLocked, taken: capTakenByModule || solidCraft?.hasCap ?? false))
    }

    /// Runs `body` with the key it is about, so a `stream` command can tell its app when the key comes up.
    func pressing(_ key: String, _ body: () -> Void) {
        holder = key
        defer { holder = nil }
        body()
    }

    /// Puts a layout on the display: a layer (the stored one with its id, else the built-in screen), an app's stored
    /// layout or its module's screen, or the Any Application layout. Nothing to show keeps what is shown.
    private func showDisplay(_ source: FocusSource) {
        let mine = layouts.filter { $0.device == Self.device }
        let any = mine.first { $0.app == nil && !$0.isLayer && !$0.blocks.isEmpty }
        switch source {
        case .layer(let id):
            showLayer(id)
            state.layout = mine.first { $0.isLayer && $0.id == id }
        case .app(let app):
            // The screen of the app's current context comes first (`setContext`).
            if let screen = contextScreen(for: app) { state.layout = screen }
            else if let own = mine.first(where: { $0.app == app && !$0.isLayer && !$0.blocks.isEmpty }) { state.layout = own }
            else if let layer = registry.modules.first(where: { $0.app == app })?.layerID {
                showLayer(layer)
                state.layout = mine.first { $0.isLayer && $0.id == layer }
            }
        case .anyApp:
            if let any { state.layout = any }
            else if !layerPicked, let first = chosenLayer, showLayer(first) {
                // No app with a screen came to the front yet: what the first V key shows, until one does.
                state.layout = mine.first { $0.isLayer && $0.id == first }
            }
        }
        // Nothing else to show keeps what is shown, except a context's screen that no longer applies: Any Application's
        // screen then, else the shown layer's.
        if let shown = state.layout, shown.context != nil, shown != currentContextScreen(source) { state.layout = any }
    }

    /// The context screen `source` shows now, if any.
    private func currentContextScreen(_ source: FocusSource) -> Layout? {
        if case .app(let app) = source { return contextScreen(for: app) }
        return nil
    }

    // MARK: Contexts (docs/history/PLAN-open-platform.md, "Contexts")

    /// The device's context layouts (from the settings): an app's screen and side keys for one of its modes.
    public var contextLayouts: [Layout] = [] { didSet { applyFocus() } }
    /// The current context of each app: its context ids, most specific first. Runtime only, never stored.
    private var contexts: [String: [String]] = [:]

    /// An app quit: its context goes with it (a relaunched app starts in no mode until it says one).
    public func appTerminated(bundleID: String) {
        guard contexts.removeValue(forKey: bundleID) != nil else { return }
        let before = state.screenLayout
        applyFocus()
        if state.screenLayout != before { state.pressed = [] }
    }

    /// The app's current context (empty when none was set).
    public func context(ofApp bundleID: String) -> [String] { contexts[bundleID] ?? [] }

    /// The screen of the app's current context: the layout of the first context id that has a screen.
    private func contextScreen(for app: String) -> Layout? {
        guard let ids = contexts[app] else { return nil }
        return LayoutContext.screen(contextLayouts, device: Self.device, app: app, contexts: ids)
    }

    /// True for an app the device knows: a recipe in use has it, or a layout (its own or a context's) is stored for it.
    private func isKnownApp(_ bundleID: String) -> Bool {
        registry.modules.contains { $0.app == bundleID }
            || layouts.contains { $0.device == Self.device && $0.app == bundleID }
            || contextLayouts.contains { $0.device == Self.device && $0.app == bundleID }
    }

    /// Sets which modes an app is in, most specific first (`["sketch", "sheetmetal", "design"]`); an empty list clears it.
    /// The one entry point for the context: the developer command now, the app itself over the stream later. The ids are
    /// checked (`LayoutContext.clean`: the pattern, at most 8; a repeated id counts once); a list with a bad id is refused
    /// whole, and an app the device doesn't know is ignored. The context is kept per app, so one set for an app in the
    /// back applies when it comes to the front. When the screen changes, a held display key is let go: its highlight
    /// doesn't move to the new screen, and its release runs nothing (as always). True when the context was taken.
    @discardableResult
    public func setContext(_ ids: [String], forApp bundleID: String) -> Bool {
        guard LayoutContext.isValidApp(bundleID), let clean = LayoutContext.clean(ids), isKnownApp(bundleID) else { return false }
        guard clean != context(ofApp: bundleID) else { return true }
        let before = state.screenLayout
        contexts[bundleID] = clean.isEmpty ? nil : clean
        applyFocus()
        if state.screenLayout != before { state.pressed = [] }
        return true
    }

    /// The screen of a layer: its provider's default screen, under a stored layer with its id (the modules hear of it).
    /// False when a module refuses it (Music without a player).
    @discardableResult
    private func showLayer(_ id: String) -> Bool {
        guard id != state.page else { return true }
        guard drawsScreen else { return false }
        guard modules.allSatisfy({ $0.canShow(layer: id) }) else { return false }
        state.page = id
        refreshDefaultScreen()
        modules.forEach { $0.pageChanged(to: id) }
        return true
    }

    /// The default screen of the shown layer, from the module whose layer it is (none: an empty screen).
    func refreshDefaultScreen() {
        state.defaultScreen = modules.first { $0.layerID == state.page }?.defaultScreen
    }

    /// Shows a recipe's screen as a layer. The apps stay where they are; only the device screen changes.
    public func setLayer(_ id: String) {
        guard id != chosenLayer || !layerShown || id != state.page else { return }
        layerShown = true
        state.note = ""
        if showLayer(id) { chosenLayer = id; layerPicked = true }
        applyFocus()
    }

    /// A module started or stopped calling for the user: the focus follows (attention snap).
    private func checkAttention() {
        let now = modules.first { $0.callsForUser }?.appBundleID
        guard now != calling else { return }
        calling = now
        callDismissed = false
        applyFocus()
    }

    /// V1, V2 or V3 (`layer`: the screen assigned to it, nil for none): shows that screen as a layer; pressed again while
    /// it is shown, leaves the layer, and the display then follows the apps from this screen on
    /// (docs/history/PLAN-app-layouts.md, stage 3).
    func screenKeyPressed(_ layer: String?) {
        if snapped {
            // The device jumped to an app that calls for the user: any V key sends it back, with a screen assigned or not.
            callDismissed = true
            state.note = tr("device.controller.note.back", "Back")
            applyFocus()
            return
        }
        guard let layer else { return }
        guard layerShown, layer == chosenLayer else { setLayer(layer); return }
        layerPicked = true                                  // leaving a layer is the user's pick too
        let app = registry.modules.first { $0.layerID == layer }?.app
        if let app { focusState.pick(app, parts: [.display], layouts: focusLayouts) }
        layerShown = false
        state.note = tr("device.controller.note.followsApps", "Screen follows the apps")
        applyFocus()
    }

    /// V1, V2 or V3 ("V1") was pressed: on the device, or chosen in the menu-bar menu (one path for both).
    func pressScreenKey(_ name: String) { screenKeyPressed(assignedLayer(name)) }

    // MARK: The menu-bar menu (the same entry points as the keys)

    /// The V keys that show a screen now, in key order, with the name of the recipe whose screen it is.
    public var screenChoices: [ScreenChoice] {
        ScreenKeys.names.compactMap { key in
            guard let layer = assignedLayer(key) else { return nil }
            return ScreenChoice(key: key, layer: layer, name: registry.modules.first { $0.layerID == layer }?.shownName(in: registry) ?? layer)
        }
    }

    /// The layer the display shows now; nil while it follows the apps (or an app that calls for the user).
    public var shownLayer: String? {
        if case .layer(let id) = displayFocus { return id }
        return nil
    }

    /// The menu chose a V key's screen: what pressing that key does, except that choosing the screen already shown
    /// changes nothing (a menu choice does not toggle).
    public func chooseScreen(key name: String) {
        guard let layer = assignedLayer(name), layer != shownLayer else { return }
        pressScreenKey(name)
    }

    /// The menu chose "Follows the Apps": what pressing the shown screen's V key does (leave the layer). Nothing while the
    /// display already follows the apps.
    public func followApps() {
        guard let layer = shownLayer, layerShown, layer == chosenLayer, !snapped else { return }
        screenKeyPressed(layer)
    }

    /// What the Lock key (`toggleLock`) would do now, in the order it decides: release a lock into an app, let a module
    /// take the key (SolidCraft's rotation lock), lock into the app in front.
    public var lockChoice: LockChoice {
        if let locked { return .unlock(app: locked.name ?? locked.bundleID) }
        if let title = modules.lazy.compactMap(\.lockKeyTitle).first { return .module(title: title) }
        if let front, !ignoredBundleIDs.contains(front.bundleID) { return .lock(app: front.name ?? front.bundleID) }
        return .nothing
    }

    /// The Mac is locked: show it on the screen and let nothing through (no keys, no cap, no bridge, no scrolling), so
    /// the device can never act on a locked Mac. Set by the app from the system's lock and unlock notifications.
    private var lockedAt: TimeInterval?

    public var macLocked: Bool {
        get { state.macLocked }
        set {
            guard newValue != state.macLocked else { return }
            state.macLocked = newValue
            lockedAt = newValue ? hooks.now() : nil
            state.lockClock = 0
            modules.forEach { $0.macLockChanged() }
            state.pressed = []
            if newValue { stream?.releaseAllKeys() }
            syncStream()
            pairs.reset()
            scroller.reset()
            redrawIfNeeded()
        }
    }

    /// The device's stored layouts (from the settings). A stored layer replaces the built-in screen with its id; the side
    /// keys follow the front app's layout, else Any Application.
    public var layouts: [Layout] = [] { didSet { applyFocus() } }
    /// Blocks that stay over every screen (from the settings).
    public var pinned: [Block] {
        get { state.pinned }
        set { state.pinned = newValue }
    }
    static let device = DeviceKind.spaceMouseEnterprise.settingsKey

    /// Runs a side key's action from the layouts. True when the key was handled (its built-in job must not run too).
    private func runAssigned(_ id: EnterpriseKeyID) -> Bool {
        guard id.isAssignable else { return false }
        var action = LayoutResolver.resolve(layouts: layouts, device: Self.device, frontApp: keysApp,
                                            contexts: keysApp.map(context(ofApp:)) ?? [], contextLayouts: contextLayouts).action(forKey: id.rawValue)
        if action == .builtIn, let shortcut = id.defaultShortcut { action = .keystroke(shortcut.description, .frontApp) }
        if action == .builtIn { return false }
        perform(action)
        return true
    }

    /// One raw input report of the Enterprise, with the report id as byte 0.
    public func handle(report bytes: [UInt8]) {
        // The key state follows the device also while the Mac is locked, so no key is left "held" afterwards.
        let events = reader?.read(bytes) ?? []
        guard !state.macLocked else { return }
        for event in events {
            switch event {
            case .keyDown(let key): keyMoved(KeyChange(key: key, down: true))
            case .keyUp(let key): keyMoved(KeyChange(key: key, down: false))
            case .axes(let values): cap.apply(values); capMoved(cap)
            case .battery: break
            }
        }
    }

    private func keyMoved(_ change: KeyChange) {
        // The pairs of the app the device works for, taken when a key goes down and no first key waits.
        if change.down, !pairs.isHoldingBack { refreshPairs() }
        for decision in pairs.handle(change, at: hooks.now()) { apply(decision) }
    }

    /// The pairs that run now: Any Application's, changed by those of the app the device works for (`activeApp`: the app
    /// it is locked into, else the app in front; a layer over all apps changes nothing), as an added device's pairs and keys.
    /// Not `keysApp`: an app without side keys of its own leaves those with the previous app, but its pairs are its own.
    var effectivePairs: [KeyPair: Action] {
        DevicePairs.merged(PairDetector.actions(specialActions), activeApp.flatMap { appPairs[$0] } ?? [:])
    }

    private func refreshPairs() {
        let actions = effectivePairs
        if actions != pairs.actions { pairs.actions = actions }
    }

    /// Tilting forward scrolls up in the app that has the cap: its own setting, else the device's.
    func reverseScroll(source: CapSource?) -> Bool {
        if let source { return source.settings(forApp: capApp).reverseScroll }
        return capApp.flatMap { capApps[$0]?.reverseScroll } ?? scrollInverted
    }

    /// The added device whose cap movement the modules are asked about now; nil for the Enterprise's.
    private(set) var capSource: CapSource?

    /// A cap was pushed (the Enterprise's, or an added device's with its own settings, `source`): the modules are asked
    /// first, then the stream's apps, then a tilt scrolls.
    func capMoved(_ cap: CapMotion, from kind: DeviceKind = .spaceMouseEnterprise, source: CapSource? = nil) {
        guard !state.macLocked else { return }
        syncStream()
        capSource = source
        defer { capSource = nil }
        for module in modules where module.motion(x: cap.x, y: cap.y, z: cap.z, pitch: cap.pitch, roll: cap.roll, yaw: cap.yaw) { return }
        // Who of the stream's apps receives it, if any, is the hub's to say: none while a built-in part has the cap.
        stream?.motion(cap.report, from: kind)
        if abs(cap.pitch) > scroller.deadZone {
            tiltEvents += 1
            if tiltEvents == 1 || tiltEvents % 100 == 0 {
                debug?("tilt \(cap.pitch), \(tiltEvents) tilt readings so far, app pid \(activeModulePID.map(String.init) ?? "none"), scrolls sent \(scrollsSent)")
            }
        }
        guard let pid = modules.lazy.compactMap(\.tiltScrollPID).first, let pixels = scroller.update(pitch: cap.pitch, now: hooks.now()) else { return }
        scrollsSent += 1
        hooks.scroll(reverseScroll(source: source) ? -pixels : pixels, pid)
    }

    /// What the pair detector decided for one key change.
    private func apply(_ decision: PairDetector.Decision) {
        switch decision {
        case let .pass(change, heldBack):
            keyChanged(change, trace: heldBack.map { String(format: " held back %.3fs (first key of a pair, acts on release)", $0) } ?? " at once")
        case let .wait(change):
            traceKey(change, extra: " waits (first key of a pair)")
        case let .fire(pair, action):
            perform(action)
            if let keyTrace {
                keyTrace(String(format: "%.3f pair %@ + %@ -> %@", Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9,
                                pair.first, pair.second, action.text))
            }
        case let .swallow(change):
            traceKey(change, extra: " swallowed (part of a pair)")
        }
    }

    /// One key of the Enterprise went down or up.
    private func keyChanged(_ change: KeyChange, trace: String = "") {
        defer { traceKey(change, extra: trace) }
        holder = change.key
        defer { holder = nil }
        if !change.down { stream?.release(change.key) }
        guard let key = EnterpriseKeyID(rawValue: change.key) else { return }
        let down = change.down
        if down, key == .lock { onLockKey?() }
        if down, runAssigned(key) { return }
        for module in modules where module.keyEvent(key, down: down) { return }
        if down, let name = Self.screenKeyName(key) { pressScreenKey(name) }
        guard let number = key.displayNumber else { return }
        if down {
            state.pressed.insert(number)
            act(onKey: number)
        } else {
            state.pressed.remove(number)
        }
    }

    /// One line in the key log (`debugKeys`).
    private func traceKey(_ change: KeyChange, extra: String = "") {
        guard let keyTrace else { return }
        let mono = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
        keyTrace(String(format: "%.3f key=%@ down=%@%@ -> note '%@' appPID=%@ front=%@ pressedSet=%@",
                        mono, change.key, change.down ? "yes" : "no", extra, state.note,
                        activeModulePID.map(String.init) ?? "none", front?.bundleID ?? "none",
                        state.pressed.sorted().map(String.init).joined(separator: ",")))
    }

    /// A display key went down: its action in the screen's layout runs. A command goes to the module that has it; a key
    /// that does its block's own job goes to the module that made the block.
    private func act(onKey number: Int) {
        guard let block = state.screenLayout.block(covering: number) else { return }
        let action = block.action(for: number)
        if let recipe = state.unavailableRecipe(of: block) { state.note = ModuleCatalog.needsRecipe(recipe); return }
        if action == .builtIn { _ = modules.first { $0.blockKeyPressed(block, key: number) } } else { perform(action) }
    }

    /// What a key says when its stored action breaks the layout rules (`LayoutValidator.isRunnable`): it does nothing.
    public static var unavailableActionNote: String { tr("device.controller.note.actionUnavailable", "This key's action can't be used") }

    /// Runs an action that isn't a key's own job (a display key's or a side key's, or a recipe's command). An action a layout from outside could
    /// not hold (an `open:` of another scheme, a malformed keystroke) is unavailable: it does nothing and says so.
    /// `named`: a keystroke names its letter (a recipe's), so it goes to that letter's place on this keyboard (`KeyboardLayout`).
    func perform(_ action: Action, named: Bool = false) {
        guard LayoutValidator.isRunnable(action) else { state.note = Self.unavailableActionNote; return }
        switch action {
        case .builtIn, .nothing: break
        case .command(let id):
            if !modules.contains(where: { $0.run(command: id) }) {
                state.note = switchedOffRecipe(command: id).map(ModuleCatalog.needsRecipe) ?? tr("device.controller.note.unknownCommand", "Unknown command")
            }
        case .keystroke(let text, let target):
            guard let text = KeyShortcut(text) else { return }
            let shortcut = named ? KeyboardLayout.placed(text) : text
            let pid: pid_t?
            switch target {
            case .frontApp: pid = front?.pid
            // Two copies of the app can run (a nightly build next to the stable one): the one in front gets the key.
            case .app(let bundleID): pid = front?.bundleID == bundleID ? front?.pid : hooks.pid(bundleID)
            }
            guard let pid else {
                state.note = target == .frontApp ? tr("device.controller.note.noFrontApp", "No app in front")
                    : tr("device.controller.note.appNotRunning", "{app} isn't running", ["app": appName(target.text)])
                return
            }
            if hooks.send(shortcut, pid) { state.confirm(shortcut.description) }
            else { state.note = tr("device.controller.note.notSent", "Not sent (Accessibility access missing)") }
        case .media(let key):
            if !hooks.media(key) { state.note = tr("device.controller.note.notSent", "Not sent (Accessibility access missing)") }
        case .open(let thing):
            if hooks.open(thing) { state.confirm(tr("device.controller.note.opening", "Opening")) }
            else { state.note = tr("device.controller.note.openFailed", "Could not open it") }
        case .showLayer(let id):
            if recipeLayers.contains(id) { setLayer(id) }
            else if let off = registry.unavailableLayer(id) { state.note = ModuleCatalog.needsRecipe(off) }
            else { state.note = tr("device.controller.note.noScreen", "No screen {id}", ["id": id]) }
        case .system(let action):
            switch action {
            case .handBack: hooks.handBack()
            case .lockMac: if !hooks.system(action) { state.note = tr("device.controller.note.notLocked", "Not locked (Accessibility access missing)") }
            case .sleepDisplay: if !hooks.system(action) { state.note = tr("device.controller.note.sleepFailed", "Could not sleep the display") }
            }
        }
    }

    // MARK: Keys whose command can't start now

    /// What each app said it can't start now, in its own names, by bundle id.
    private var notNow: [String: Set<String>] = [:]

    /// An app says which of its commands can't start now (over the stream, or SolidCraft over its bridge): their keys are
    /// drawn grey. Only drawn: the key still works, because the app's word can be a moment old.
    func setUnavailable(_ commands: [String], forApp bundleID: String) {
        notNow[bundleID] = commands.isEmpty ? nil : Set(commands)
        refreshGreyKeys()
    }

    /// A key is grey while none of the commands it can start in its app can.
    private func refreshGreyKeys() {
        var grey: Set<String> = []
        for recipe in registry.apps {
            guard let commands = notNow[recipe.app] else { continue }
            for command in recipe.commands where !command.appCommands.isEmpty && command.appCommands.allSatisfy(commands.contains) { grey.insert(command.id) }
        }
        if state.greyCommands != grey { state.greyCommands = grey }
    }

    /// SolidCraft's state over its navigation bridge. It is asked about the commands its recipes name (`appCommands`),
    /// again whenever the recipes change.
    func follow(_ bridge: NavBridgeServer) {
        bridge.onContext = { [weak self] ids in self?.setContext(ids, forApp: ModuleCatalog.solidCraftApp) }
        bridge.onUnavailable = { [weak self] commands in self?.setUnavailable(commands, forApp: ModuleCatalog.solidCraftApp) }
        bridge.watchedCommands = { [weak self] in self?.appCommands(of: ModuleCatalog.solidCraftApp) ?? [] }
        followedBridge = bridge
    }

    /// The bridge whose SolidCraft is asked about its commands (`follow`).
    private weak var followedBridge: NavBridgeServer?

    /// What an app itself calls the commands its recipes offer for keys, each once, in the recipes' order.
    func appCommands(of bundleID: String) -> [String] {
        var ids: [String] = []
        for recipe in registry.apps where recipe.app == bundleID {
            for id in recipe.commands.flatMap(\.appCommands) where !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    private func recipesChanged() {
        syncModules()
        followedBridge?.watchChanged()
    }

    /// An app's name for a note: its recipe's name, else its bundle id.
    private func appName(_ bundleID: String) -> String { registry.modules.first { $0.app == bundleID }?.shownName(in: registry) ?? bundleID }

    private var activeModulePID: pid_t? { modules.lazy.compactMap(\.activePID).first }

    /// New pictures of a set's icons one redraw may make (tests change it).
    var picturesPerFrame = IconArtist.picturesPerFrame
    /// Redraws in a row that had icons waiting for their pictures.
    private var incompleteFrames = 0
    /// The most redraws in a row that ask for another one (12 keys, each with its pressed look, take 8 at 3 a frame).
    static let maxIncompleteFrames = 20

    /// The language changed: the recipes' key texts are made again, a note in the old language goes, and the screen is
    /// drawn once more on the next tick.
    public func languageChanged() {
        refreshRecipeKeys()
        refreshProviderLabels()
        state.unavailable = registry.unavailableModules
        refreshDefaultScreen()
        state.note = ""
        drawn = nil
    }

    /// A frame did not reach the device (the write runs off the main thread and fails later): it counts as not drawn, so
    /// the next tick writes the screen again, also when nothing on it changes, until a write works or the route gives up.
    public func screenWriteFailed() { drawn = nil }

    /// The note seen last (its `noteSerial`) and when.
    private var noteSeen: (serial: Int, at: TimeInterval) = (0, 0)
    /// The warning seen last (its `warningSerial`) and when.
    private var warningSeen: (serial: Int, at: TimeInterval) = (0, 0)
    /// A screen without a status tile shows a new note (not a key's confirmation, `noteConfirms`) in a strip for `noteBannerSeconds`: one redraw to show it (the note's
    /// own) and one to take it away. On a Claude screen nothing changes, so nothing is drawn again.
    func showNoteBanner() {
        let now = hooks.now()
        if state.noteSerial != noteSeen.serial { noteSeen = (state.noteSerial, now) }
        if state.warningSerial != warningSeen.serial { warningSeen = (state.warningSerial, now) }
        // A warning shows on every screen, the Claude screens too, and puts the note's strip aside while it shows.
        let warning = state.warning != nil && now - warningSeen.at < ScreenRenderer.noteBannerSeconds
        if state.warningShown != warning { state.warningShown = warning }
        let show = !warning && !state.note.isEmpty && !state.noteConfirms && now - noteSeen.at < ScreenRenderer.noteBannerSeconds && !ScreenRenderer.showsNote(state.screenLayout)
        if state.noteBanner != show { state.noteBanner = show }
    }

    /// Redraws only when something changed (the device takes about 30 frames per second).
    public func redrawIfNeeded() {
        guard drawsScreen else { return }
        if let lockedAt {
            // 20 steps a second while the lock animates, then two a second for the slow drift.
            let t = hooks.now() - lockedAt
            state.lockClock = t < 2 ? (t * 20).rounded(.down) / 20 : (t * 2).rounded(.down) / 2
        }
        modules.forEach { $0.beforeRedraw() }
        refreshDefaultScreen()
        state.pulse = pulseLevel()
        showNoteBanner()
        checkAttention()
        syncStream()
        guard state != drawn else { return }
        let started = hooks.now()
        let (frame, complete) = ScreenRenderer.renderFrame(state, budget: IconArtist.PictureBudget(limit: picturesPerFrame))
        let rendered = hooks.now()
        let previous = drawn
        if device.write(frame: frame) {
            framesWritten += 1
            // A frame with icons of a set still waiting for their pictures is drawn again on the next tick, at most
            // `maxIncompleteFrames` times in a row (so a picture that never fits can't redraw forever).
            incompleteFrames = complete ? 0 : incompleteFrames + 1
            if complete || incompleteFrames > Self.maxIncompleteFrames { drawn = state; incompleteFrames = 0 }
        }
        if let debug {
            redrawTimes.append(hooks.now() - started)
            debug(String(format: "redraw: render %.1f ms, write %.1f ms, why: %@", (rendered - started) * 1000, (hooks.now() - rendered) * 1000,
                         previous.map { Self.difference($0, state) } ?? "first"))
        }
    }

    public var screenState: ScreenState { state }

    /// The steps of a pulsing tile's brightness, one each beat: it breathes from its own background up to the brighter one
    /// and back, a whole breath in 1.6 seconds.
    static let pulseSteps: [Double] = [0, 0.5, 1, 0.5]
    /// The beat in steps a second: the chat tiles' blink's (`ClaudeModule.beforeRedraw`). A pulse adds no timer of its own:
    /// the redraw tick (every 50 ms) reads it, and the screen is written only when a step changes, 2.5 frames a second.
    static let pulseRate = 2.5

    /// How bright pulsing tiles are now: 1, steady, when the screen shows none, the Mac is locked or "Reduce motion" is on.
    func pulseLevel() -> Double {
        // Only for a tile the renderer animates: a stored pulsing block that is not drawn never keeps the screen redrawing.
        guard !state.macLocked, !LayoutValidator.pulsingBlocks(state.screenLayout.blocks).isEmpty, !hooks.reduceMotion() else { return 1 }
        let step = Int((hooks.now() * Self.pulseRate).rounded(.down))
        return Self.pulseSteps[((step % Self.pulseSteps.count) + Self.pulseSteps.count) % Self.pulseSteps.count]
    }

    /// Which parts of the screen state changed (for the debug log).
    static func difference(_ a: ScreenState, _ b: ScreenState) -> String {
        let mirrorA = Mirror(reflecting: a), mirrorB = Mirror(reflecting: b)
        var changed: [String] = []
        for (childA, childB) in zip(mirrorA.children, mirrorB.children) where String(describing: childA.value) != String(describing: childB.value) {
            changed.append(childA.label ?? "?")
        }
        return changed.isEmpty ? "none" : changed.joined(separator: ",")
    }
}
