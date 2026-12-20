import Foundation

// What the settings know about the modules (docs/history/PLAN-app-layouts.md, stage 4), read from the app recipes in the
// registry (docs/history/PLAN-open-platform.md, stage A). Pure data: the settings run in the System Settings pane too, which
// can't link the Kit. An agreement test keeps the built-in recipes equal to the Kit's modules (`ClaudeCommands`,
// `MusicScreen`, the renderer's block kinds, `HelperConfiguration`; SolidCraft's keys run and draw from its recipe).

/// A command a module offers for a key.
public struct ModuleCommand: Hashable, Sendable {
    /// Stable id, stored in users' layouts (`claude.newchat`).
    public var id: String
    public var label: String
    /// An SF Symbol for the settings.
    public var symbol: String
    /// What the recipe says it does (its provider runs it, or an action); nil for a command made in code.
    public var run: AppRecipe.Run?
    /// The built-in line icon the device draws for it, as the recipe names it (it may name one this version lacks).
    public var icon: String?
    /// The shortcut shown on the key ("E", "⌘Z").
    public var hint: String?
    public init(_ id: String, _ label: String, symbol: String, run: AppRecipe.Run? = nil, icon: String? = nil, hint: String? = nil) {
        self.id = id; self.label = label; self.symbol = symbol; self.run = run; self.icon = icon; self.hint = hint
    }
}

/// A live block a module draws on the screen (chats, now playing): display keys only, in the sizes it was made for.
public struct ModuleBlock: Hashable, Sendable {
    /// The block kind, stored in users' layouts (`music.nowPlaying`).
    public var kind: String
    public var label: String
    public var symbol: String
    /// Numbers of display keys it can cover: 1, 2, 3 or 6.
    public var sizes: [Int]
    /// For each size, the commands of its keys in reading order (a recipe's block of commands); nil for a block its
    /// provider draws.
    public var keys: [Int: [String]]?
    public init(_ kind: String, _ label: String, symbol: String, sizes: [Int], keys: [Int: [String]]? = nil) {
        self.kind = kind; self.label = label; self.symbol = symbol; self.sizes = sizes; self.keys = keys
    }
}

/// One built-in module as the settings see it.
public struct ModuleInfo: Hashable, Sendable {
    /// "claude", "music", "solidcraft".
    public var id: String
    public var name: String
    /// The app it is for.
    public var app: String
    /// What it gives the device, in a few words ("Screen · side keys · tilt scrolls").
    public var summary: String
    /// One line under the app's name on its page.
    public var detail: String
    /// The layer (a layout id) that is its screen, and the key that shows it over every app; nil without a screen.
    public var layerID: String?
    public var layerKey: String?
    public var commands: [ModuleCommand]
    public var blocks: [ModuleBlock]
    /// True when it calls for the user (attention snap and the LED pulse mean something for it).
    public var callsForUser: Bool
    /// The core provider that runs its live parts (`claude`, `music`, `solidcraft`); nil for a recipe without one.
    public var provider: String?
    /// The id of the app recipe it comes from (`openorbital.claude`): what its shown texts are looked up under
    /// (`RecipeTexts`). The texts above are the recipe's own, as stored and compared.
    public var recipeID: String = ""
    /// The recipe's own translations (language → field → text), read after a language file (`RecipeTexts`).
    public var translations: [String: [String: String]] = [:]
}

public extension ModuleInfo {
    /// An app recipe as the settings see it.
    init(_ recipe: AppRecipe) {
        self.init(id: recipe.module, name: recipe.name, app: recipe.app, summary: recipe.summary, detail: recipe.detail,
                  layerID: recipe.screen?.layer, layerKey: recipe.screen?.key,
                  commands: recipe.commands.map { ModuleCommand($0.id, $0.label, symbol: $0.symbol, run: $0.run, icon: $0.icon, hint: $0.hint) },
                  blocks: recipe.blocks.map { ModuleBlock($0.kind, $0.label, symbol: $0.symbol, sizes: $0.sizes, keys: $0.keys) },
                  callsForUser: recipe.callsForUser, provider: recipe.provider, recipeID: recipe.id,
                  translations: recipe.translations)
    }
}

/// The modules of the loaded app recipes (`RecipeRegistry.current`); the built-in ones come from `Resources/Recipes/`.
/// Every lookup is nil when its recipe is not loaded.
public enum ModuleCatalog {
    /// SolidCraft's bundle id and module: its bridge settings still live in Core (a later task moves them).
    public static let solidCraftApp = "io.tangencylabs.solidcraft"

    public static let solidCraftID = "solidcraft"
    public static var solidCraft: ModuleInfo? { module(withID: solidCraftID) }

    /// Every loaded module, in the order the recipes were loaded.
    public static var all: [ModuleInfo] { RecipeRegistry.current.modules }

    public static func module(withID id: String) -> ModuleInfo? { all.first { $0.id == id } }
    public static func module(forApp bundleID: String) -> ModuleInfo? { all.first { $0.app == bundleID } }
    public static func module(withLayer id: String) -> ModuleInfo? { all.first { $0.layerID == id } }

    /// The module and command of a command id.
    public static func command(_ id: String) -> (module: ModuleInfo, command: ModuleCommand)? {
        for module in all { if let command = module.commands.first(where: { $0.id == id }) { return (module, command) } }
        return nil
    }

    public static func block(_ kind: String) -> (module: ModuleInfo, block: ModuleBlock)? {
        for module in all { if let block = module.blocks.first(where: { $0.kind == kind }) { return (module, block) } }
        return nil
    }

    // MARK: Switched off, set aside or removed

    /// A command of a recipe that is switched off, set aside (it clashes with a built-in recipe) or removed (its
    /// tombstone in `recipes.removed`): the recipe's name and the command's label (for a removed recipe, the command id).
    /// A key that names it shows it as unavailable and does nothing until the recipe is back.
    public static func switchedOffCommand(_ id: String) -> (recipe: String, label: String)? {
        RecipeRegistry.current.unavailableCommand(id)
    }

    /// A block of a recipe that is switched off, set aside or removed: the recipe's name and the block's label (for a
    /// removed recipe, the block kind).
    public static func switchedOffBlock(_ kind: String) -> (recipe: String, label: String)? {
        RecipeRegistry.current.unavailableBlock(kind)
    }

    /// "Needs the Claude recipe": what the settings say about a key whose recipe is off.
    public static func needsRecipe(_ name: String) -> String { tr("action.module.needsRecipe", "Needs the {name} recipe", ["name": name]) }
}
