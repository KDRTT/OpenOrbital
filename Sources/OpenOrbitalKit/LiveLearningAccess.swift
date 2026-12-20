import Foundation
import IOKit
import IOKit.hid
import OpenOrbitalCore

/// "Add a Device…"'s link with macOS: the IORegistry, notifications when any HID interface comes or goes, the Input
/// Monitoring permission, and shared, read-only listening through `LiveHIDInputs`. A test checks that this file can't write
/// to a device or take one for itself.
@MainActor
public final class LiveLearningAccess: LearningAccess {
    private let inputs = LiveHIDInputs()
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var changed: (() -> Void)?

    public init() {}

    /// The notifications hold no reference (`passUnretained`): end them before this object goes.
    isolated deinit { stopWatching() }

    public func allInterfaces() -> [HIDInterface] { HIDInterfaceReader.allInterfaces() }

    public func watch(changed: @escaping () -> Void) {
        stopWatching()
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.changed = changed; self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let callback: IOServiceMatchingCallback = { context, iterator in
                guard let context else { return }
                let access = Unmanaged<LiveLearningAccess>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { access.drain(iterator); access.changed?() }
            }
            guard IOServiceAddMatchingNotification(port, type, IOServiceMatching(kIOHIDDeviceKey), callback, context, &iterator) == KERN_SUCCESS else { continue }
            iterators.append(iterator)
            drain(iterator)
        }
    }

    private func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    public func stopWatching() {
        changed = nil
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    public func inputMonitoring() -> InputMonitoring {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: .granted
        case kIOHIDAccessTypeDenied: .denied
        default: .notAsked
        }
    }

    public func askInputMonitoring() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    public func listen(to interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) -> HIDListener? {
        inputs.listen(to: interface, onReport: onReport)
    }
}
