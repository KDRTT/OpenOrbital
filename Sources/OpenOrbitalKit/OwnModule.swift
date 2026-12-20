import Foundation

/// What own screen mode knows about one app: its keys, its part of the screen and its live data.
/// `StandaloneController` owns the device and passes events to its modules in order; it knows no app itself.
/// Every method has an empty default, so a module only writes what it needs.
@MainActor
protocol OwnModule: AnyObject {
    /// The core provider this module is (`claude`, `music`, `solidcraft`): it runs only while a recipe in use names it.
    /// Nil for a module that no recipe switches (tests).
    var provider: String? { get }
    /// The module's default screen for its layer (`layerID`), as its provider makes it now. Nil without one.
    var defaultScreen: Layout? { get }
    /// The id of the layer that is this module's screen (a stored layout with this id replaces the built-in one).
    var layerID: String? { get }
    /// The app this module is for (bundle id). With a screen (`layerID`), that screen is also the app's layout when the
    /// display follows the apps.
    var appBundleID: String? { get }
    /// The process of this module's app while it is the active app (in front, or locked into). Nil otherwise.
    var activePID: pid_t? { get }
    /// The process that tilting the cap scrolls, if this module wants that right now.
    var tiltScrollPID: pid_t? { get }

    func start()
    func stop()
    /// The active app changed (the app in front, or the app the device is locked into). Nil when unknown.
    func activeAppChanged(bundleID: String?, pid: pid_t?)
    /// False when the module can't show this layer now (it then says why in the note).
    func canShow(layer id: String) -> Bool
    /// Another layer's screen is shown now.
    func pageChanged(to layer: String)
    /// Runs one of this module's commands (a display key's action names it). False when the id isn't this module's.
    func run(command id: String) -> Bool
    /// A display key of one of this module's blocks went down, and the key does the block's own job there.
    /// False when the block isn't this module's.
    func blockKeyPressed(_ block: Block, key: Int) -> Bool
    /// A key of the Enterprise went down or up. True when the module used the event and nothing else may act on it.
    func keyEvent(_ key: EnterpriseKeyID, down: Bool) -> Bool
    /// The cap moved. True when the module used the movement.
    func motion(x: Int, y: Int, z: Int, pitch: Int, roll: Int, yaw: Int) -> Bool
    /// The Lock key. Nil when the module leaves it to the controller; otherwise whether it is locked afterwards.
    func toggleLock() -> Bool?
    /// What the Lock key does in this module now, as a menu item says it ("Lock Rotation"); nil when the module leaves
    /// the Lock key to the controller (then `toggleLock` returns nil too).
    var lockKeyTitle: String? { get }
    /// True while this module holds a lock of its own from the Lock key (the lock LED shows it).
    var holdsLock: Bool { get }
    /// True while the module calls for the user (a Claude chat waits). With attention snap on for the module's app, the
    /// device jumps to that app's layout until the call ends.
    var callsForUser: Bool { get }
    /// The Mac was locked or unlocked: drop whatever is half done.
    func macLockChanged()
    /// Called before every redraw check, to bring the module's part of the screen state up to date.
    func beforeRedraw()
    /// True when this provider's `provider` commands are drawn from its recipe by the recipe module (it still runs them).
    /// False: the provider draws them itself. (A recipe's action commands and blocks with `keys` are always the recipe
    /// module's.)
    var recipeDrawsProviderCommands: Bool { get }
    /// The provider's own look for one of its recipe's keys (its colour, a state such as a lock), applied by the recipe
    /// module when it draws a key of this provider's recipe.
    func styleRecipeKey(_ command: AppRecipe.Command, _ key: inout RecipeKey)
}

extension OwnModule {
    var provider: String? { nil }
    var defaultScreen: Layout? { nil }
    func canShow(layer id: String) -> Bool { true }
    var layerID: String? { nil }
    var appBundleID: String? { nil }
    var activePID: pid_t? { nil }
    var tiltScrollPID: pid_t? { nil }
    func start() {}
    func stop() {}
    func activeAppChanged(bundleID: String?, pid: pid_t?) {}
    func pageChanged(to layer: String) {}
    func run(command id: String) -> Bool { false }
    func blockKeyPressed(_ block: Block, key: Int) -> Bool { false }
    func keyEvent(_ key: EnterpriseKeyID, down: Bool) -> Bool { false }
    func motion(x: Int, y: Int, z: Int, pitch: Int, roll: Int, yaw: Int) -> Bool { false }
    func toggleLock() -> Bool? { nil }
    var lockKeyTitle: String? { nil }
    var holdsLock: Bool { false }
    var callsForUser: Bool { false }
    func macLockChanged() {}
    func beforeRedraw() {}
    var recipeDrawsProviderCommands: Bool { false }
    func styleRecipeKey(_ command: AppRecipe.Command, _ key: inout RecipeKey) {}
}
