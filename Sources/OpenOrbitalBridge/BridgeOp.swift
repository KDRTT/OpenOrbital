import Foundation

/// Everything the helper can ask of the app (docs/history/DESIGN-mcp.md 1.3): a closed list. None of them changes a setting,
/// installs a recipe, presses a key or touches a device; `propose.*` only puts a proposal in the app's menu. Adding one is
/// a reviewed change to a pinned test (`bridgeOpsNeverGrowSilently`).
public enum BridgeOp: String, CaseIterable, Hashable, Sendable {
    case status
    case devicesList = "devices.list"
    case devicesDescribe = "devices.describe"
    case appsList = "apps.list"
    case appsMenus = "apps.menus"
    case layoutGet = "layout.get"
    case recipeCheck = "recipe.check"
    case previewRender = "preview.render"
    case watchPoll = "watch.poll"
    case watchStop = "watch.stop"
    case proposeRecipe = "propose.recipe"
    case proposeLayout = "propose.layout"
    case proposalStatus = "proposal.status"
    /// The diagnostic report the Help menu shows, redacted, with the end of the app's log (`get_diagnostics`). Read-only.
    case diagnostics

    /// The MCP tool that uses it, as the app's "Assistant activity" list names it.
    public var tool: String {
        switch self {
        case .status: "get_status"
        case .devicesList: "list_devices"
        case .devicesDescribe: "describe_device"
        case .appsList: "list_apps"
        case .appsMenus: "read_app_menus"
        case .layoutGet: "get_layout"
        case .recipeCheck: "validate_recipe"
        case .previewRender: "preview_screen"
        case .watchPoll: "watch_device"
        case .watchStop: "stop_watching"
        case .proposeRecipe: "propose_recipe"
        case .proposeLayout: "propose_layout"
        case .proposalStatus: "get_proposal_status"
        case .diagnostics: "get_diagnostics"
        }
    }

    /// Every operation is built since step E7. An operation that is not yet built is answered `notYetAvailable`.
    public var isBuilt: Bool { true }
}

/// The numbers both sides hold to.
public enum BridgeLimits {
    /// The version of the wire format this build speaks.
    public static let version = 1
    /// The versions the app takes from a helper: its own and the one before.
    public static let accepted = [1]
    /// The longest line, without its newline (design 1.3: a line over 4 MiB closes the connection).
    public static let maxLine = 4 * 1024 * 1024
    /// What may wait for a peer that does not read: two whole lines.
    public static let maxUnsent = 2 * (maxLine + 1)
    public static let maxDepth = 32
    public static let maxConnections = 4
    /// Requests of one connection that are not answered yet.
    public static let maxInFlight = 8
    /// The longest wait a request may ask for, in milliseconds.
    public static let maxWaitMs = 25_000
    /// A helper says hello within this time.
    public static let helloWithin: TimeInterval = 5
}
