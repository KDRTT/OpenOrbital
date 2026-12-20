import AppKit
import OpenOrbitalCore

/// Open Orbital's own drawings of the devices (made in OpenPencil, `Resources/device-*.png`), shipped in the app and
/// in the System Settings pane. No 3Dconnexion images: our own illustrations only (repo rule).
public enum DevicePicture {
    private final class Token {}

    @MainActor private static var cache: [String: NSImage?] = [:]

    @MainActor
    public static func image(for kind: DeviceKind) -> NSImage? {
        switch kind {
        case .cadMouseProWireless: image(named: "device-cadmouse")
        case .spaceMouseEnterprise: image(named: "device-enterprise")
        case .spaceMouseWireless: image(named: "device-wireless")
        default: nil
        }
    }

    /// The CadMouse seen from its left side (thumb buttons), 480 × 240.
    @MainActor public static var cadMouseSide: NSImage? { image(named: "device-cadmouse-side") }

    @MainActor
    static func image(named name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        // The bundle that holds this code: the app, or OpenOrbital.prefPane inside System Settings.
        let image = Bundle(for: Token.self).image(forResource: name)
        cache[name] = image
        return image
    }
}
