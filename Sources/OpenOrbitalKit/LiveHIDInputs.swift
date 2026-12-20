import Foundation
import IOKit
import IOKit.hid
import OpenOrbitalCore

/// The generic driver's link with macOS: HID interfaces from the IORegistry, notifications when they come and go, and
/// shared, read-only listening. A test checks that this file can't write to a device or take one for itself.
@MainActor
public final class LiveHIDInputs: HIDInputs {
    /// How long nothing may change before a device that arrived counts as complete.
    static let settleTime: TimeInterval = 1

    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var changed: (() -> Void)?
    private var settled: (() -> Void)?
    private var settleTimer: Timer?

    public init() {}

    /// The notifications hold no reference (`passUnretained`): end them before this object goes.
    isolated deinit { stopWatching() }

    public func interfaces(_ ids: DeviceIDs) -> [HIDInterface] {
        HIDInterfaceReader.interfaces(vendorID: ids.vendorID, productID: ids.productID)
    }

    public func watch(_ ids: Set<DeviceIDs>, changed: @escaping () -> Void, settled: @escaping () -> Void) {
        stopWatching()
        guard !ids.isEmpty, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.changed = changed; self.settled = settled; self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for id in ids {
            for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
                matching[kIOHIDVendorIDKey] = id.vendorID
                matching[kIOHIDProductIDKey] = id.productID
                var iterator: io_iterator_t = 0
                let callback: IOServiceMatchingCallback = { context, iterator in
                    guard let context else { return }
                    let inputs = Unmanaged<LiveHIDInputs>.fromOpaque(context).takeUnretainedValue()
                    MainActor.assumeIsolated { inputs.drain(iterator); inputs.devicesChanged() }
                }
                guard IOServiceAddMatchingNotification(port, type, matching, callback, context, &iterator) == KERN_SUCCESS else { continue }
                iterators.append(iterator)
                drain(iterator)                              // arms the notification; the caller reads what is there itself
            }
        }
        waitToSettle()
    }

    private func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private func devicesChanged() {
        changed?()
        waitToSettle()
    }

    private func waitToSettle() {
        settleTimer?.invalidate()
        settleTimer = Timer.scheduledTimer(withTimeInterval: Self.settleTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.settled?() }
        }
    }

    private func stopWatching() {
        settleTimer?.invalidate(); settleTimer = nil
        changed = nil; settled = nil
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    public func listen(to interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) -> HIDListener? {
        LiveHIDListener(interface, onReport: onReport)
    }
}

/// One interface opened shared: macOS and other programs keep getting its input too.
@MainActor
final class LiveHIDListener: HIDListener {
    private var device: IOHIDDevice?
    private let buffer: UnsafeMutablePointer<UInt8>
    private let size: Int
    private let onReport: ([UInt8]) -> Void
    /// The callback's hold on this object, given back in `close`.
    private var hold: Unmanaged<LiveHIDListener>?

    init?(_ interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) {
        // Exactly the interface that was checked, by its registry id.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(interface.registryID))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service),
              IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return nil }
        self.device = device
        self.onReport = onReport
        size = min(max(interface.maxInputReportSize, 64), 1 + HIDDescriptor.maxReportBytes)
        buffer = .allocate(capacity: size)
        buffer.initialize(repeating: 0, count: size)
        let hold = Unmanaged.passRetained(self)
        self.hold = hold
        IOHIDDeviceRegisterInputReportCallback(device, buffer, size, { context, result, _, _, _, report, length in
            guard let context, result == kIOReturnSuccess, length > 0 else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            let listener = Unmanaged<LiveHIDListener>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { listener.onReport(bytes) }
        }, hold.toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    func close() {
        guard let device else { return }
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, size, nil, nil)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        self.device = nil
        buffer.deallocate()
        hold?.release(); hold = nil
    }
}
