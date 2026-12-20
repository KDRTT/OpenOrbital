import Foundation
import OpenOrbitalCore
import TDxNavlib

/// What the route drives while it holds the Navlib side: `HelperController`, or a fake in tests.
@MainActor
protocol OfficialController: AnyObject {
    var isLocked: Bool { get }
    var macLocked: Bool { get set }
    var onLockChanged: ((Bool) -> Void)? { get set }
    func start()
    func stop()
    func setLocked(_ locked: Bool)
    func toggleLockFromDevice()
}

extension HelperController: OfficialController {}

/// The 3DxWare route: Navlib session while Claude is in front (tiles, icons, Lock, live usage tile). It is part of the
/// Claude provider: with the Claude recipe off it holds nothing and waits until the recipe is on again. It also holds
/// nothing while the SpaceMouse Enterprise's recipe is off (A2 review, F3): "Off: Open Orbital leaves this device alone"
/// holds in both modes.
@MainActor
public final class OfficialRoute: Route {
    private let settings: AppSettings
    private var controller: OfficialController?
    /// Makes the controller (tests pass a fake that opens no Navlib session).
    var makeController: ((OfficialRoute) -> OfficialController)?
    /// Whether 3DxWare's Navlib framework is there (tests pass true).
    var navlibAvailable: () -> Bool = { TDxNavlibSession.isAvailable() }
    private var statusLine: CombinedUsageSource?
    public var onFailure: ((String) -> Void)?
    public var onHandBackRequest: (() -> Void)?
    public var onLockChanged: ((Bool) -> Void)?
    public var isLocked: Bool { controller?.isLocked ?? false }
    public func toggleLock() { controller?.toggleLockFromDevice() }
    /// The Mac is locked: no command reaches an app (also applied to a controller that starts later).
    public var macLocked = false { didSet { controller?.macLocked = macLocked } }

    private let registry: RecipeRegistry
    private var registryObserver: NSObjectProtocol?
    private var running = false

    public init(settings: AppSettings, registry: RecipeRegistry = .shared) { self.settings = settings; self.registry = registry }

    public func start() async throws {
        guard navlibAvailable() else {
            throw RouteError(tr("error.mode.driverMissing", "3DxWare driver not found. Install it from 3dconnexion.com and restart the Mac."))
        }
        running = true
        registryObserver = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncClaude() }
        }
        syncClaude()
    }

    /// The Navlib side runs while the route runs, the Claude recipe is on and the Enterprise's recipe is on.
    static func wanted(running: Bool, registry: RecipeRegistry) -> Bool {
        running && BuiltInProvider.claude.isOn(in: registry) && DeviceDrivers.enterprise.isOn(in: registry)
    }

    private func syncClaude() {
        let wanted = Self.wanted(running: running, registry: registry)
        if wanted, controller == nil { startController() } else if !wanted, controller != nil { stopController() }
    }

    private func startController() {
        if let makeController {
            let controller = makeController(self)
            self.controller = controller
            controller.onLockChanged = { [weak self] locked in self?.onLockChanged?(locked) }
            controller.macLocked = macLocked
            controller.start()
            return
        }
        let combined = CombinedUsageSource(app: ClaudeAppUsageSource(window: settings.usageWindow),
                                           statusLine: StatusLineUsageSource(window: settings.usageWindow))
        self.statusLine = combined
        var source: UsageSource = combined
        #if DEBUG
        if ProcessInfo.processInfo.environment["CSM_FAKE_USAGE"] == "1" { source = FakeUsageSource() }   // developer only
        #endif
        let controller = HelperController(usage: source)
        self.controller = controller
        controller.onLockChanged = { [weak self] locked in self?.onLockChanged?(locked) }
        controller.macLocked = macLocked
        controller.start()
    }

    private func stopController() {
        // The lock first, so nothing is left holding the display on the Claude keys; then the session closes.
        if controller?.isLocked == true { controller?.setLocked(false) }
        controller?.stop()             // closes the Navlib session (NlClose): the device goes back to 3DxWare
        controller = nil
        statusLine = nil
        onLockChanged?(false)
    }

    public func stop() {
        running = false
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
        registryObserver = nil
        stopController()
    }

    /// Settings changed while running.
    public func applySettings() { statusLine?.window = settings.usageWindow }
}
