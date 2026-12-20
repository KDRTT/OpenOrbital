// Scroll lab recorder (developer tool). Prints every scroll-wheel event on the Mac as one JSON line on stdout:
// the device that sent it (undocumented CGEvent field 87, the sender's IORegistry entry id), every delta field, the
// phases, and whether Open Orbital made it (its CadMouse smoother marks its own events with "OOCD").
// A listen-only tap, inserted at the head, so it sees the original CadMouse events before Open Orbital rewrites them.
// Run: swift scripts/dev/scroll-lab/recorder.swift      (server.py starts it)
import AppKit
import IOKit

setvbuf(stdout, nil, _IOLBF, 0)
let senderField = CGEventField(rawValue: 87)!
let openOrbitalMarker: Int64 = 0x4F4F_4344
var names: [UInt64: String] = [:]

/// The product name of the device a registry id belongs to (walks up the IORegistry from the event service).
func deviceName(_ id: UInt64) -> String {
    if id == 0 { return "none" }
    if let cached = names[id] { return cached }
    var name = "unknown"
    if let matching = IORegistryEntryIDMatching(id) {
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        for _ in 0..<12 where entry != 0 {
            if let product = IORegistryEntryCreateCFProperty(entry, "Product" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String {
                name = product; break
            }
            var parent: io_registry_entry_t = 0
            let ok = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS
            IOObjectRelease(entry)
            entry = ok ? parent : 0
        }
        if entry != 0 { IOObjectRelease(entry) }
    }
    names[id] = name
    return name
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { return Unmanaged.passUnretained(event) }
    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
    let sender = UInt64(bitPattern: event.getIntegerValueField(senderField))
    let f = { (field: CGEventField) in event.getIntegerValueField(field) }
    let d = { (field: CGEventField) in event.getDoubleValueField(field) }
    let line: [String: Any] = [
        "wall": Date().timeIntervalSince1970 * 1000,                 // ms, to line up with the page's Date.now()
        "ts": Double(event.timestamp) / 1e6,                         // ms since boot (event's own clock)
        "device": deviceName(sender),
        "sender": sender,
        "oo": f(.eventSourceUserData) == openOrbitalMarker,          // made by Open Orbital's smoother
        "continuous": f(.scrollWheelEventIsContinuous),
        "lines": f(.scrollWheelEventDeltaAxis1),                     // integer lines (positive = content down)
        "fixed": d(.scrollWheelEventFixedPtDeltaAxis1),              // fractional lines
        "points": f(.scrollWheelEventPointDeltaAxis1),               // pixels as macOS computes them (accelerated)
        "phase": f(.scrollWheelEventScrollPhase),
        "momentum": f(.scrollWheelEventMomentumPhase),
        "count": f(.scrollWheelEventScrollCount),
    ]
    if let data = try? JSONSerialization.data(withJSONObject: line), let text = String(data: data, encoding: .utf8) { print(text) }
    return Unmanaged.passUnretained(event)
}

let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                  eventsOfInterest: mask, callback: callback, userInfo: nil) else {
    FileHandle.standardError.write(Data("recorder: cannot create the event tap\n".utf8)); exit(1)
}
let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)
FileHandle.standardError.write(Data("recorder: listening\n".utf8))
CFRunLoopRun()
