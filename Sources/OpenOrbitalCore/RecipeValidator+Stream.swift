import Foundation

// The checks of app recipe format version 2 (docs/history/PLAN-open-platform.md, "Stage F contract"). In a version 1 file these
// fields are unknown, so they are not looked at and the file reads as it always did.

extension RecipeValidator {
    static let maxContexts = 32

    /// The newest format version of a kind. An unknown kind has version 1, so a newer file of one is still called newer.
    public static func newestVersion(ofKind kind: String?) -> Int { kind == "app" ? 2 : 1 }

    /// `motion`, `contexts` and `team`, and the refusal of `contextFrom`.
    static func readStreamFields(_ top: Fields, header: RecipeHeader) throws -> (motion: AppRecipe.Motion?, contexts: [AppRecipe.Context], team: String?) {
        guard header.formatVersion >= 2 else { return (nil, [], nil) }
        // Refused, not ignored: a later version gives it a meaning the user has to approve.
        guard top.dictionary["contextFrom"] == nil else { throw RecipeError.unknownField(top.path("contextFrom")) }

        var motion: AppRecipe.Motion?
        if let fields = try top.optionalObject("motion") {
            let axes = try StreamDecoder.axes(fields)
            guard !axes.isEmpty else { throw RecipeError.badValue(fields.path("axes"), "[]") }
            motion = AppRecipe.Motion(axes: axes, background: try fields.optionalBool("background") ?? false)
        }

        let list = try top.optionalArray("contexts") ?? []
        guard list.count <= maxContexts else { throw RecipeError.tooMany("contexts", max: maxContexts) }
        var contexts: [AppRecipe.Context] = []
        for (index, item) in list.enumerated() {
            let fields = try top.object(item, "contexts[\(index)]")
            let id = try fields.string("id")
            guard LayoutContext.isValid(id) else { throw RecipeError.badValue(fields.path("id"), id) }
            guard !contexts.contains(where: { $0.id == id }) else { throw RecipeError.duplicate(id, at: fields.path("id")) }
            contexts.append(AppRecipe.Context(id: id, label: try fields.text("label", min: 1, max: 40)))
        }
        // An Apple developer team id, as `codesign -dv` prints it after `TeamIdentifier=`.
        let team = try top.optionalString("team")
        if let team, !isTeamID(team) { throw RecipeError.badValue(top.path("team"), team) }
        return (motion, contexts, team)
    }

    /// Ten capital letters or digits.
    static func isTeamID(_ text: String) -> Bool {
        text.utf8.count == 10 && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }
    }

    /// `.stream` for `run: "stream"` in a version 2 file; nil for every other `run` (then `parseRun` reads it).
    static func streamRun(_ text: String, field: String, header: RecipeHeader, motion: AppRecipe.Motion?) throws -> AppRecipe.Run? {
        guard header.formatVersion >= 2, text == "stream" else { return nil }
        guard motion != nil else { throw RecipeError.needsMotion(at: field) }
        return .stream
    }

    static let maxAppCommands = 8

    /// A command's `appCommands`: the app's own names for it, for a grey key.
    static func readAppCommands(_ fields: Fields, header: RecipeHeader) throws -> [String] {
        guard header.formatVersion >= 2, let list = try fields.optionalArray("appCommands") else { return [] }
        guard list.count <= maxAppCommands else { throw RecipeError.tooMany(fields.path("appCommands"), max: maxAppCommands) }
        var names: [String] = []
        for value in list {
            guard let name = value as? String else { throw RecipeError.wrongType(fields.path("appCommands")) }
            guard matches(name, StreamDecoder.commandPattern) else { throw RecipeError.badValue(fields.path("appCommands"), name) }
            guard !names.contains(name) else { throw RecipeError.duplicate(name, at: fields.path("appCommands")) }
            names.append(name)
        }
        return names
    }

    /// A block's `live`. A live block has no `keys`: the app fills it.
    static func readLive(_ fields: Fields, header: RecipeHeader) throws -> Bool {
        guard header.formatVersion >= 2, try fields.optionalBool("live") == true else { return false }
        guard try fields.optionalObject("keys") == nil else {
            throw RecipeError.badBlockKeys(at: fields.path("keys"), reason: tr("error.recipe.block.liveKeys", "a live block has no keys, its app fills it"))
        }
        return true
    }
}
