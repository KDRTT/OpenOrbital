import AppKit
import OpenOrbitalCore

/// Spike (2026-11-28): watches pointer events and tells which device sent each one, to measure open points 2–4 of
/// `docs/history/PLAN-multi-device.md`. Listen-only: it changes, swallows and posts nothing.
///
/// The sender comes from undocumented `CGEvent` field 87 (the sender's IORegistry entry id), resolved by walking up the
/// IORegistry to the entry that has a vendor and product id.
@MainActor
public final class InputProbe {
    /// Undocumented: the IORegistry entry id of the HID event service that produced the event (0 = none).
    nonisolated static let senderField = CGEventField(rawValue: 87)!

    public private(set) var tally = InputTally()
    public var onLine: ((String) -> Void)?
    /// Pointer moves are frequent; only this many are printed per device, the rest are counted.
    public var movesToPrint = 5

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var identities: [UInt64: DeviceIdentity?] = [:]
    private var printedMoves: [String: Int] = [:]

    public init() {}

    /// False when macOS refused the tap (no Accessibility or Input Monitoring permission for this process).
    @discardableResult
    public func start() -> Bool {
        let types: [CGEventType] = [.scrollWheel, .mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                    .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let probe = Unmanaged<InputProbe>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { probe.handle(type: type, event: event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
    }

    private func identity(for sender: UInt64) -> DeviceIdentity? {
        if let cached = identities[sender] { return cached }
        let identity = DeviceIdentity.from(chain: DeviceRegistry.propertyChain(registryID: sender))
        identities[sender] = identity
        return identity
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onLine?("tap disabled by macOS (\(type.rawValue)); re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let code = type == .keyDown || type == .keyUp ? event.getIntegerValueField(.keyboardEventKeycode) : event.getIntegerValueField(.mouseEventButtonNumber)
        guard let kind = InputTally.EventKind(type: type, button: code) else { return }
        let sender = UInt64(bitPattern: event.getIntegerValueField(Self.senderField))
        let identity = sender == 0 ? nil : identity(for: sender)
        let device = identity.map { $0.kind == .other ? ($0.name.isEmpty ? "other" : $0.name) : $0.kind.displayName }
            ?? (sender == 0 ? "no sender" : "unresolved")
        tally.record(device: device, kind: kind)

        guard identity?.kind.is3Dconnexion == true else { return }
        if kind == .move || kind == .drag {
            let printed = printedMoves[device, default: 0]
            guard printed < movesToPrint else { return }
            printedMoves[device] = printed + 1
        }
        var line = String(format: "%@  %@  sender 0x%llx", device, kind.label, sender)
        switch kind {
        case .scroll:
            line += "  continuous \(event.getIntegerValueField(.scrollWheelEventIsContinuous))"
            line += "  lines \(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))"
            line += "  px \(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))"
            line += "  phase \(event.getIntegerValueField(.scrollWheelEventScrollPhase))"
            line += "  momentum \(event.getIntegerValueField(.scrollWheelEventMomentumPhase))"
        case .move, .drag:
            line += "  dx \(event.getIntegerValueField(.mouseEventDeltaX))  dy \(event.getIntegerValueField(.mouseEventDeltaY))"
        case .keyDown, .keyUp:
            line += String(format: "  flags 0x%llx", event.flags.rawValue)
        default:
            break
        }
        line += "  pid \(event.getIntegerValueField(.eventSourceUnixProcessID))"
        onLine?(line)
    }
}

/// Counts events per device and kind. Pure, so it is unit-tested.
public struct InputTally: Equatable, Sendable {
    public enum EventKind: Hashable, Sendable, Comparable {
        case scroll, move, drag, down(Int), up(Int), keyDown(Int), keyUp(Int)

        init?(type: CGEventType, button: Int64) {
            switch type {
            case .scrollWheel: self = .scroll
            case .mouseMoved: self = .move
            case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: self = .drag
            case .leftMouseDown: self = .down(0)
            case .rightMouseDown: self = .down(1)
            case .otherMouseDown: self = .down(Int(button))
            case .leftMouseUp: self = .up(0)
            case .rightMouseUp: self = .up(1)
            case .otherMouseUp: self = .up(Int(button))
            case .keyDown: self = .keyDown(Int(button))
            case .keyUp: self = .keyUp(Int(button))
            default: return nil
            }
        }

        public var label: String {
            switch self {
            case .scroll: "scroll"
            case .move: "move"
            case .drag: "drag"
            case .down(let b): "button \(b) down"
            case .up(let b): "button \(b) up"
            case .keyDown(let k): "key \(k) down"
            case .keyUp(let k): "key \(k) up"
            }
        }
    }

    public private(set) var counts: [String: [EventKind: Int]] = [:]

    public init() {}

    public mutating func record(device: String, kind: EventKind) {
        counts[device, default: [:]][kind, default: 0] += 1
    }

    /// Buttons seen per device, so the CadMouse's buttons that reach macOS can be read off (open point 3).
    public func buttons(of device: String) -> [Int] {
        Set((counts[device] ?? [:]).keys.compactMap { if case .down(let b) = $0 { b } else { nil } }).sorted()
    }

    /// One line per device: total and each kind.
    public var summary: [String] {
        counts.keys.sorted().map { device in
            let kinds = counts[device]!
            let parts = kinds.keys.sorted().map { "\($0.label) \(kinds[$0]!)" }
            return "\(device): \(kinds.values.reduce(0, +)) events — " + parts.joined(separator: ", ")
        }
    }
}

/// Spike: prints the raw input reports of one 3Dconnexion product whenever they change, to find buttons that never
/// reach macOS as mouse events. Opens the device without seizing it and never writes to it.
@MainActor
public final class HIDReportProbe {
    public var onLine: ((String) -> Void)?
    private var manager: IOHIDManager?
    private var buffers: [UnsafeMutablePointer<UInt8>] = []
    private var last: [String: [UInt8]] = [:]
    let productID: Int

    public init(productID: Int) { self.productID = productID }

    public func start() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: DeviceKind.vendor3Dconnexion, kIOHIDProductIDKey: productID] as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))   // not seized
        onLine?(String(format: "raw HID: open 0x%x (0 = ok; otherwise Input Monitoring is probably missing)", result))
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        let context = Unmanaged.passUnretained(self).toOpaque()
        for device in devices {
            let size = (IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? NSNumber)?.intValue ?? 64
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: max(size, 1))
            buffers.append(buffer)
            let page = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue ?? 0
            onLine?(String(format: "raw HID: listening to interface usage page 0x%x, max report %d bytes", page, size))
            IOHIDDeviceRegisterInputReportCallback(device, buffer, max(size, 1), { context, _, sender, _, reportID, report, length in
                guard let context else { return }
                let probe = Unmanaged<HIDReportProbe>.fromOpaque(context).takeUnretainedValue()
                let bytes = Array(UnsafeBufferPointer(start: report, count: length))
                let page = sender.flatMap { (IOHIDDeviceGetProperty(Unmanaged<IOHIDDevice>.fromOpaque($0).takeUnretainedValue(),
                                                                     kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue } ?? 0
                MainActor.assumeIsolated { probe.report(page: page, id: Int(reportID), bytes: bytes) }
            }, context)
        }
    }

    private func report(page: Int, id: Int, bytes: [UInt8]) {
        let key = "\(page)/\(id)"
        guard last[key] != bytes else { return }
        last[key] = bytes
        // The mouse interface (page 1) reports every movement; only print it when its first (button) byte changes.
        if page == 1, let previous = lastButtons[key], previous == bytes.first { return }
        if page == 1 { lastButtons[key] = bytes.first }
        onLine?(String(format: "raw HID page 0x%x report %d: ", page, id) + bytes.map { String(format: "%02x", $0) }.joined(separator: " "))
    }
    private var lastButtons: [String: UInt8?] = [:]

    public func stop() {
        if let manager { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        manager = nil
        buffers.forEach { $0.deallocate() }
        buffers = []
    }
}

/// `OpenOrbital --device-probe [seconds]`: prints 3Dconnexion devices coming and going and the pointer events each
/// device sends, then a summary. Each device's report descriptors are printed as hex. Developer tool for the multi-device spike; changes nothing.
@MainActor
public enum DeviceProbeCommand {
    public static func run(seconds: Double) -> Never {
        let start = Date()
        func log(_ text: String) { print(String(format: "%7.2f  ", Date().timeIntervalSince(start)) + text); fflush(stdout) }

        let monitor = DeviceMonitor()
        monitor.onChange = { change in
            let id = change.identity
            log(String(format: "%@ %@ (%04x:%04x) via %@, usage page 0x%x/0x%x, registry 0x%llx",
                       change.kind == .connected ? "connected   " : "disconnected", id.kind.displayName, id.vendorID, id.productID,
                       id.transport.isEmpty ? "?" : id.transport, change.usagePage ?? 0, change.usage ?? 0, change.registryID))
            // The report descriptor, read from the IORegistry without opening the device: what a recipe's check needs.
            if change.kind == .connected, let interface = HIDInterfaceReader.interface(registryID: change.registryID) {
                DeviceCheckText.lines(interface).forEach { log("  " + $0) }
            }
        }
        monitor.start()
        log("devices now: " + (monitor.devices.map { "\($0.kind.displayName) [\($0.transport)]" }.joined(separator: ", ").nilIfEmpty ?? "none"))

        let probe = InputProbe()
        probe.onLine = log
        guard probe.start() else {
            print("Could not watch input: give this terminal Accessibility permission (System Settings → Privacy & Security).")
            exit(1)
        }
        // --hid reads the CadMouse; --hid-product c633 reads another 3Dconnexion product (the Enterprise).
        let args = CommandLine.arguments
        let product = args.firstIndex(of: "--hid-product").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1], radix: 16) : nil } ?? 0xC654
        let hid = HIDReportProbe(productID: product)
        if args.contains("--hid") || args.contains("--hid-product") { hid.onLine = log; hid.start() }
        log("watching pointer events for \(Int(seconds)) s — scroll, click every button and move each device; Ctrl-C ends early")

        func finish() -> Never {
            probe.stop(); monitor.stop(); hid.stop()
            print("\nSummary"); probe.tally.summary.forEach { print("  " + $0) }
            for device in probe.tally.counts.keys.sorted() where !probe.tally.buttons(of: device).isEmpty {
                print("  buttons seen from \(device): \(probe.tally.buttons(of: device).map(String.init).joined(separator: ", "))")
            }
            exit(0)
        }
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        interrupt.setEventHandler { MainActor.assumeIsolated { () -> Void in finish() } }
        interrupt.resume()
        let deadline = DispatchSource.makeTimerSource(queue: .main)
        deadline.schedule(deadline: .now() + seconds)
        deadline.setEventHandler { MainActor.assumeIsolated { () -> Void in finish() } }
        deadline.resume()
        withExtendedLifetime((interrupt, deadline)) { RunLoop.main.run() }
        exit(0)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
