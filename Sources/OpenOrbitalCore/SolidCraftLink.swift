import Foundation

/// Whether SolidCraft gets the cap through the navigation bridge, as the setup guide, the device pages and the diagnostic
/// report say it. In own screen mode with "Move SolidCraft's view" on, SolidCraft only moves when it is connected to the
/// bridge, and it only connects when "Navigate with a device app on this computer" is on in its own settings
/// (Preferences › 3D mouse › Advanced), which is off when SolidCraft is new. Nothing else told the user (first outside
/// report, 2026-12-21).
public enum SolidCraftLink: String, Sendable, Equatable, CaseIterable {
    /// Nothing to check: not own screen mode, the bridge setting is off, or SolidCraft is neither installed nor open.
    case notNeeded
    /// The bridge waits, SolidCraft is installed but not open.
    case notRunning
    /// SolidCraft is open but not connected: its switch is off (the case to tell the user about).
    case notConnected
    /// A client is on the bridge.
    case connected

    /// SolidCraft's bundle id.
    public static var bundleID: String { ModuleCatalog.solidCraftApp }

    /// `ownMode`: own screen mode is the mode (chosen or running). `bridgeOn`: "Move SolidCraft's view". `connected`: a
    /// client is on the bridge now.
    public static func state(ownMode: Bool, bridgeOn: Bool, installed: Bool, running: Bool, connected: Bool) -> SolidCraftLink {
        guard ownMode, bridgeOn else { return .notNeeded }
        if connected { return .connected }
        if running { return .notConnected }
        return installed ? .notRunning : .notNeeded
    }
}
