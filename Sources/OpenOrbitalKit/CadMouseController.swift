import AppKit
import IOKit.hid

/// Makes the CadMouse Pro Wireless scroll smoothly and gives its extra buttons actions.
///
/// One active event tap sees scroll and extra-button events. Events whose sender (undocumented `CGEvent` field 87) is
/// not the CadMouse pass through untouched; so does everything when the tap is disabled or the sender is unknown.
/// CadMouse wheel steps are swallowed and replayed by `ScrollSmoother` as pixel events with trackpad phases.
/// The radial menu button exists only on the CadMouse's vendor HID interface; it is read without seizing, and only
/// works while 3DxWare's helper does not hold the mouse (measured 2026-11-28).
@MainActor
public final class CadMouseController {
    public private(set) var settings: CadMouseSettings
    public private(set) var isRunning = false
    /// True while the radial menu button can be read (3DxWare's helper does not hold the mouse).
    public private(set) var radialAvailable = false
    /// Battery level from the vendor interface (report 23, byte 1; measured 2026-11-28: `17 56 00` = 86 %), when it
    /// can be read (only while 3DxWare's helper does not hold the mouse).
    public private(set) var batteryPercent: Int?
    public var onBattery: ((Int) -> Void)?
    public var log: ((String) -> Void)?

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var smoother = ScrollSmoother()
    private var accelerator = WheelAccelerator()
    /// Native style: how much longer each wheel step gets before acceleration.
    static let nativeGain = 1.5
    private var ticker: FrameTicker?
    private var senders: [UInt64: Bool] = [:]
    private var swallowedButtons: Set<Int> = []
    private var vendor: IOHIDManager?
    private var vendorBuffers: [UnsafeMutablePointer<UInt8>] = []
    private var radialDown = false

    /// The usage page of the CadMouse's vendor interface (radial button, battery).
    nonisolated static let vendorPage = 0xFF00

    /// Marks events this class posts, so its own tap leaves them alone.
    nonisolated static let marker: Int64 = 0x4F4F_4344   // "OOCD"

    public init(settings: CadMouseSettings) {
        self.settings = settings
        applyToSmoother()
    }

    /// The Mac is locked: buttons post no shortcuts and scrolling isn't rewritten (set from the lock notifications).
    public var macLocked = false {
        didSet { if macLocked { flushSmoother() } }
    }

    public func update(_ settings: CadMouseSettings) {
        self.settings = settings
        applyToSmoother()
    }

    private func applyToSmoother() {
        smoother.smoothness = settings.smoothness
        smoother.speed = settings.speed
        smoother.glide = settings.glide
        smoother.momentumLength = settings.momentumLength
        smoother.acceleration = settings.acceleration
        accelerator.acceleration = settings.acceleration
        smoother.reverse = settings.reverse
    }

    // MARK: Start and stop

    /// False when macOS refused the tap (no Accessibility permission).
    @discardableResult
    public func start() -> Bool {
        guard !isRunning else { return true }
        let types: [CGEventType] = [.scrollWheel, .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<CadMouseController>.fromOpaque(context).takeUnretainedValue()
            let keep = MainActor.assumeIsolated { controller.handle(type: type, event: event) }
            return keep ? Unmanaged.passUnretained(event) : nil
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            log?("CadMouse: event tap refused (Accessibility permission missing?)")
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        tapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
        startVendorReader()
        log?("CadMouse: started (radial button \(radialAvailable ? "available" : "held by 3Dconnexion's helper"))")
        return true
    }

    public func stop() {
        guard isRunning else { return }
        flushSmoother()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil; tapSource = nil
        stopVendorReader()
        isRunning = false
        log?("CadMouse: stopped")
    }

    /// Try the radial button again (call after 3DxWare's helper was quit or started).
    public func retryRadialButton() {
        guard isRunning else { return }
        stopVendorReader()
        startVendorReader()
    }

    // MARK: Events

    /// Returns false to swallow the event.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.marker, isFromCadMouse(event) else { return true }
        // Mac locked: no shortcuts and no synthetic scrolling; the CadMouse is a plain mouse for the lock screen.
        if macLocked { return true }
        switch type {
        case .scrollWheel: return handleScroll(event)
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged: return handleButton(type: type, event: event)
        default: return true
        }
    }

    private func isFromCadMouse(_ event: CGEvent) -> Bool {
        let sender = UInt64(bitPattern: event.getIntegerValueField(InputProbe.senderField))
        guard sender != 0 else { return false }
        if let known = senders[sender] { return known }
        let isCadMouse = DeviceIdentity.from(chain: DeviceRegistry.propertyChain(registryID: sender))?.kind == .cadMouseProWireless
        senders[sender] = isCadMouse
        return isCadMouse
    }

    private func handleScroll(_ event: CGEvent) -> Bool {
        guard settings.smoothScrolling,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
              !frontAppIsExcluded else { return true }
        let lines = Int(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        let pixels = Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
        guard lines != 0 || pixels != 0 else { return true }
        let now = CACurrentMediaTime()
        if settings.style == .native { return scaleNative(event, lines: lines, pixels: pixels, now: now) }
        let frames = smoother.wheel(lines: lines, pixels: pixels, now: now)
        log?(String(format: "scroll in  %.3f  lines %d  px %d  → now %@", now.truncatingRemainder(dividingBy: 1000), lines, pixels,
                    frames.map { "\($0.pixels)" }.joined(separator: " ")))
        post(frames)
        startFrameTimer()
        return false
    }

    /// Native style: the event goes on as a plain wheel step (so the app animates it, as for a Logitech MX), only
    /// longer and accelerated. Returns true: the changed event passes.
    private func scaleNative(_ event: CGEvent, lines: Int, pixels: Int, now: CFTimeInterval) -> Bool {
        let base = max(Double(abs(pixels)), Double(max(abs(lines), 1)) * 8)
        let factor = accelerator.factor(distance: base * 2, now: now) * Self.nativeGain
            * min(max(settings.speed, 0.25), 4) * (settings.reverse ? -1 : 1)
        let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) * factor
        let point = Double(pixels) * factor
        var newLines = Int(fixed.rounded())
        if newLines == 0 { newLines = (fixed != 0 ? fixed : Double(lines) * factor) < 0 ? -1 : 1 }   // never drop a step
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: fixed)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(point.rounded()))
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(newLines))
        log?(String(format: "scroll native %.3f  lines %d→%d  px %d→%.0f  ×%.2f", now.truncatingRemainder(dividingBy: 1000),
                    lines, newLines, pixels, point, factor))
        return true
    }

    private var frontAppIsExcluded: Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return settings.excludedApps.contains(id)
    }

    private func handleButton(type: CGEventType, event: CGEvent) -> Bool {
        let number = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        guard let button = CadMouseButton(eventButton: number) else { return true }
        let action = settings.action(for: button)
        switch type {
        case .otherMouseDown:
            guard action != .passThrough else { return true }
            swallowedButtons.insert(number)
            perform(action)
            return false
        default:   // up and drag: swallow only what we swallowed on the way down
            if type == .otherMouseUp { return swallowedButtons.remove(number) == nil }
            return !swallowedButtons.contains(number)
        }
    }

    private func perform(_ action: ButtonAction) {
        guard case .shortcut(let shortcut) = action,
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false) else { return }
        // Posted to the system (not one app), so Mission Control and space switching work too.
        for event in [down, up] {
            event.flags = shortcut.eventFlags
            event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            event.post(tap: .cgSessionEventTap)
        }
    }

    // MARK: Smooth scrolling output

    /// Frames follow the display's refresh (like Mac Mouse Fix), so every refresh gets exactly one step: a plain timer
    /// drifts against the screen and makes some refreshes miss a step or get two, which feels like sticking.
    private func startFrameTimer() {
        guard ticker == nil else { return }
        ticker = FrameTicker { [weak self] time in self?.frame(at: time) }
    }

    private func frame(at time: CFTimeInterval) {
        let now = time
        let frames = smoother.tick(now: now)
        if !frames.isEmpty, log != nil {
            log?(String(format: "scroll out %.3f  ", now.truncatingRemainder(dividingBy: 1000)) +
                 frames.map { "\($0.pixels)\($0.phase == .ended ? " end" : "")\($0.momentum != .none ? " m\($0.momentum.rawValue)" : "")" }.joined(separator: " "))
        }
        post(frames)
        if !smoother.isActive { ticker?.stop(); ticker = nil }
    }

    private func flushSmoother() {
        ticker?.stop(); ticker = nil
        smoother = ScrollSmoother()
        applyToSmoother()
    }

    private func post(_ frames: [ScrollFrame]) {
        for frame in frames {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                      wheel1: Int32(frame.pixels), wheel2: 0, wheel3: 0) else { continue }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: frame.phase.rawValue)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: frame.momentum.rawValue)
            event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            if let location = CGEvent(source: nil)?.location { event.location = location }
            event.post(tap: .cgSessionEventTap)
        }
    }

    // MARK: Radial menu button (vendor HID interface)

    private func startVendorReader() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let mouse = DeviceDrivers.cadMouse.device              // its vendor interface (page 0xFF00) carries the radial button
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: mouse.vendorID, kIOHIDProductIDKey: mouse.productID,
                                                kIOHIDPrimaryUsagePageKey: Self.vendorPage] as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))   // never seized
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        guard result == kIOReturnSuccess, !devices.isEmpty else {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            radialAvailable = false
            return
        }
        vendor = manager
        radialAvailable = true
        let context = Unmanaged.passUnretained(self).toOpaque()
        for device in devices {
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 16)
            vendorBuffers.append(buffer)
            IOHIDDeviceRegisterInputReportCallback(device, buffer, 16, { context, _, _, _, reportID, report, length in
                guard let context, length >= 2 else { return }
                let controller = Unmanaged<CadMouseController>.fromOpaque(context).takeUnretainedValue()
                let byte = report[1]
                switch reportID {
                case 3: MainActor.assumeIsolated { controller.radial(pressed: byte & 0x20 != 0) }
                case 23: MainActor.assumeIsolated { controller.battery(Int(byte)) }
                default: break
                }
            }, context)
        }
    }

    private func stopVendorReader() {
        if let vendor {
            IOHIDManagerUnscheduleFromRunLoop(vendor, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(vendor, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        vendor = nil
        vendorBuffers.forEach { $0.deallocate() }
        vendorBuffers = []
        radialAvailable = false
    }

    private func battery(_ value: Int) {
        guard (0...100).contains(value), value != batteryPercent else { return }
        batteryPercent = value
        onBattery?(value)
    }

    private func radial(pressed: Bool) {
        defer { radialDown = pressed }
        guard pressed, !radialDown else { return }
        perform(settings.action(for: .radial))
    }
}


/// Calls back once per display refresh on the main thread, with the time the frame will be shown.
/// macOS 14+: the screen's display link. macOS 13: a 120 Hz timer.
@MainActor
final class FrameTicker: NSObject {
    private let callback: (CFTimeInterval) -> Void
    private var link: AnyObject?
    private var timer: Timer?

    init(_ callback: @escaping (CFTimeInterval) -> Void) {
        self.callback = callback
        super.init()
        if #available(macOS 14.0, *), let screen = NSScreen.main {
            let link = screen.displayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.callback(CACurrentMediaTime()) }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    @available(macOS 14.0, *)
    @objc private func step(_ link: CADisplayLink) { callback(link.targetTimestamp) }

    func stop() {
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
        timer?.invalidate(); timer = nil
    }
}
