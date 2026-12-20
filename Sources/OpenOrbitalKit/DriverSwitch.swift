import Foundation

/// A core device driver runs only while a switched-on device recipe names it (docs/history/DESIGN-device-recipe.md, step 8),
/// as a core provider runs only while an app recipe names it (stage A4). The LED controller and the CadMouse controller
/// run through one; own mode checks `DeviceDrivers.Driver.isOn(in:)` itself.
///
/// Whatever `begin` and the registry start is stopped on the opposite switch, and by `end` (every exit path calls it):
/// `end` also stops listening to the registry.
@MainActor
public final class DriverSwitch {
    public let driver: DeviceDrivers.Driver
    private let registry: RecipeRegistry
    private let startDriver: () -> Bool
    private let stopDriver: () -> Void
    private var observer: NSObjectProtocol?
    private var begun = false
    private var retryTimer: Timer?
    /// The driver runs now (started by this switch and not stopped since).
    public private(set) var isRunning = false
    /// A further condition, for a driver that needs its device to be there (the CadMouse is connected). Setting it
    /// (even to the same value) tries a failed start again, as a device change did before A2.
    public var condition = true { didSet { sync() } }
    /// While the driver should run but its start failed (the CadMouse's event tap without Accessibility permission),
    /// the switch tries again this often, so the driver starts once the permission appears. Nil: only on `retry()`.
    public var retryInterval: TimeInterval?

    /// `start` returns false when the driver could not start; the switch then counts it as not running.
    public init(_ driver: DeviceDrivers.Driver, registry: RecipeRegistry = .shared,
                start: @escaping () -> Bool, stop: @escaping () -> Void) {
        self.driver = driver; self.registry = registry; startDriver = start; stopDriver = stop
    }

    /// For a driver whose start cannot fail.
    public convenience init(_ driver: DeviceDrivers.Driver, registry: RecipeRegistry = .shared,
                            start: @escaping () -> Void, stop: @escaping () -> Void) {
        self.init(driver, registry: registry, start: { start(); return true }, stop: stop)
    }

    /// The driver should run (its recipe is on, the switch has begun, the condition holds) but does not: its start failed.
    public var isWaitingToStart: Bool { wanted && !isRunning }

    /// Tries a failed start again now.
    public func retry() { sync() }

    /// Starts following the registry: the driver runs while its recipe is on (and `condition` holds).
    public func begin() {
        guard !begun else { return }
        begun = true
        observer = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: nil) { [weak self] _ in
            if Thread.isMainThread { MainActor.assumeIsolated { self?.sync() } }
            else { DispatchQueue.main.async { MainActor.assumeIsolated { self?.sync() } } }
        }
        sync()
    }

    /// Stops the driver if it runs and stops following the registry.
    public func end() {
        begun = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        sync()
    }

    private var wanted: Bool { begun && condition && driver.isOn(in: registry) }

    private func sync() {
        let wanted = wanted
        if wanted, !isRunning { isRunning = startDriver() }
        else if !wanted, isRunning { isRunning = false; stopDriver() }
        scheduleRetry()
    }

    private func scheduleRetry() {
        guard isWaitingToStart, let retryInterval else { retryTimer?.invalidate(); retryTimer = nil; return }
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: retryInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }
}

public extension DeviceDrivers.Driver {
    /// True while a switched-on device recipe names this driver.
    func isOn(in registry: RecipeRegistry = .shared) -> Bool { !registry.devices(driver: name).isEmpty }
}

public extension DeviceDrivers.Driver {
    /// The menu-bar menu shows a driver's items (the CadMouse's scrolling choices) only while its device is connected and
    /// its recipe is on (A2 review, F4).
    func showsMenuItems(connected: Bool, registry: RecipeRegistry = .shared) -> Bool { connected && isOn(in: registry) }
}
