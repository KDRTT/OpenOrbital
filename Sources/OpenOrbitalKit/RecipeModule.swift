import Foundation
import OpenOrbitalDrawing

/// How a recipe's command looks on a display key: a built block (what `BlockArtist` draws, as the editor's preview does),
/// and the shortcut shown small in its top right corner.
public struct RecipeKey: Hashable, Sendable {
    public var face: BuiltBlock
    public var hint: String?
    public init(face: BuiltBlock, hint: String? = nil) { self.face = face; self.hint = hint }

    /// The colour of a recipe's keys: the screen's accent, as on the other keys' tiles (a recipe has no colour of its own).
    public static let accent = BlockColour.orange

    /// The key of a command: the icon the recipe names (built in, or `<prefix>.<name>` of an icon set in use), else its
    /// hint as text, else its label alone; the label below. An icon this version does not have, or of a set that is not
    /// loaded, counts as none.
    public static func make(_ command: AppRecipe.Command, colour: BlockColour = accent, icons: IconLibrary = .current) -> RecipeKey {
        var face = BuiltBlock(id: command.id, name: command.label, size: 1, icon: .none, iconWeight: .regular, iconSize: 22,
                              iconColour: colour, textSize: .medium, textBold: true, textPlace: .below, textColour: .white,
                              background: .tileGrey, outline: 0, outlineColour: colour, corners: 8, action: .command(command.id),
                              pressedLook: .fill)
        face.label = command.label                  // after `init`: a recipe's label may be longer than a built block's
        if let icon = command.icon, icons.icon(named: icon) != nil {
            face.icon = .line(icon)
            return RecipeKey(face: face, hint: command.hint)
        }
        if let hint = command.hint {
            face.icon = .letters(hint)              // after `init`: a hint has up to 6 characters; the artist fits it
            return RecipeKey(face: face)
        }
        face.textPlace = .textOnly
        return RecipeKey(face: face)
    }
}

extension Block {
    /// The command of each of this block's keys, from a recipe block's `keys` (for each size, the commands in reading
    /// order); nil when the block's size has none.
    func commands(from keys: [Int: [String]]) -> [Int: String]? {
        guard let ids = keys[self.keys.count], ids.count == self.keys.count else { return nil }
        // Reading order: the top row of a group first (1 2 3, then 7 8 9).
        return Dictionary(uniqueKeysWithValues: zip(self.keys.sorted(), ids))
    }
}

/// The generic module for app recipes (docs/history/DESIGN-stage-B.md, step B5): it runs and draws what a recipe describes
/// completely, so a recipe someone adds works without code. It serves every recipe in use, whatever its provider: each
/// command whose `run` is an action goes through the controller's `perform`, the same code that runs an action the user put
/// on a key, and each block with `keys` is drawn as one tile per key. A provider runs only its `provider` commands and
/// draws its own live blocks; a provider that has its `provider` commands drawn from the recipe (SolidCraft) also gives
/// the keys their look. A `provider` command whose provider is not in this build is drawn and does nothing. It names no
/// app: everything comes from the registry. A key runs what it shows: the module keeps one snapshot of the recipes, the
/// screen draws from it and a press resolves from it, and a press for a recipe no longer in use runs nothing.
@MainActor
final class RecipeModule: OwnModule {
    private unowned let host: StandaloneController

    /// One command as the screen shows it: what it runs, and the recipe it belongs to.
    struct Entry: Equatable {
        var run: AppRecipe.Run
        var recipeID: String
        var recipeName: String
        /// The recipe's app (bundle id).
        var app: String
    }

    /// What the module serves, taken from the registry at one moment.
    struct Snapshot: Equatable {
        var commands: [String: Entry] = [:]
        var keys: [String: RecipeKey] = [:]
        var blocks: [String: (keys: [Int: [String]], recipeID: String, recipeName: String)] = [:]
        /// The blocks their app fills over the motion stream, by kind: the label shown while it says nothing.
        var live: [String: String] = [:]
        var isEmpty: Bool { keys.isEmpty && blocks.isEmpty && live.isEmpty }

        static func == (a: Snapshot, b: Snapshot) -> Bool {
            a.commands == b.commands && a.keys == b.keys && a.blocks.mapValues(\.keys) == b.blocks.mapValues(\.keys) && a.live == b.live
        }
    }

    private var snapshot = Snapshot()

    init(host: StandaloneController) { self.host = host }

    /// What the module serves from the recipes in use, given the controller's modules: every action command, every
    /// `provider` command whose provider has no module here or has its commands drawn from the recipe, and every block
    /// with `keys`. Labels, hints and recipe names as shown (`RecipeTexts`); ids and what runs stay the recipe's.
    static func snapshot(of registry: RecipeRegistry, modules: [OwnModule]) -> Snapshot {
        var out = Snapshot()
        let icons = IconLibrary(sets: registry.iconSets)
        for recipe in registry.recipes {
            guard let app = recipe.app else { continue }
            let name = app.shownName(registry: registry)
            let provider = app.provider.flatMap { name in modules.first { $0.provider == name } }
            for command in app.commands {
                if case .provider = command.run, let provider, !provider.recipeDrawsProviderCommands { continue }
                var key = RecipeKey.make(app.shownCommand(command, registry: registry), icons: icons)
                provider?.styleRecipeKey(command, &key)
                out.keys[command.id] = key
                out.commands[command.id] = Entry(run: command.run, recipeID: app.id, recipeName: name, app: app.app)
            }
            for block in app.blocks { if let keys = block.keys { out.blocks[block.kind] = (keys, app.id, name) } }
            for block in app.blocks where block.live { out.live[block.kind] = app.shownLabel(block, registry: registry) }
        }
        return out
    }

    /// The recipes changed (or a provider came or went, or a provider's look changed): a new snapshot, and the screen
    /// follows it.
    func refresh() {
        snapshot = Self.snapshot(of: host.registry, modules: host.modules)
        if host.state.recipeKeys != snapshot.keys { host.state.recipeKeys = snapshot.keys }
        let blocks = snapshot.blocks.mapValues(\.keys)
        if host.state.recipeBlocks != blocks { host.state.recipeBlocks = blocks }
        if host.state.liveBlocks != snapshot.live { host.state.liveBlocks = snapshot.live }
    }

    /// The module goes (no recipe left for it) or own mode ends: nothing of it stays on the screen.
    func stop() {
        snapshot = Snapshot()
        host.state.recipeKeys = [:]
        host.state.recipeBlocks = [:]
        host.state.liveBlocks = [:]
    }

    /// False, with the screen's note, when the recipe a key shows is no longer loaded and in use (the registry changed
    /// and this module has not heard of it yet).
    private func inUse(_ recipeID: String, name: String) -> Bool {
        if host.registry.recipes.contains(where: { $0.id == recipeID }) { return true }
        host.state.note = ModuleCatalog.needsRecipe(name)
        return false
    }

    /// A command as the screen shows it. An action runs through the controller's `perform`; a `provider` command is left
    /// to its provider (asked before this module), or to nobody when this build does not have it (the controller then
    /// says so). Nothing runs for a recipe no longer in use.
    func run(command id: String) -> Bool {
        guard let entry = snapshot.commands[id] else { return false }
        guard inUse(entry.recipeID, name: entry.recipeName) else { return true }
        if case .stream = entry.run {
            // To the app over the stream: down now, up when the key comes up.
            if host.stream?.press(id, app: entry.app, holder: host.holder) == true { return true }
            host.state.note = tr("device.stream.note.notConnected", "{app} is not connected", ["app": entry.recipeName])
            return true
        }
        guard case .action(let action) = entry.run else { return false }
        host.perform(action, named: true)
        return true
    }

    /// A key of a recipe's block of commands, as the screen shows it: that key's command, as if the key had it alone.
    func blockKeyPressed(_ block: Block, key: Int) -> Bool {
        guard let entry = snapshot.blocks[block.kind] else { return false }
        if inUse(entry.recipeID, name: entry.recipeName), let id = block.commands(from: entry.keys)?[key] { host.perform(.command(id)) }
        return true
    }
}
