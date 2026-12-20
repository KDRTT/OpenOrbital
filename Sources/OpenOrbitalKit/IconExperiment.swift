import Foundation
import TDxNavlib

/// DEV ONLY (milestone M2): publishes one icon variant per command so a single look
/// at the display shows which formats 3DxWare draws. Enable with CSM_ICON_EXPERIMENT=1.
///
/// | Key | Command    | Variant            |
/// |-----|------------|--------------------|
/// | 1   | New chat   | PNG data, 128 px   |
/// | 2   | Sidebar    | SVG data           |
/// | 3   | Search     | PNG file path      |
/// | 4   | Send       | SVG file path      |
/// | 5   | Accept     | PNG data, 64 px    |
/// | 6   | Stop       | PNG data, 256 px   |
public enum IconExperiment {
    public static var isEnabled: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["CSM_ICON_EXPERIMENT"] == "1"   // developer only: not in a release build
        #else
        return false
        #endif
    }

    public static func commands() -> [TDxCommand] {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenOrbital/icon-experiment", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        return ClaudeCommands.all.enumerated().map { index, command in
            var data: Data?
            var path: String?
            switch index {
            case 0: data = IconRenderer.png(glyph: command.glyph, size: 128)
            case 1: data = IconRenderer.svg(glyph: command.glyph)
            case 2:
                let url = dir.appendingPathComponent("\(command.id).png")
                try? IconRenderer.png(glyph: command.glyph, size: 128)?.write(to: url)
                path = url.path
            case 3:
                let url = dir.appendingPathComponent("\(command.id).svg")
                try? IconRenderer.svg(glyph: command.glyph).write(to: url)
                path = url.path
            case 4: data = IconRenderer.png(glyph: command.glyph, size: 64)
            default: data = IconRenderer.png(glyph: command.glyph, size: 256)
            }
            return TDxCommand(identifier: command.id, label: command.label, detail: command.detail,
                              iconData: data, iconFilePath: path)
        }
    }
}
