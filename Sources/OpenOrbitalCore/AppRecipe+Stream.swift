import Foundation

// App recipe, format version 2 (docs/history/PLAN-open-platform.md, "Stage F contract"): what an app that speaks the motion stream
// adds to its recipe. `AppRecipe` holds `motion`, `contexts`, `Block.live` and `Run.stream`; a version 1 file has none.

public extension AppRecipe {
    /// The app receives the cap's movement over the stream.
    struct Motion: Hashable, Sendable {
        /// At least one, none twice, in the file's order.
        public var axes: [StreamAxis]
        /// The default of the per-app switch "Also in the background".
        public var background: Bool
        public init(axes: [StreamAxis], background: Bool = false) { self.axes = axes; self.background = background }
    }

    /// One of the app's modes: its ribbon tabs, an open sketch.
    struct Context: Hashable, Sendable {
        /// `LayoutContext.pattern`; stored in users' layouts and sent by the app.
        public var id: String
        public var label: String
        public init(id: String, label: String) { self.id = id; self.label = label }
    }

    /// True when the recipe gives its app something to say or hear over the stream: such an app may connect (step F3).
    var usesStream: Bool { motion != nil || !contexts.isEmpty || blocks.contains(where: \.live) }

    /// What a program without a recipe gets once the user approved it: the cap's movement, no keys, no blocks and no modes.
    static func approvedProgram(identifier: String, name: String) -> AppRecipe {
        AppRecipe(header: RecipeHeader(kind: "app", formatVersion: 2, id: "", name: name), app: identifier, module: "", summary: "",
                  detail: "", callsForUser: false, commands: [], blocks: [], motion: Motion(axes: StreamAxis.allCases, background: true))
    }

    /// A mode's label as shown.
    func shownLabel(_ context: Context, registry: RecipeRegistry = .current, shippedOnly: Bool = false) -> String {
        RecipeTexts.shown(context.label, recipe: id, field: "context.\(context.id).label", own: translations, registry: registry, shippedOnly: shippedOnly)
    }
}
