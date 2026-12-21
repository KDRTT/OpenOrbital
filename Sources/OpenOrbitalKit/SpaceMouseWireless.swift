import AppKit
import IOKit.hid
import OpenOrbitalCore

/// What the SpaceMouse Wireless does with its events (its recipe's reader makes them from the reports). Pure: events and
/// clock in, bridge lines or a keystroke out.
public struct WirelessCapDriver: Sendable {
    public enum Output: Equatable, Sendable {
        case lines([String])
        case shortcut(KeyShortcut)
    }

    public var mapper = CapBridgeMapper()
    public var settings = SpaceMouseWirelessSettings()
    private var motion = CapMotion()
    /// The cap as the last reports left it.
    var cap: CapMotion { motion }

    public init() {}

    public mutating func setAxes(_ axes: BridgeAxes, speed: Double) { mapper.axes = axes; mapper.speed = speed }

    /// The events of one report. `bridgeActive`: SolidCraft is connected to the bridge. Without it the cap and the view
    /// buttons do nothing.
    public mutating func handle(_ events: [InputReportReader.Event], bridgeActive: Bool, now: TimeInterval) -> Output? {
        var pressed: Set<String> = []
        for event in events {
            switch event {
            case .axes(let values):
                motion.apply(values)
                guard bridgeActive else { mapper.reset(); return nil }
                let lines = mapper.lines(x: motion.x, y: motion.y, z: motion.z, pitch: motion.pitch, roll: motion.roll, yaw: motion.yaw, now: now)
                return lines.isEmpty ? nil : .lines(lines)
            case .keyDown(let key): pressed.insert(key)
            case .keyUp, .battery: break
            }
        }
        // One press, one action; the left button wins if both go down in the same report.
        guard let button = WirelessButton.allCases.first(where: { pressed.contains($0.rawValue) }) else { return nil }
        switch settings.action(for: button) {
        case .view(let name): return bridgeActive ? .lines([CapBridgeMapper.viewLine(name)]) : nil
        case .action(.shortcut(let shortcut)): return .shortcut(shortcut)
        case .action: return nil
        }
    }

    /// The Mac locked or the route stopped: forget motion in progress (the reader forgets the held buttons).
    public mutating func reset() { mapper.reset(); motion = CapMotion() }
}

/// Reads the SpaceMouse Wireless through its receiver and drives SolidCraft's navigation bridge with it (own screen
/// mode with the navigation bridge on, as the Enterprise). The receiver's six-axis channel is seized while this runs:
/// otherwise macOS turns the cap into pointer movement in every app. `stop` releases it, and SolidCraft leaves it alone
/// because the bridge's hello claims it.
@MainActor
public final class SpaceMouseWirelessController {
    var navBridge: NavBridgeLink?
    /// Sends a button's keystroke to the app in front.
    var send: (KeyShortcut) -> Void = { shortcut in
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier { _ = KeystrokeSender.send(shortcut, to: pid) }
    }
    /// True while SolidCraft has the cap (task A6): the Wireless's cap and view buttons reach the bridge only then.
    public var bridgeWanted: () -> Bool = { true }
    public var onBattery: ((Int) -> Void)?
    /// The cap moved while SolidCraft does not have it: for the motion stream's apps.
    var onCap: ((CapMotion) -> Void)?
    /// The Mac is locked: nothing goes through.
    public var macLocked = false { didSet { if macLocked { forget() } } }
    public var debug: ((String) -> Void)?
    public private(set) var isPresent = false { didSet { if isPresent != oldValue { onPresence?() } } }
    /// The receiver came or went (the motion stream lists the devices whose cap it can send).
    var onPresence: (() -> Void)?
    /// Why the receiver does not work while own mode runs, in plain words (the menu and the settings show it); nil when it
    /// works or is not plugged in.
    public private(set) var problem: String? { didSet { if problem != oldValue { onProblem?() } } }
    var onProblem: (() -> Void)?

    private var driver = WirelessCapDriver()
    /// Reads the receiver's reports as the SpaceMouse Wireless's recipe describes them.
    private var reader: InputReportReader?
    private var manager: IOHIDManager?
    private var buffers: [UnsafeMutablePointer<UInt8>] = []

    private let recipe: DeviceRecipe?
    /// The receiver's HID interfaces, read from the IORegistry (tests give made-up ones).
    var interfaces: () -> [HIDInterface] = {
        let receiver = DeviceDrivers.receiver.device
        return HIDInterfaceReader.interfaces(vendorID: receiver.vendorID, productID: receiver.productID)
    }
    /// The receiver's USB device is plugged in (its HID interfaces may still be missing).
    var usbPresent: () -> Bool = {
        let receiver = DeviceDrivers.receiver.device
        return USBDevices.isPresent(vendorID: receiver.vendorID, productID: receiver.productID)
    }
    private var checkLogged = false
    /// The look again a moment after the receiver went (it may come back without its interface).
    private var recheck: DispatchWorkItem?

    public init(recipe: DeviceRecipe?) { self.recipe = recipe; reader = recipe.flatMap { try? InputReportReader($0) } }

    /// Stops (and so releases the receiver) when the controller goes without `stop`: the IOKit callbacks hold no reference.
    isolated deinit { stop() }

    /// What the check finds on the interface this controller seizes (the receiver's page 0xFF00) that it must never hold:
    /// a keyboard, keypad, mouse, pointer, wheel or touch surface (release review S8). The receiver's other interfaces (it
    /// also serves mice) are not seized and do not count. Nil when nothing such is found.
    static let seizeRefusals: Set<DeviceInterfaceCheck.Refusal> = [.keyboard, .keypad, .keyboardPage, .mouse, .pointer, .wheel, .digitizer]
    static func seizeRefusal(_ interfaces: [HIDInterface], recipe: DeviceRecipe?) -> DeviceInterfaceCheck.Refusal? {
        guard let recipe else { return nil }
        let page = DeviceDrivers.receiver.device.usagePage ?? 0xFF00
        for interface in interfaces where interface.primaryUsagePage == page {
            let verdict = DeviceInterfaceCheck.check(descriptor: interface.descriptor, primaryUsagePage: interface.primaryUsagePage,
                                                     primaryUsage: interface.primaryUsage, vendorID: interface.vendorID, recipe: recipe)
            if let refusal = verdict.refusal, seizeRefusals.contains(refusal) { return refusal }
        }
        return nil
    }

    /// The receiver is plugged in but its page-0xFF00 interface is missing (seen 2026-12-20: an empty interface 0 after the
    /// Mac woke up); a new plug-in brings it back.
    static func isNotReady(_ interfaces: [HIDInterface], usbPresent: Bool) -> Bool {
        let page = DeviceDrivers.receiver.device.usagePage ?? 0xFF00
        return (usbPresent || !interfaces.isEmpty) && !interfaces.contains { $0.primaryUsagePage == page }
    }

    static var notReadyText: String {
        tr("error.wireless.notReady", "The SpaceMouse Wireless's receiver is not ready: unplug it and plug it in again.")
    }
    static var notHeldText: String {
        tr("error.wireless.notHeld", "The SpaceMouse Wireless's receiver could not be held: its cap also moves the pointer.")
    }
    static func refusedText(_ refusal: DeviceInterfaceCheck.Refusal) -> String {
        tr("error.wireless.refused", "The SpaceMouse Wireless's receiver was left alone: it also reads as a {kind}.", ["kind": refusal.code])
    }

    /// The interface this controller would seize, as it is, and what the check says: one line each, logged once per run
    /// (the first run on a real receiver shows its descriptor; release fix review F5). Returns the lines.
    @discardableResult
    func logSeizedInterface(_ found: [HIDInterface]) -> [String] {
        guard !seizeLogged else { return [] }
        seizeLogged = true
        let page = DeviceDrivers.receiver.device.usagePage ?? 0xFF00
        let candidates = found.filter { $0.primaryUsagePage == page }
        var lines: [String] = []
        if candidates.isEmpty {
            lines = [String(format: "receiver: no interface on page 0x%04X (%d other HID interfaces, USB device %@)", page, found.count,
                            usbPresent() ? "present" : "absent")]
        }
        for interface in candidates {
            let hex = interface.descriptor.map { String(format: "%02X", $0) }.joined()
            let verdict = Self.seizeRefusal([interface], recipe: recipe).map { "refused (\($0.code)): not seized" } ?? "allowed: seized"
            lines.append(String(format: "receiver page 0x%04X usage 0x%X, descriptor (%d bytes): %@; seize check: %@",
                                interface.primaryUsagePage, interface.primaryUsage, interface.descriptor.count, hex, verdict))
        }
        for line in lines { NSLog("[OpenOrbital] %@", line) }
        return lines
    }
    private var seizeLogged = false

    /// Looks at the receiver again: refused, not ready, or fine. True when it may be (or stay) seized.
    @discardableResult
    func checkReceiver() -> Bool {
        let found = interfaces()
        logSeizedInterface(found)
        if let refusal = Self.seizeRefusal(found, recipe: recipe) {
            NSLog("[OpenOrbital] SpaceMouse Wireless receiver not seized: its interface is refused (%@)", refusal.code)
            problem = Self.refusedText(refusal)
            return false
        }
        if Self.isNotReady(found, usbPresent: usbPresent()) {
            if problem != Self.notReadyText { NSLog("[OpenOrbital] SpaceMouse Wireless receiver plugged in without its 0xFF00 interface") }
            problem = Self.notReadyText
        } else if problem == Self.notReadyText {
            problem = nil
        }
        return true
    }

    /// Runs the check that an added recipe's device must pass, and only logs its answer (once per run, when the receiver is
    /// there). The receiver's descriptors are not measured yet, and it also serves mice, so the whole-device rule may refuse
    /// it; this driver is core code that opens one exact interface, as before. No added recipe can name it
    /// (`RecipeRegistry`, the clash rule). Returns what it logged.
    @discardableResult
    func logCheck() -> [String] {
        guard !checkLogged, let recipe else { return [] }
        let devices = DeviceInterfaceCheck.physicalDevices(interfaces())
        guard !devices.isEmpty else { return [] }
        checkLogged = true
        let lines = devices.map { "receiver check (logged only): " + DeviceCheckText.line(DeviceInterfaceCheck.checkDevice($0, recipe: recipe)) }
        for line in lines { NSLog("[OpenOrbital] %@", line); AppLog.log(.device, line) }
        return lines
    }

    /// Forgets motion in progress and the held buttons.
    private func forget() { driver.reset(); reader?.reset() }

    public func apply(_ settings: AppSettings) {
        driver.settings = settings.spaceMouseWireless
        driver.setAxes(settings.wirelessBridgeAxes, speed: settings.capSpeed(of: .spaceMouseWireless, app: ModuleCatalog.solidCraftApp))
    }

    public func start() {
        guard manager == nil else { return }
        checkLogged = false
        seizeLogged = false
        logCheck()
        problem = nil
        guard checkReceiver() else { return }              // never seized
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let receiver = DeviceDrivers.receiver.device          // the receiver's six-axis channel, vendor page 0xFF00
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: receiver.vendorID, kIOHIDProductIDKey: receiver.productID,
                                                kIOHIDPrimaryUsagePageKey: receiver.usagePage ?? 0xFF00] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let controller = Unmanaged<SpaceMouseWirelessController>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { controller.attach(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, _ in
            guard let context else { return }
            let controller = Unmanaged<SpaceMouseWirelessController>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { controller.receiverGone() }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        // Seized (exclusive): the cap then moves no pointer, only what this controller sends. Released in `stop`.
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        self.manager = manager
        if result != kIOReturnSuccess {
            NSLog("[OpenOrbital] SpaceMouse Wireless receiver: seize failed (%08x)", result)
            problem = Self.notHeldText
        }
    }

    private func receiverGone() {
        isPresent = false
        forget()
        debug?("wireless: receiver gone")
        // Unplugged, or re-enumerated without its interface: look again in a moment.
        recheck?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.manager != nil, !self.isPresent else { return }
                if !self.checkReceiver() { self.release() }
            }
        }
        recheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
    }

    public func stop() {
        release()
        problem = nil
    }

    /// Lets go of the receiver (and forgets what it held); the problem, if any, stays to be shown.
    private func release() {
        recheck?.cancel(); recheck = nil
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        }
        manager = nil
        buffers.forEach { $0.deallocate() }
        buffers = []
        isPresent = false
        forget()
    }

    private func attach(_ device: IOHIDDevice) {
        // A receiver that comes later is checked as one at the start: a refused one is let go at once.
        guard checkReceiver() else {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.release() } }   // not from inside the manager's callback
            return
        }
        isPresent = true
        debug?("wireless: receiver found")
        logCheck()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 32)
        buffers.append(buffer)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 32, { context, _, _, _, _, report, length in
            guard let context, length > 0 else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            let controller = Unmanaged<SpaceMouseWirelessController>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { controller.received(bytes) }
        }, context)
    }

    func received(_ bytes: [UInt8]) {
        // While the Mac is locked only the battery level is read: the buttons' state stays as the lock left it (forgotten).
        if macLocked {
            var other = reader
            for case .battery(let percent) in other?.read(bytes) ?? [] { onBattery?(percent) }
            return
        }
        guard let events = reader?.read(bytes), !events.isEmpty else { return }
        for case .battery(let percent) in events { onBattery?(percent) }
        let bridgeActive = (navBridge?.hasClient ?? false) && bridgeWanted()
        let output = driver.handle(events, bridgeActive: bridgeActive, now: ProcessInfo.processInfo.systemUptime)
        if !bridgeActive, events.contains(where: { if case .axes = $0 { true } else { false } }) { onCap?(driver.cap) }
        switch output {
        case .lines(let lines): navBridge?.send(lines)
        case .shortcut(let shortcut): send(shortcut)
        case nil: break
        }
    }
}
