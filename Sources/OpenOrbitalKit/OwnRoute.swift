import AppKit
import OpenOrbitalCore
import TDxDirect

/// Adapter from the Objective-C device to the controller's protocol. Counts failed writes in a row.
@MainActor
final class DirectDeviceAdapter: DirectDevice, @unchecked Sendable {
    let device: TDxDirectDevice
    private(set) var failuresInARow = 0
    var onTooManyFailures: (() -> Void)?
    /// A frame failed (on the main thread): the controller writes the screen again on its next tick.
    var onWriteFailed: (() -> Void)?

    /// USB writes take 60–80 ms for a frame. They run here, off the main thread, which also carries the cap, the
    /// navigation bridge and the CadMouse scroll tap (a busy main thread holds back every scroll event on the Mac).
    /// Only the newest waiting frame is written; older ones are dropped.
    private let queue = DispatchQueue(label: "OpenOrbital.display", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: Data?
    private var writing = false

    init(_ device: TDxDirectDevice) { self.device = device }

    func write(frame pixels: [UInt16]) -> Bool {
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }   // little endian on arm64 and x86_64
        lock.lock()
        pending = data
        let start = !writing
        writing = true
        lock.unlock()
        if start { queue.async { [self] in drain() } }
        return failuresInARow < 30
    }

    private func drain() {
        while true {
            lock.lock()
            guard let data = pending else { writing = false; lock.unlock(); return }
            pending = nil
            lock.unlock()
            let ok = (try? device.writeFrame(data)) != nil
            DispatchQueue.main.async { [self] in
                if ok { failuresInARow = 0 } else {
                    failuresInARow += 1
                    onWriteFailed?()
                    if failuresInARow == 30 { onTooManyFailures?() }   // about 30 failed redraws in a row
                }
            }
        }
    }

    func setBrightness(_ percent: Int) { queue.async { [device] in device.setBrightness(percent) } }
    func close() {
        lock.lock(); pending = nil; lock.unlock()
        queue.sync {}   // let a write in progress finish before the device goes
        device.close()
    }
}

/// The LEDs through the seized device handle (closing it is the route's job, not the LED controller's).
@MainActor
final class DeviceLEDOutput: LEDOutput {
    let device: TDxDirectDevice
    init(_ device: TDxDirectDevice) { self.device = device }
    func write(mask: UInt8) -> Bool { device.setLEDMask(mask) }
    func close() {}
}

/// Own mode: we draw the whole screen and read keys and cap ourselves. 3DconnexionHelper must be stopped first
/// (the ModeController does that). The screen interface is opened without seizing, so a helper that still runs makes this fail.
@MainActor
public final class OwnRoute: Route {
    private let settings: AppSettings
    private var device: DirectDeviceAdapter?
    private var controller: StandaloneController?
    /// Tells the controller which app is in front and which apps quit.
    private var apps: AppFollower?
    private var usageTimer: Timer?
    private var sessionTimer: Timer?
    /// The recipes own mode follows (providers come and go with them).
    private let registry: RecipeRegistry
    private var registryObserver: NSObjectProtocol?
    /// The device is held exclusively in this run (the bridge setting as it was at `start`): only then may the bridge run.
    private var bridgeAllowed = false
    /// Counts starts and stops, so a start that waited for the device notices a stop in between.
    private var generation = 0
    /// Between a successful open and `stop` (tests set it by hand).
    var holdsDevice = false
    /// A switched-on device recipe names the Enterprise's driver (`tdx-enterprise`): own mode drives the device only then.
    public var isAvailable: Bool { DeviceDrivers.enterprise.isOn(in: registry) }
    /// The Enterprise is plugged in (its screen interface exists; opens nothing).
    public var isDevicePresent: Bool { present() }
    private let present: () -> Bool
    public var onFailure: ((String) -> Void)?
    /// The LED output of the device this route holds (nil again when it lets go), for the LED controller to use.
    public var onLEDOutput: ((LEDOutput?) -> Void)?
    public var onHandBackRequest: (() -> Void)?
    public var onLockChanged: ((Bool) -> Void)?
    /// The Lock key was pressed while this route holds the device exclusively.
    public var onLockKey: (() -> Void)?
    public var isLocked: Bool { controller?.isLocked ?? false }
    public func toggleLock() { controller?.toggleLock() }
    /// Sets an app's current context while own mode runs (`StandaloneController.setContext`). False when own mode isn't
    /// running or the controller refused it. Runtime only: a new run starts without contexts.
    @discardableResult
    public func setContext(_ ids: [String], forApp bundleID: String) -> Bool { controller?.setContext(ids, forApp: bundleID) ?? false }
    /// For the menu-bar menu while own mode runs: the V keys' screens, the one shown, what the Lock key would do, the
    /// Claude plan the usage tile read (nil when unknown), and the menu's two screen choices (the keys' own paths).
    public var screenChoices: [ScreenChoice] { controller?.screenChoices ?? [] }
    public var shownLayer: String? { controller?.shownLayer }
    public var lockChoice: LockChoice? { controller?.lockChoice }
    public var planName: String? { controller?.screenState.planName }
    public func chooseScreen(key: String) { controller?.chooseScreen(key: key) }
    public func followApps() { controller?.followApps() }
    /// The Mac is locked: the device shows it and does nothing (also applied to a controller that starts later).
    public var macLocked = false { didSet { controller?.macLocked = macLocked; wireless?.macLocked = macLocked } }

    /// Opens the Enterprise (held exclusively with `true`). Tests give one that never touches a device.
    private let open: (Bool) throws -> TDxDirectDevice

    /// The motion stream, served while this route runs; nil: not at all (tests).
    private let stream: StreamService?

    public init(settings: AppSettings, registry: RecipeRegistry = .shared, stream: StreamService? = nil,
                open: @escaping (Bool) throws -> TDxDirectDevice = { try TDxDirectDevice.openExclusive($0) },
                present: @escaping () -> Bool = { TDxDirectDevice.isPresent() }) {
        self.settings = settings; self.registry = registry; self.stream = stream; self.open = open; self.present = present
    }
    /// SolidCraft's lines go to its client on the stream's socket, else to the older port's.
    private let bridgeLinks = NavBridgeLinks()
    private var navBridge: NavBridgeServer?
    /// SolidCraft (or another bridge client) is connected.
    public var navBridgeConnected: Bool { bridgeLinks.hasClient }
    /// The bridge runs: SolidCraft may come through one of the two doors.
    private var bridgeOn = false
    /// "off", "waiting" or "connected" (for the settings screens).
    public var navBridgeState: String { bridgeOn ? (bridgeLinks.hasClient ? "connected" : "waiting") : "off" }
    /// What the bridge's clients call themselves, when one of them is not SolidCraft ("": it gives no name); nil otherwise. For the Cap tab: TCP
    /// proves no more than the user, so the settings show the claim as a claim.
    public var navBridgeClaim: String? {
        // On the socket macOS says who it is.
        guard bridgeLinks.socket?.hasClient != true else { return nil }
        let names = navBridge?.clientNames ?? []
        return NavBridgeServer.claim(of: names)
    }
    /// What the bridge's clients call themselves (quoted, cut), for the log and the diagnostic report. "SolidCraft" for the
    /// client on the stream's socket, whom macOS names.
    public var navBridgeClientNames: [String] {
        var names: [String] = bridgeLinks.socket?.hasClient == true ? ["SolidCraft (socket)"] : []
        for name in navBridge?.clientNames ?? [] { names.append(name.map { RecipeText.quote($0, limit: 60) } ?? "(no name)") }
        return names
    }
    /// The bridge got or lost a client.
    public var onBridgeChange: (() -> Void)?
    /// Something about this run the user should know, that does not stop it (the Enterprise could not be held; the SpaceMouse
    /// Wireless's receiver is not ready or was refused). Nil when all is well. The menu and the settings show it.
    public var notice: String? { holdNotice ?? wireless?.problem }
    /// The notice changed.
    public var onNotice: (() -> Void)?
    private var holdNotice: String?

    /// The bridge setting asked for the device to be held, and macOS did not let it be (another program holds it): the
    /// bridge does not run, and the user is told why.
    static func holdNotice(seizeWanted: Bool, exclusive: Bool) -> String? {
        seizeWanted && !exclusive
            ? tr("error.mode.notHeld", "The SpaceMouse could not be held: the cap also moves the pointer, so it does not move SolidCraft's view.")
            : nil
    }
    /// The SpaceMouse Wireless (through its receiver) drives the same bridge while this route runs.
    private var wireless: SpaceMouseWirelessController?
    /// The SpaceMouse Wireless reported its battery level.
    public var onWirelessBattery: ((Int) -> Void)?

    /// The controller of a run, before anything of it starts, and nil when the run ends: while it is there the added
    /// devices' keys and cap go to it (`AddedDevicesController`).
    public var onController: ((StandaloneController?) -> Void)?

    /// `CSM_FAKE_SESSIONS=1`: three made-up chats, to look at the layout without real titles.
    static var demoSessions: [ClaudeSession] {
        let now = Date()
        return [
            ClaudeSession(id: "local_demo1", title: "Garden planner", lastActivity: now, lastFocused: now, working: true, needsYou: false),
            ClaudeSession(id: "local_demo2", title: "Tide tables", lastActivity: now - 60, lastFocused: now - 60, working: false, needsYou: true),
            ClaudeSession(id: "local_demo3", title: "Website redesign for the bakery", lastActivity: now - 600, lastFocused: now - 600, working: false, needsYou: false)]
    }

    public func start() async throws {
        // The bridge setting is read once, here: the device is held exclusively or not for the whole run, and the bridge
        // (and the SpaceMouse Wireless's receiver) may only run while it is held. A changed setting applies at the next start.
        let seize = settings.navBridge
        bridgeAllowed = seize
        generation += 1
        let mine = generation
        guard isAvailable else { throw RouteError(Self.offMessage) }
        var opened: TDxDirectDevice?
        var lastError: Error?
        for _ in 0..<10 {                                  // the driver needs a moment to let go
            // `stop` ran while this waited: try no more (an open now could hold the device after the stop).
            guard generation == mine else { throw RouteError(tr("error.mode.stoppedWhileStarting", "own mode was stopped while it started")) }
            guard isAvailable else { throw RouteError(Self.offMessage) }
            do { opened = try open(seize); break } catch { lastError = error }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard let opened else { throw RouteError(lastError?.localizedDescription ?? tr("error.mode.cannotOpenDevice", "cannot open the device")) }
        // `stop` ran while this waited for the device: give it back at once and set nothing up.
        guard generation == mine else { opened.close(); throw RouteError(tr("error.mode.stoppedWhileStarting", "own mode was stopped while it started")) }
        guard isAvailable else { opened.close(); throw RouteError(Self.offMessage) }
        holdsDevice = true
        // The bridge (and the receiver) only while the device is really held: a seize macOS refused opened it shared.
        bridgeAllowed = seize && opened.isExclusive
        holdNotice = Self.holdNotice(seizeWanted: seize, exclusive: opened.isExclusive)
        if let holdNotice { NSLog("[OpenOrbital] %@", holdNotice); onNotice?() }
        // Unplugged or re-enumerated: own mode ends and the device goes back to 3DxWare (the mode controller's fallback).
        opened.onRemoved = { [weak self] in
            guard let self, self.holdsDevice else { return }
            self.holdsDevice = false                        // tell once; `stop` follows
            self.onFailure?(tr("error.mode.deviceUnplugged", "the SpaceMouse Enterprise was unplugged"))
        }

        if !KeystrokeSender.isTrusted { KeystrokeSender.requestTrust() }
        let adapter = DirectDeviceAdapter(opened)
        device = adapter
        onLEDOutput?(DeviceLEDOutput(opened))
        adapter.onTooManyFailures = { [weak self] in self?.onFailure?("the screen stopped answering") }

        let hooks = StandaloneController.Hooks.live(handBack: { [weak self] in self?.onHandBackRequest?() })
        let player = AppleMusicPlayer()
        if ProcessInfo.processInfo.environment["CSM_DEBUG"] == "1" {
            player.debug = { FileHandle.standardError.write(Data("[OpenOrbital] music: \($0)\n".utf8)) }
        }
        let settings = self.settings
        let controller = StandaloneController(device: adapter, hooks: hooks, showSessions: settings.showSessions, media: player,
                                              settings: settings.defaults, registry: registry,
                                              claudeParts: { ClaudeParts.live(window: settings.usageWindow) })
        adopt(controller)
        adapter.onWriteFailed = { [weak controller] in controller?.screenWriteFailed() }
        if settings.keyLog {            // Settings › General › Troubleshooting, or defaults write com.kdrtt.openorbital debugKeys -bool true
            let url = AppLog.keyLogURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            AppLog.log(.app, "key log on: own screen mode writes key timing to ~/Library/Application Support/OpenOrbital/keys.log")
            let handle = try? FileHandle(forWritingTo: url)
            controller.keyTrace = { line in try? handle?.write(contentsOf: Data((line + "\n").utf8)) }
        }
        controller.onLockChanged = { [weak self] locked in self?.onLockChanged?(locked) }
        if ProcessInfo.processInfo.environment["CSM_DEBUG"] == "1" {
            controller.debug = { FileHandle.standardError.write(Data(("[OpenOrbital] " + $0 + "\n").utf8)) }
        }
        syncBridge()
        registryObserver = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followRecipes() }
        }

        // While the device is held exclusively the LED controller's own handle is closed, so the Lock key
        // arrives only here. Without the exclusive hold the LED controller still reports it itself.
        let seized = opened.isExclusive
        controller.onLockKey = { [weak self] in if seized { self?.onLockKey?() } }
        opened.onReport = { report in
            let bytes = [UInt8](report)
            MainActor.assumeIsolated { controller.handle(report: bytes) }
        }
        apps = AppFollower(controller)
        controller.macLocked = macLocked
        controller.layouts = LayoutStore.layouts(in: settings.defaults, device: StandaloneController.device)
        controller.contextLayouts = LayoutStore.contextLayouts(in: settings.defaults, device: StandaloneController.device)
        controller.pinned = LayoutStore.pinned(in: settings.defaults, device: StandaloneController.device)
        controller.screenKeys = ScreenKeys.load(from: settings.defaults, device: StandaloneController.device)
        controller.focusSettings = FocusSettings.load(from: settings.defaults, device: StandaloneController.device)
        controller.specialActions = SpecialActions.load(from: settings.defaults, device: StandaloneController.device)
        controller.appPairs = DevicePairs.loadApps(from: settings.defaults, device: StandaloneController.device) { SpecialPair(text: $0.text)?.isValid == true }
        controller.capApps = settings.appCaps(of: .spaceMouseEnterprise)
        controller.setBridgeAxes(settings.bridgeAxes, speed: settings.capSpeed(of: .spaceMouseEnterprise, app: ModuleCatalog.solidCraftApp))
        controller.start()
        if let stream {
            stream.hub.claimedDevice = { [weak self] in self?.claimedDevice ?? "SpaceMouse Enterprise" }
            stream.hub.onChange = { [weak self] in self?.controller?.bridgeClientChanged(); self?.onBridgeChange?() }
            controller.stream = stream.hub
            syncStreamDevices()
            stream.start()
        }
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { _ in
            MainActor.assumeIsolated { controller.refreshSessions() }
        }
        usageTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { controller.refreshUsage() }
        }
    }

    /// This run's controller: known to the added devices from here until `stop`.
    func adopt(_ controller: StandaloneController) {
        self.controller = controller
        onController?(controller)
    }

    /// What own mode runs besides the Enterprise, from the bridge setting at `start` and the recipes in use: SolidCraft's
    /// navigation bridge (a recipe names the SolidCraft provider), and the SpaceMouse Wireless's receiver, which only drives
    /// the bridge (a switched-on device recipe names `tdx-receiver`).
    static func wanted(bridgeAllowed: Bool, registry: RecipeRegistry) -> (bridge: Bool, receiver: Bool) {
        let bridge = bridgeAllowed && BuiltInProvider.solidcraft.isOn(in: registry)
        return (bridge, bridge && DeviceDrivers.receiver.isOn(in: registry))
    }

    /// A recipe was switched: the Enterprise's recipe off ends own mode (the mode controller hands the device back); the
    /// bridge and the receiver follow theirs.
    func followRecipes() {
        if holdsDevice, !isAvailable {
            holdsDevice = false                             // tell once; `stop` follows
            onFailure?("the SpaceMouse Enterprise recipe was switched off")
            return
        }
        syncBridge()
    }

    private func syncBridge() {
        guard let controller else { return }
        let wanted = Self.wanted(bridgeAllowed: bridgeAllowed, registry: registry)
        if wanted.bridge, !bridgeOn {
            bridgeOn = true
            bridgeLinks.socket = stream?.hub
            controller.setBridge(bridgeLinks)
            onBridgeChange?()
        }
        // The older port, for a SolidCraft that does not know the socket: the same lines as ever.
        let port = wanted.bridge && settings.navBridgePort
        if port, navBridge == nil {
            let bridge = NavBridgeServer()
            bridge.log = { NSLog("[OpenOrbital] %@", $0); AppLog.log(.bridge, $0) }
            bridge.onChange = { [weak self] in self?.controller?.bridgeClientChanged(); self?.onBridgeChange?() }
            controller.follow(bridge)
            bridge.start()
            navBridge = bridge
            bridgeLinks.port = bridge
            bridge.claimedDevice = { [weak self] in self?.claimedDevice ?? "SpaceMouse Enterprise" }
            onBridgeChange?()
        } else if !port, navBridge != nil {
            navBridge?.stop(); navBridge = nil
            bridgeLinks.port = nil
            onBridgeChange?()
        }
        if wanted.receiver, wireless == nil {
            let wireless = SpaceMouseWirelessController(recipe: registry.devices(driver: DeviceDrivers.receiver.name).first)
            wireless.onProblem = { [weak self] in self?.onNotice?() }
            wireless.apply(settings)
            wireless.navBridge = bridgeLinks
            wireless.onCap = { [weak controller] in controller?.capMoved($0, from: .spaceMouseWireless) }
            wireless.bridgeWanted = { [weak controller] in controller?.solidCraftHasCap ?? false }
            wireless.macLocked = macLocked
            wireless.onBattery = { [weak self] in self?.onWirelessBattery?($0) }
            wireless.onPresence = { [weak self] in self?.syncStreamDevices() }
            wireless.debug = controller.debug
            wireless.start()
            self.wireless = wireless
        } else if !wanted.receiver, wireless != nil {
            wireless?.stop(); wireless = nil              // releases the receiver
            syncStreamDevices()
            onNotice?()
        }
        if !wanted.bridge, bridgeOn {
            bridgeOn = false
            bridgeLinks.socket = nil
            controller.setBridge(nil)
            onBridgeChange?()
        }
    }

    /// The motion stream's own devices (version 2's `devices`): the Enterprise, and the SpaceMouse Wireless while its receiver is
    /// there. The receiver says nothing about whether the SpaceMouse itself is switched on.
    private func syncStreamDevices() {
        stream?.hub.ownDevices = [.spaceMouseEnterprise] + (wireless?.isPresent == true ? [.spaceMouseWireless] : [])
    }

    /// The device SolidCraft must not read itself; the receiver too while it is there, so it doesn't also read the SpaceMouse
    /// Wireless.
    private var claimedDevice: String { wireless?.isPresent == true ? "3Dconnexion" : "SpaceMouse Enterprise" }

    static var offMessage: String { tr("error.mode.recipeOff", "the SpaceMouse Enterprise recipe is switched off") }

    public func stop() {
        generation += 1                                   // a `start` still waiting for the device gives up
        holdsDevice = false
        bridgeAllowed = false
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
        registryObserver = nil
        usageTimer?.invalidate(); usageTimer = nil
        sessionTimer?.invalidate(); sessionTimer = nil
        apps?.stop(); apps = nil
        stream?.stop()
        stream?.hub.onChange = nil
        controller?.stream = nil
        let hadNotice = notice != nil
        wireless?.stop(); wireless = nil
        holdNotice = nil
        if hadNotice { onNotice?() }
        navBridge?.stop(); navBridge = nil
        bridgeOn = false; bridgeLinks.socket = nil; bridgeLinks.port = nil
        onLEDOutput?(nil)
        // The device's callback holds the controller: clear it, so the controller goes with this run.
        device?.device.onReport = nil
        device?.device.onRemoved = nil
        controller?.stop()          // closes the device (and releases it when it was held exclusively)
        let ran = controller != nil
        controller = nil
        device = nil
        // Last, with the device and the bridge's port let go: the added devices go on without own mode.
        if ran { onController?(nil) }
    }

    /// The language changed: the keys' texts are made again and the screen is drawn once more.
    public func languageChanged() {
        controller?.languageChanged()
        if controller != nil { stream?.hub.refresh() }     // the devices' names in version 2's hello
    }

    /// Settings changed while running.
    public func applySettings() {
        controller?.setScrollInverted(settings.scrollInverted)
        controller?.setShowSessions(settings.showSessions)
        controller?.layouts = LayoutStore.layouts(in: settings.defaults, device: StandaloneController.device)
        controller?.contextLayouts = LayoutStore.contextLayouts(in: settings.defaults, device: StandaloneController.device)
        controller?.pinned = LayoutStore.pinned(in: settings.defaults, device: StandaloneController.device)
        controller?.screenKeys = ScreenKeys.load(from: settings.defaults, device: StandaloneController.device)
        controller?.focusSettings = FocusSettings.load(from: settings.defaults, device: StandaloneController.device)
        controller?.specialActions = SpecialActions.load(from: settings.defaults, device: StandaloneController.device)
        controller?.appPairs = DevicePairs.loadApps(from: settings.defaults, device: StandaloneController.device) { SpecialPair(text: $0.text)?.isValid == true }
        controller?.capApps = settings.appCaps(of: .spaceMouseEnterprise)
        controller?.setBridgeAxes(settings.bridgeAxes, speed: settings.capSpeed(of: .spaceMouseEnterprise, app: ModuleCatalog.solidCraftApp))
        wireless?.apply(settings)
        syncBridge()                                        // the older port's switch
        if controller != nil { stream?.hub.refresh() }
        controller?.setUsageWindow(settings.usageWindow)
    }
}
