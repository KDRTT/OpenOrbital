import Foundation

// The modes (contexts) the settings offer for an app (docs/history/PLAN-open-platform.md, "Contexts"): the `contexts` of the app's
// recipe (format version 2), then the modes the user has a stored screen for. No app's modes are named in code.

public enum AppModes {
    /// The mode ids the app's recipe names (none for an app whose recipe names none).
    public static func recipeModes(forApp app: String) -> [String] { recipe(forApp: app)?.contexts.map(\.id) ?? [] }

    /// The app's recipe in use.
    private static func recipe(forApp app: String) -> AppRecipe? {
        RecipeRegistry.current.recipes.lazy.compactMap(\.app).first { $0.app == app }
    }

    /// The label of a mode: the recipe's, else the mode id as it is stored.
    public static func label(_ mode: String, forApp app: String) -> String {
        if let recipe = RecipeRegistry.current.recipes.first(where: { $0.app?.app == app }), let context = recipe.app?.contexts.first(where: { $0.id == mode }) {
            return recipe.app?.shownLabel(context, shippedOnly: recipe.source == .builtIn) ?? mode      // a built-in mode's name is the app's word
        }
        return mode
    }

    /// The name an added recipe gives the mode, as its file wrote it or as a translation says it: a stranger's text, so it is
    /// never drawn as the app's own words. Nil when the name is the app's (a built-in recipe, the bare id).
    static func addedLabel(_ mode: String, forApp app: String) -> String? {
        let added = RecipeRegistry.current.recipes.first { $0.source == .user && $0.app?.app == app }?.app
        return added?.contexts.first { $0.id == mode }.flatMap { added?.shownLabel($0) }
    }

    /// The label for a sentence or a menu entry of the settings: one from an added recipe stands in quotes it can't close.
    public static func shownLabel(_ mode: String, forApp app: String) -> String {
        guard let added = addedLabel(mode, forApp: app) else { return label(mode, forApp: app) }
        return RecipeText.quote(String(added.map { "“”\"„‟".contains($0) ? "'" : $0 }))
    }

    /// The one line that says what a mode id may be (shown when one is refused).
    public static var rule: String { StageBText.text("settings.configure.addMode.rule") }
}

extension DeviceLayouts {
    /// The modes the settings offer for the app: its recipe's first (in the recipe's order), then the others it has a stored
    /// screen for (by id). Empty for an app with neither: its picker has no second level.
    public func offeredModes(forApp app: String) -> [String] {
        let named = AppModes.recipeModes(forApp: app)
        let stored = contextLayouts(forApp: app).compactMap(\.context).filter { !named.contains($0) }
        return named + stored
    }

    /// True when the mode has a screen of its own (blocks); false: the device shows the app's screen in it.
    public func modeHasScreen(_ mode: String, forApp app: String) -> Bool {
        contextLayouts.contains { $0.app == app && $0.context == mode && !$0.blocks.isEmpty }
    }

    /// Gives the mode a screen of its own, as a copy of the app's. A mode that only holds side keys keeps them. False when
    /// the id is not a mode id or the mode already has a screen.
    @discardableResult
    public mutating func makeModeScreen(_ mode: String, forApp app: String) -> Bool {
        guard !modeHasScreen(mode, forApp: app) else { return false }
        if addContext(mode, forApp: app) { return true }
        guard let index = contextLayouts.firstIndex(where: { $0.app == app && $0.context == mode }) else { return false }
        contextLayouts[index].blocks = screen(.app(app)).blocks
        return true
    }

    /// What typing a mode id in "Add a Mode…" does: makes the mode's screen (a copy of the app's) and says which scope to
    /// configure; nil for an id that is not valid (the sheet then shows `AppModes.rule`).
    public mutating func addMode(_ text: String, forApp app: String) -> LayoutScope? {
        let mode = text.trimmingCharacters(in: .whitespaces)
        guard LayoutContext.isValid(mode), !app.isEmpty, !app.contains(LayoutContext.separator) else { return nil }
        makeModeScreen(mode, forApp: app)
        return .appContext(app, context: mode)
    }
}
