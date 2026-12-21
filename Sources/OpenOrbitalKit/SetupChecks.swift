import Foundation
import OpenOrbitalCore

/// What the setup guide needs to know about this Mac. The real answers come from `LiveProbe`; tests use a fake.
@MainActor
public protocol SystemProbe {
    var driverInstalled: Bool { get }       // 3DxWare's Navlib framework
    var deviceConnected: Bool { get }       // a SpaceMouse Enterprise on USB
    var accessibilityGranted: Bool { get }  // needed to press keys in Claude
    var claudeInstalled: Bool { get }       // the Claude desktop app
    var profileAdded: Bool { get }          // this app was added in the 3Dconnexion settings (Add Application…)
    var statusLineInstalled: Bool { get }   // Claude Code runs our status line script
    var usageAge: TimeInterval? { get }     // seconds since the usage file was written, nil when there is none
    var hooksInstalled: Bool { get }        // Claude Code hooks that make the ring pulse
}

public struct SetupItem: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable { case ok, todo, optional }
    public let id: String
    public let title: String
    public let detail: String
    public let status: Status
    /// What the button next to the item does, if there is one.
    public let action: Action?
    public enum Action: String, Sendable { case openAccessibility, open3DxSettings, installStatusLine, installHooks, openDriverPage }
}

public enum SetupChecks {
    /// The checklist for `mode`. Items that do not matter for the mode are marked optional so the guide never nags.
    /// Without the Claude recipe (`claude` false) the Claude items (the app, usage numbers, the ring's hooks) are left out.
    /// `solidCraft`: whether SolidCraft gets the cap through the navigation bridge (own screen mode with "Move SolidCraft's
    /// view" on); the item is left out when there is nothing to check.
    @MainActor
    public static func items(for probe: SystemProbe, mode: AppMode, claude: Bool = true, solidCraft: SolidCraftLink = .notNeeded) -> [SetupItem] {
        var items: [SetupItem] = []
        items.append(SetupItem(
            id: "driver", title: tr("setup.driver.title", "3DxWare driver"),
            detail: probe.driverInstalled ? tr("setup.driver.ok", "Installed.") : tr("setup.driver.missing", "Not found. Install the 3DxWare driver from 3dconnexion.com, then restart the Mac."),
            status: probe.driverInstalled ? .ok : .todo, action: probe.driverInstalled ? nil : .openDriverPage))
        items.append(SetupItem(
            id: "device", title: tr("setup.device.title", "SpaceMouse Enterprise"),
            detail: probe.deviceConnected ? tr("setup.device.ok", "Connected.") : tr("setup.device.missing", "Not found. Plug it in directly or through a hub."),
            status: probe.deviceConnected ? .ok : .todo, action: nil))
        items.append(SetupItem(
            id: "accessibility", title: tr("setup.accessibility.title", "Accessibility permission"),
            detail: probe.accessibilityGranted ? tr("setup.accessibility.ok", "Allowed. Keys can press shortcuts in Claude.")
                : tr("setup.accessibility.missing", "Needed so the keys can press shortcuts in Claude. macOS asks you; this app never changes it for you."),
            status: probe.accessibilityGranted ? .ok : .todo, action: probe.accessibilityGranted ? nil : .openAccessibility))
        if claude { items.append(SetupItem(
            id: "claude", title: tr("setup.claude.title", "Claude app"),
            detail: probe.claudeInstalled ? tr("setup.claude.ok", "Found.") : tr("setup.claude.missing", "The Claude desktop app was not found."),
            status: probe.claudeInstalled ? .ok : .todo, action: nil)) }
        let profileNeeded = mode == .official
        items.append(SetupItem(
            id: "profile", title: tr("setup.profile.title", "3Dconnexion profile"),
            detail: probe.profileAdded ? tr("setup.profile.ok", "This app is added in the 3Dconnexion settings.")
                : (profileNeeded
                    ? tr("setup.profile.missing", "Open the 3Dconnexion settings, choose Configure › Add Application…, pick this app, then give keys the Claude commands under Mapping › Exported Commands.")
                    : tr("setup.profile.missingOptional", "Open the 3Dconnexion settings, choose Configure › Add Application…, pick this app, then give keys the Claude commands under Mapping › Exported Commands. (Only needed for the 3DxWare mode.)")),
            status: probe.profileAdded ? .ok : (profileNeeded ? .todo : .optional),
            action: probe.profileAdded ? nil : .open3DxSettings))
        if let item = solidCraftItem(solidCraft) { items.append(item) }
        guard claude else { return items }
        let usageDetail: String
        if probe.statusLineInstalled, let age = probe.usageAge {
            usageDetail = tr("setup.usage.working", "Working. Last numbers {age} ago.", ["age": describe(age)])
        } else if probe.statusLineInstalled {
            usageDetail = tr("setup.usage.waiting", "Installed. Waiting for the first numbers: use Claude Code in a terminal once.")
        } else {
            usageDetail = tr("setup.usage.optional", "Optional. Adds your plan usage to the screen by reading Claude Code's status line. Changes ~/.claude/settings.json (with a backup).")
        }
        items.append(SetupItem(
            id: "usage", title: tr("setup.usage.title", "Usage numbers"), detail: usageDetail,
            status: probe.statusLineInstalled && probe.usageAge != nil ? .ok : .optional,
            action: probe.statusLineInstalled ? nil : .installStatusLine))
        items.append(SetupItem(
            id: "hooks", title: tr("setup.hooks.title", "Ring pulse for Claude"),
            detail: probe.hooksInstalled ? tr("setup.hooks.ok", "Installed. In own screen mode the ring pulses when Claude needs you and blinks when it finishes.")
                : tr("setup.hooks.optional", "Optional, own screen mode only (3DxWare keeps the LEDs otherwise). Makes the blue ring pulse when Claude needs your attention. Adds hooks to ~/.claude/settings.json (with a backup; yours stay)."),
            status: probe.hooksInstalled ? .ok : .optional, action: probe.hooksInstalled ? nil : .installHooks))
        return items
    }

    /// SolidCraft and the navigation bridge (own screen mode, "Move SolidCraft's view" on). Open but not connected is a
    /// to-do: the cap does nothing in SolidCraft until its switch is on.
    static func solidCraftItem(_ link: SolidCraftLink) -> SetupItem? {
        let title = tr("setup.solidcraft.title", "SolidCraft navigation")
        switch link {
        case .notNeeded: return nil
        case .connected:
            return SetupItem(id: "solidcraft", title: title, detail: tr("setup.solidcraft.ok", "Connected. The cap moves SolidCraft's view."),
                             status: .ok, action: nil)
        case .notConnected:
            return SetupItem(id: "solidcraft", title: title,
                             detail: tr("setup.solidcraft.notConnected", "SolidCraft is open but not connected, so the cap does not move its view. In SolidCraft, turn on Navigate with a device app on this computer (Preferences › 3D mouse › Advanced)."),
                             status: .todo, action: nil)
        case .notRunning:
            return SetupItem(id: "solidcraft", title: title,
                             detail: tr("setup.solidcraft.notRunning", "Open SolidCraft to check that it connects. In SolidCraft, turn on Navigate with a device app on this computer (Preferences › 3D mouse › Advanced)."),
                             status: .optional, action: nil)
        }
    }

    /// True when everything the mode needs is in place.
    @MainActor
    public static func isReady(_ probe: SystemProbe, mode: AppMode, claude: Bool = true, solidCraft: SolidCraftLink = .notNeeded) -> Bool {
        !items(for: probe, mode: mode, claude: claude, solidCraft: solidCraft).contains { $0.status == .todo }
    }

    static func describe(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<90: return tr("setup.usage.age.moments", "moments")
        case ..<5400: return tr("setup.usage.age.minutes", "{n} min", ["n": String(Int(seconds / 60))])
        default: return tr("setup.usage.age.hours", "{n} h", ["n": String(Int(seconds / 3600))])
        }
    }
}
