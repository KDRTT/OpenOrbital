import Foundation
import OpenOrbitalCore

extension ScreenRenderer {
    /// The blocks that show the note in their own tile (the Claude screens' status).
    static let noteTileKinds: Set<String> = ["claude.status", "claude.usageAndStatus"]

    /// The screen has a tile that shows the note itself; every other screen shows it in a strip (`noteBanner`).
    public static func showsNote(_ layout: Layout) -> Bool {
        layout.blocks.contains { $0.hasValidShape && noteTileKinds.contains($0.kind) }
    }
}

/// A problem the device's screen shows boldly for a few seconds, with what fixes it.
public struct ScreenWarning: Equatable, Sendable {
    public var title: String
    public var fix: String
    public init(title: String, fix: String) { self.title = title; self.fix = fix }

    /// SolidCraft is open but its "Navigate with a device app" is off, so the cap and its view keys reach nothing.
    public static var solidCraftNotConnected: ScreenWarning {
        ScreenWarning(title: tr("device.solidcraft.notConnected.title", "SolidCraft is not connected"),
                      fix: tr("device.solidcraft.notConnected.fix", "In SolidCraft, turn on Navigate with a device app (3D mouse settings)"))
    }
}
