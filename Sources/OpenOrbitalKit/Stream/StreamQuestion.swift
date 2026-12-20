import Foundation
import OpenOrbitalCore

/// The question about a program that wants the cap (docs/DESIGN-motion-stream.md, "The server"): its texts and the moment
/// Allow starts to work. The window (`StreamHost`) only draws it.
public struct StreamQuestion: Sendable {
    /// Allow works only this long after the question appeared, as the review sheet's confirm button: the window comes when
    /// the program chooses, and a click meant for what was under the pointer must not let a program in.
    public static let allowDelay: TimeInterval = 2

    public let offer: StreamOffer
    public let shownAt: TimeInterval

    public init(_ offer: StreamOffer, shownAt: TimeInterval) { self.offer = offer; self.shownAt = shownAt }

    public func allowWorks(at now: TimeInterval) -> Bool { now - shownAt >= Self.allowDelay }

    /// What a press does: the answer, or nil when it does nothing (Allow too early).
    public func answer(allow: Bool, at now: TimeInterval) -> Bool? { allow && !allowWorks(at: now) ? nil : allow }

    public var title: String {
        tr("menu.stream.question", "{program} wants the SpaceMouse's movement", ["program": RecipeText.quote(offer.program.name)])
    }

    /// The app it claims to be, as a claim: its signature says so, and nothing proves it.
    public var claim: String? {
        guard let app = offer.claimedApp else { return nil }
        return tr("menu.stream.claimApp", "It claims to be {app} ({identifier}). Open Orbital cannot confirm this.",
                  ["app": RecipeText.quote(offer.recipeName ?? app), "identifier": RecipeText.excerpt(app, limit: 128)])
    }

    /// The developer team Apple's certificate shows, when there is one.
    public var team: String? {
        offer.program.team.map { tr("menu.stream.team", "Signed by developer team {team}.", ["team": $0]) }
    }

    /// Exactly what it gets once allowed, one sentence for each part, the last one "It can do nothing else."
    public var gets: [String] {
        guard offer.claimedApp != nil else {
            return [tr("menu.stream.detail", "It would receive how you move the cap while no other app uses it, also when another app is in front. It can do nothing else.")]
        }
        var lines = [tr("menu.stream.getsRecipe", "If you allow it, it is treated as that app and gets what the recipe {recipe} gives it:",
                        ["recipe": RecipeText.quote(offer.recipeName ?? "")])]
        if offer.movement {
            lines.append(offer.background
                ? tr("menu.stream.getsMovementBackground", "how you move the cap, also while another app is in front")
                : tr("menu.stream.getsMovementFront", "how you move the cap while that app is in front"))
        }
        if offer.keys > 0 {
            lines.append(trPlural("menu.stream.getsKeys", count: offer.keys, one: "the presses of 1 key that runs one of its commands",
                                  other: "the presses of the keys that run its {count} commands"))
        }
        if offer.blocks > 0 {
            lines.append(trPlural("menu.stream.getsBlocks", count: offer.blocks, one: "1 block on the device's screen, filled with its own text",
                                  other: "{count} blocks on the device's screen, filled with its own text"))
        }
        if offer.modes > 0 {
            lines.append(tr("menu.stream.getsModes", "saying which of its modes it is in, so the device shows that mode's screen"))
        }
        lines.append(tr("menu.stream.nothingElse", "It can do nothing else."))
        return lines
    }

    /// What it calls itself in its hello: its own word.
    public var name: String { tr("menu.stream.claim", "It calls itself {name}.", ["name": RecipeText.quote(offer.name)]) }
    /// The program's real path, as macOS states it.
    public var path: String { RecipeText.excerpt(offer.program.path, limit: 1024) }
    public var scripts: String { tr("menu.stream.scripts", "If this program runs scripts, every script it runs receives the movement too.") }
}
