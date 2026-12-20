import Foundation
import IOKit

/// Looks in the IORegistry for USB devices. Only reads properties; opens nothing.
enum USBDevices {
    /// A USB device with these ids is plugged in (whether or not macOS made HID interfaces for it).
    static func isPresent(vendorID: Int, productID: Int) -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        var found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if !found, number(service, "idVendor") == vendorID, number(service, "idProduct") == productID { found = true }
        }
        return found
    }

    private static func number(_ service: io_service_t, _ key: String) -> Int? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
    }
}
