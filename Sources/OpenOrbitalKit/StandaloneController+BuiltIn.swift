import Foundation

/// The built-in modules and the calls the app makes to them. This is the one place that joins the controller to
/// Claude, Music and SolidCraft; the controller itself knows none of them.
public extension StandaloneController {
    /// A controller with the built-in modules (SolidCraft's bridge, the Claude screen, the Music screen), each only while
    /// a recipe in use names its provider (`registry`); they come and go as recipes are switched on and off.
    convenience init(device: DirectDevice, hooks: Hooks, claude: ClaudeHooks = ClaudeHooks(), configuration: HelperConfiguration = .default,
                     shortcuts: ShortcutMap = .default, usage: UsageSource? = nil, sessions: SessionSource? = nil,
                     showSessions: Bool = true, media: MediaPlayer? = nil, settings: UserDefaults = .standard,
                     registry: RecipeRegistry = .shared, claudeParts: (() -> ClaudeParts)? = nil, drawsScreen: Bool = true) {
        self.init(bare: device, hooks: hooks, settings: settings, registry: registry, drawsScreen: drawsScreen)
        showSessionsSetting = showSessions
        makeModule = { [unowned self] provider in
            switch provider {
            case SolidCraftModule.provider:
                let module = SolidCraftModule(host: self)
                module.navBridge = bridgeLink
                if let bridgeSettings { module.setBridgeAxes(bridgeSettings.axes, speed: bridgeSettings.speed) }
                return module
            case ClaudeModule.provider:
                // The live parts (files in the home folder, the Claude app) are made only now, with the module.
                let parts = claudeParts?() ?? ClaudeParts(hooks: claude, usage: usage, sessions: sessions)
                usageWindowSetters[provider] = parts.setUsageWindow
                return ClaudeModule(host: self, hooks: parts.hooks, configuration: configuration, shortcuts: shortcuts, usage: parts.usage,
                                    sessions: parts.sessions, showSessions: showSessionsSetting)
            case MusicModule.provider: return MusicModule(host: self, media: media)
            default: return nil
            }
        }
        syncModules()
    }

    /// The built-in modules (the tests talk to them directly; the app goes through the calls below).
    internal var claude: ClaudeModule? { modules.lazy.compactMap { $0 as? ClaudeModule }.first }
    internal var solidCraft: SolidCraftModule? { modules.lazy.compactMap { $0 as? SolidCraftModule }.first }

    func refreshUsage() { claude?.refreshUsage() }
    /// The usage tile's window changed.
    func setUsageWindow(_ window: UsageWindow) { usageWindowSetters.values.forEach { $0(window) }; claude?.refreshUsage() }
    /// Setting: six keys show the newest Claude sessions.
    func setShowSessions(_ value: Bool) { showSessionsSetting = value; claude?.setShowSessions(value); refreshDefaultScreen() }
    /// Reads the newest six sessions and assigns them to the chat keys (stable slots).
    func refreshSessions() { claude?.refreshSessions() }

    /// SolidCraft's navigation bridge: while a client is connected and Claude isn't in front, the cap moves its view.
    var navBridge: NavBridgeServer? {
        get { bridgeLink as? NavBridgeServer }
        set { setBridge(newValue) }
    }
    /// Where SolidCraft's lines go: the older port, the stream's socket, or both (`NavBridgeLinks`).
    internal func setBridge(_ link: NavBridgeLink?) { bridgeLink = link; solidCraft?.navBridge = link }
    /// Which cap axis drives which movement of the SolidCraft bridge (from the settings).
    func setBridgeAxes(_ axes: BridgeAxes, speed: Double = 1) {
        bridgeSettings = (axes, speed)
        solidCraft?.setBridgeAxes(axes, speed: speed)
    }
    /// The rotation lock for the bridge (the Lock key while SolidCraft is in front).
    var rotationLocked: Bool { solidCraft?.rotationLocked ?? false }
}
