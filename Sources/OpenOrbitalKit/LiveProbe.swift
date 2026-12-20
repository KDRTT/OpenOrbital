import AppKit
import TDxDirect

/// Answers the setup checks from the real system. Read-only: it never changes anything.
@MainActor
public struct LiveProbe: SystemProbe {
    public init() {}

    public var driverInstalled: Bool { FileManager.default.fileExists(atPath: "/Library/Frameworks/3DconnexionNavlib.framework") }
    public var deviceConnected: Bool { TDxDirectDevice.isPresent() }
    public var accessibilityGranted: Bool { KeystrokeSender.isTrusted }
    public var claudeInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: HelperConfiguration.default.targetBundleID) != nil
    }
    public var statusLineInstalled: Bool { StatusLineInstaller.isInstalled() }
    public var hooksInstalled: Bool { HookInstaller.isInstalled() }

    public var usageAge: TimeInterval? {
        let url = StatusLineUsageSource.defaultFileURL
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let updated = object["updated"] as? Double else { return nil }
        return max(0, Date().timeIntervalSince1970 - updated)
    }

    /// True when this app appears as a profile in the 3Dconnexion settings (made with "Add Application…").
    public var profileAdded: Bool { ProfileFile.contains(bundleID: Bundle.main.bundleIdentifier ?? "com.kdrtt.openorbital") }
}

/// The 3Dconnexion profiles file is about 3 MB; read it again only when it changed.
enum ProfileFile {
    nonisolated(unsafe) private static var cache: (modified: Date, ids: Set<String>)?

    static func contains(bundleID: String) -> Bool {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.3dconnexion.mappingsV2.plist")
        guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return false }
        if let cache, cache.modified == modified { return cache.ids.contains(bundleID) }
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let settings = plist["settings"] as? [[String: Any]] else { return false }
        let ids = Set(settings.compactMap { $0["bundleid"] as? String })
        cache = (modified, ids)
        return ids.contains(bundleID)
    }
}

/// Read-only look at 3DxWare's settings for the CadMouse (the app never writes this file).
public enum ThreeDxCadMouseSettings {
    /// True when 3DxWare's Smart Scrolling is on for the CadMouse, nil when unknown (no 3DxWare, no entry).
    /// 3DxWare keeps a device-family entry without an app (CadMouse family: product ids 0xC650…0xC65F); without one,
    /// its global default (product id 0) applies.
    public static func smartScrollingOn() -> Bool? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.3dconnexion.mappingsV2.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let settings = plist["settings"] as? [[String: Any]] else { return nil }
        let deviceEntries = settings.filter { (($0["bundleid"] as? String) ?? "").isEmpty }
        func pid(_ entry: [String: Any]) -> Int { (entry["pid"] as? NSNumber)?.intValue ?? -1 }
        let entry = deviceEntries.first { pid($0) == 0xC654 }
            ?? deviceEntries.first { (0xC650...0xC65F).contains(pid($0)) }
            ?? deviceEntries.first { pid($0) == 0 }
        guard let value = entry?["smartScroll"] else { return nil }
        if let bool = value as? Bool { return bool }
        return (value as? NSNumber)?.intValue != 0
    }
}
