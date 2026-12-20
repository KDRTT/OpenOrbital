import AppKit

/// Scrolls another app the way a mouse does. Claude (Electron) ignored scroll events posted straight to its process
/// (2026-10-16), so the event goes through the system event stream at a point over the app's window.
public enum ScrollPoster {
    /// Centre of the biggest normal window of a process, in screen points (top-left origin), or nil.
    public static func windowCenter(of pid: pid_t) -> CGPoint? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        var best: CGRect?
        for info in list where (info[kCGWindowOwnerPID as String] as? Int32) == pid && (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: dict) else { continue }
            if best == nil || rect.width * rect.height > best!.width * best!.height { best = rect }
        }
        return best.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    /// Positive pixels scroll the content down (the view moves up).
    public static func post(pixels: Int, to pid: pid_t) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(pixels), wheel2: 0, wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if let point = windowCenter(of: pid) { event.location = point }
        event.post(tap: .cgSessionEventTap)
    }
}
