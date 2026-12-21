import AppKit
import OpenOrbitalCore

// The devices of added recipes, for as long as the app runs (docs/history/DESIGN-device-recipe.md, "Stage D, part 2"). They need
// neither the Enterprise nor own mode: while own mode runs its controller gets their keys and cap; otherwise a controller
// without a screen does, made when the first of them is there and gone with the last. Nothing here changes what own mode,
// the hand-back or 3DxWare do: these devices are only listened to, shared.

/// Runs the keys and the cap of added devices while own mode doesn't run.
@MainActor
struct AloneHost {
    var controller: StandaloneController
    /// SolidCraft's navigation bridge for their cap: opened with the name of the device it claims.
    var openBridge: (_ claims: @escaping () -> String, _ changed: @escaping () -> Void) -> (link: NavBridgeLink, stop: () -> Void)
    var stop: () -> Void

    /// No screen and no keys of its own.
    private final class NoScreen: DirectDevice {
        func write(frame pixels: [UInt16]) -> Bool { true }
        func setBrightness(_ percent: Int) {}
        func close() {}
    }

    private static var askedForAccess = false

    static func controller(hooks: StandaloneController.Hooks, media: MediaPlayer?, settings: AppSettings, registry: RecipeRegistry) -> StandaloneController {
        // Claude's live parts (chats, usage) only feed a screen: none are made, its shortcuts work without them.
        StandaloneController(device: NoScreen(), hooks: hooks, showSessions: false, media: media, settings: settings.defaults, registry: registry,
                             drawsScreen: false)
    }

    static func live(settings: AppSettings, registry: RecipeRegistry) -> AloneHost {
        // Keys send keystrokes: macOS is asked for Accessibility once a run, and only with such a device connected.
        if !KeystrokeSender.isTrusted, !askedForAccess { askedForAccess = true; KeystrokeSender.requestTrust() }
        // Nothing was taken from 3DxWare, so there is nothing to hand back.
        let controller = controller(hooks: .live(handBack: {}), media: AppleMusicPlayer(), settings: settings, registry: registry)
        let apps = AppFollower(controller)
        return AloneHost(controller: controller, openBridge: { claims, changed in
            let bridge = NavBridgeServer()
            bridge.log = { NSLog("[OpenOrbital] %@", $0); AppLog.log(.bridge, $0) }
            bridge.claimedDevice = claims
            bridge.onChange = changed
            controller.follow(bridge)
            bridge.start()
            return (bridge, { bridge.onChange = nil; bridge.stop() })
        }, stop: { apps.stop() })
    }
}

@MainActor
public final class AddedDevicesController {
    private let settings: AppSettings
    private let registry: RecipeRegistry
    let driver: AddedDeviceDriver
    private let makeAlone: () -> AloneHost
    private(set) var alone: AloneHost?
    private var bridge: (link: NavBridgeLink, stop: () -> Void)?
    private weak var own: StandaloneController?
    private var running = false, asleep = false
    private var observer: NSObjectProtocol?
    private var otherObservers: [(NotificationCenter, NSObjectProtocol)] = []

    /// What became of each added device recipe, by settings key.
    public var states: [String: AddedDeviceState] { driver.states }
    public var onStatesChanged: (() -> Void)?
    /// An added device reported its battery level (settings key, percent).
    public var onBattery: ((String, Int) -> Void)? { get { driver.onBattery } set { driver.onBattery = newValue } }
    /// The bridge of these devices without own mode: "off", "waiting" or "connected".
    public var bridgeState: String { bridge.map { $0.link.hasClient ? "connected" : "waiting" } ?? "off" }
    public var onBridgeChange: (() -> Void)?

    public convenience init(settings: AppSettings, registry: RecipeRegistry = .shared) {
        self.init(settings: settings, registry: registry, inputs: LiveHIDInputs(), alone: { .live(settings: settings, registry: registry) },
                  helperRunning: { LiveDriverHelper.isRunning }, teaching: { LearningSession.isTeaching($0) })
    }

    /// `helperRunning`: whether 3DconnexionHelper runs (3DxWare then reads 3Dconnexion devices; ruling of 2026-12-16).
    init(settings: AppSettings, registry: RecipeRegistry, inputs: HIDInputs, alone: @escaping () -> AloneHost, helperRunning: @escaping () -> Bool = { false },
         teaching: @escaping (DeviceIDs) -> Bool = { _ in false }) {
        self.settings = settings; self.registry = registry; makeAlone = alone
        driver = AddedDeviceDriver(registry: registry, inputs: inputs, settings: settings.defaults)
        driver.helperRunning = helperRunning; driver.teaching = teaching
        driver.log = { NSLog("[OpenOrbital] %@", $0); AppLog.log(.device, $0) }
        driver.onStatesChanged = { [weak self] in self?.syncHost(); self?.onStatesChanged?() }
    }

    /// The Mac is locked: the devices do nothing (they are still read, so no key is left "held").
    public var macLocked = false {
        didSet {
            guard macLocked != oldValue else { return }
            alone?.controller.macLocked = macLocked
            driver.macLockChanged()
        }
    }

    /// The app started: listens from now on.
    public func start() {
        guard !running else { return }
        running = true
        observer = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: nil) { [weak self] _ in
            if Thread.isMainThread { MainActor.assumeIsolated { self?.update() } }
            else { DispatchQueue.main.async { MainActor.assumeIsolated { self?.update() } } }
        }
        // A lesson in "Add a Device…" starts or ends, or 3DconnexionHelper starts or quits: what may be opened changed.
        let again: @Sendable (Notification) -> Void = { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.update() } } }
        otherObservers = [(NotificationCenter.default, NotificationCenter.default.addObserver(forName: LearningSession.didChange, object: nil, queue: nil, using: again))]
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            otherObservers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: nil) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == LiveDriverHelper.bundleID { again(note) }
            }))
        }
        update()
    }

    /// The app quits: every device is let go and nothing runs any more.
    public func end() {
        running = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        for (center, item) in otherObservers { center.removeObserver(item) }
        otherObservers = []
        update()
    }

    /// The Mac goes to sleep: every device is let go until it wakes.
    public func sleep() { asleep = true; update() }
    public func wake() { asleep = false; update() }

    /// Own mode's controller while it runs, nil when it ended (`OwnRoute.onController`).
    public func ownModeChanged(_ controller: StandaloneController?) { own = controller; syncHost() }

    /// The settings changed.
    public func applySettings() {
        if let controller = alone?.controller { configure(controller) }
        update()
    }

    private func update() {
        if running, !asleep { driver.start() } else { driver.stop() }
        syncHost()
    }

    private func configure(_ controller: StandaloneController) {
        controller.setScrollInverted(settings.scrollInverted)
    }

    /// Who gets the keys and the cap: own mode's controller, else one without a screen while a device is listened to.
    private func syncHost() {
        if own != nil || driver.listening.isEmpty {
            stopBridge()
            driver.host = own
            if let alone {
                self.alone = nil
                alone.stop()
                alone.controller.stop()
            }
            return
        }
        if alone == nil {
            let made = makeAlone()
            alone = made
            configure(made.controller)
            made.controller.macLocked = macLocked
            made.controller.start()
        }
        driver.host = alone?.controller
        syncBridge()
    }

    /// The bridge runs for a device with a cap, while the bridge setting, its port and SolidCraft's recipe are on. (The stream's
    /// socket needs own mode, so without it the port is the only way to SolidCraft.)
    ///
    /// SolidCraft must never get one movement twice: through this bridge and from its own 3D mouse reader. Its reader
    /// leaves alone the devices whose USB product or manufacturer contains the name in the bridge's hello, and that hello is sent
    /// once per connection. So the claim is fixed when the bridge opens, and only the cap of the devices it names goes
    /// through the bridge (`ClaimedBridge`); another device's cap is left to SolidCraft's own reader. A device is claimed only when
    /// its own product name goes into the hello unchanged (not empty, plain, at most 60 characters): a changed name would
    /// match nothing, and SolidCraft would read the device itself as well. When the claimed devices are gone, the bridge
    /// opens again with a new claim. 3DxWare's devices are left alone while it runs (`AddedDeviceDriver.helperRunning`).
    private func syncBridge() {
        let claimable = claimable
        let wanted = settings.navBridge && settings.navBridgePort && BuiltInProvider.solidcraft.isOn(in: registry) && !claimable.isEmpty
        if let claim {
            let keys = claimedKeys(claim.name)
            if !claimable.contains(where: { $0.name == claim.name }) { stopBridge() } else { self.claim?.keys = keys }
        }
        guard wanted, let alone else { stopBridge(); return }
        guard bridge == nil, let first = claimable.first else { return }
        claim = (first.name, claimedKeys(first.name))
        let opened = alone.openBridge({ [weak self] in self?.claim?.name ?? "" }, { [weak self] in self?.onBridgeChange?() })
        bridge = opened
        let controller = alone.controller
        alone.controller.setBridge(ClaimedBridge(opened.link) { [weak self, weak controller] in
            guard let source = controller?.capSource else { return true }                    // keys and views: never twice
            return self?.claim?.keys.contains(source.device) == true
        })
        onBridgeChange?()
    }

    private func stopBridge() {
        guard let bridge else { return }
        self.bridge = nil; claim = nil
        alone?.controller.setBridge(nil)
        bridge.stop()
        onBridgeChange?()
    }

    /// The name in the bridge's hello, and the settings keys of the devices it names, while the bridge runs.
    private var claim: (name: String, keys: Set<String>)?

    /// The devices with a cap whose name can be claimed, in the order they are listened to.
    private var claimable: [(name: String, key: String)] {
        zip(driver.listening, driver.listeningProducts).filter { $0.0.has.cap != nil }.compactMap { recipe, product in
            let name = Self.plain(product)
            return !name.isEmpty && name == product ? (name, recipe.settingsKey) : nil
        }
    }

    /// The devices SolidCraft leaves alone under this name: it looks for the name inside theirs, ignoring case. All of them go
    /// through the bridge, also one whose own name could not be claimed: else its cap would go nowhere.
    private func claimedKeys(_ name: String) -> Set<String> {
        Set(zip(driver.listening, driver.listeningProducts).filter { $0.0.has.cap != nil && $0.1.lowercased().contains(name.lowercased()) }.map(\.0.settingsKey))
    }

    /// What the bridge tells SolidCraft not to read itself; "" while no bridge runs.
    var claimedName: String { claim?.name ?? "" }

    /// The name comes from the device and goes into a line of JSON: only plain letters, digits, spaces and "-_." stay.
    static func plain(_ name: String) -> String {
        let plain = name.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || " -_.".unicodeScalars.contains($0)) }
        return String(String.UnicodeScalarView(plain).prefix(60))
    }
}

/// The bridge of added devices: lines pass only while `passes` says so (the cap of a device the hello claimed).
@MainActor
final class ClaimedBridge: NavBridgeLink {
    let inner: NavBridgeLink
    private let passes: () -> Bool
    init(_ inner: NavBridgeLink, passes: @escaping () -> Bool) { self.inner = inner; self.passes = passes }
    var hasClient: Bool { inner.hasClient }
    func send(_ lines: [String]) { if passes() { inner.send(lines) } }
}
