import Foundation

// The review sheet's lines for app recipe format version 2 (docs/history/PLAN-open-platform.md, "Stage F contract"): what the app
// receives over the motion stream, the blocks it fills, its modes. Every sentence is the app's; labels are quoted.

extension Builder {
    /// Under "What it adds": nothing for a recipe without a part of version 2. Movement in the background has its own row
    /// among the points, so the line here says only what always holds.
    func streamFacts(_ app: AppRecipe) -> [ReviewField] {
        var fields: [ReviewField] = []
        let live = app.blocks.filter(\.live)
        if !live.isEmpty { fields.append(ReviewField(label: .addsLiveBlocks, lines: [Self.names(live.map(\.label))])) }
        if app.motion != nil {
            fields.append(ReviewField(label: .addsMotion, lines: [[.phrase(ReviewPhrase(.addsMotionInFront, ["app": appValue(app.app)]))]]))
        }
        if let team = app.team {
            fields.append(ReviewField(label: .addsTeam, lines: [[.phrase(ReviewPhrase(.addsTeamOnly, ["app": appValue(app.app), "team": .file(.value(team))]))]]))
        }
        if !app.contexts.isEmpty {
            fields.append(ReviewField(label: .addsModes, lines: [[.count(app.contexts.count)] + Self.names(app.contexts.map(\.label))]))
        }
        return fields
    }

    /// Under "What changes": the movement the app receives (new, other axes, or no more) and its modes.
    func streamChanges(_ diff: RecipeDiff, after: AppRecipe?) -> [ReviewLine] {
        var lines: [ReviewLine] = []
        if diff.motionChanged {
            if let after, after.motion != nil {
                lines.append([.phrase(ReviewPhrase(.diffMotionChanged, ["app": appValue(after.app)]))])
            } else {
                lines.append([.phrase(ReviewPhrase(.diffMotionRemoved))])
            }
        }
        if diff.contextsChanged { lines.append([.phrase(ReviewPhrase(.diffModesChanged))]) }
        if diff.teamChanged { lines.append([.phrase(ReviewPhrase(.diffTeamChanged))]) }
        return lines
    }
}
