import Foundation

/// Everything that ties the helper to one target app, in one place.
/// Claude's bundle id or shortcuts can change with a Claude update.
public struct HelperConfiguration: Sendable {
    /// Bundle id of the app whose window must be in front.
    public var targetBundleID: String
    /// Profile name 3DxWare shows and stores key assignments under.
    /// Changing it loses every user's assignments — keep it stable.
    public var profileName: String
    /// Apps that may come to the front without closing the session — the 3Dconnexion
    /// settings. The driver deletes a session's commands when it closes, so without this
    /// the commands vanish from the settings the moment the user opens them.
    public var companionBundleIDs: Set<String>
    /// Experiment: keep the session (and so the display) whatever app is in front.
    /// While held, the driver does not switch the display profile on app switches. Other
    /// apps may lose their own button layout meanwhile, so this stays opt-in.
    public var holdAlways: Bool

    public init(targetBundleID: String, profileName: String, companionBundleIDs: Set<String> = [],
                holdAlways: Bool = false) {
        self.targetBundleID = targetBundleID
        self.profileName = profileName
        self.companionBundleIDs = companionBundleIDs
        self.holdAlways = holdAlways
    }

    /// Development defaults. "ClaudeEnterprise" matches the profile used while
    /// prototyping (2026-10-16); the release name is still an open decision.
    public static let `default` = HelperConfiguration(
        targetBundleID: "com.anthropic.claudefordesktop",
        profileName: "ClaudeEnterprise",
        companionBundleIDs: [
            "com.3dconnexion.driver.helper",                    // 3DconnexionHelper
            "com.apple.systempreferences",                      // System Settings
            "com.apple.systempreferences.legacyLoader.arm64",   // hosts the 3Dconnexion pane
            "com.apple.systempreferences.legacyLoader.x86_64",
        ]
    )
}

/// Pure decision: what to do with the 3D mouse session when an app comes to the front.
public enum FocusPolicy {
    public enum Decision: Equatable, Sendable {
        case claim    // open the session and take the device
        case keep     // leave the session as it is
        case release  // close the session; the device goes back to the frontmost app
    }

    public static func decide(frontmostBundleID: String?, isHolding: Bool,
                              configuration: HelperConfiguration) -> Decision {
        if configuration.holdAlways { return isHolding ? .keep : .claim }
        guard let id = frontmostBundleID else { return .release }
        if id == configuration.targetBundleID { return .claim }
        if isHolding && configuration.companionBundleIDs.contains(id) { return .keep }
        return .release
    }
}
