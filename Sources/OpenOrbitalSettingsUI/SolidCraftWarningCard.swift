import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalDrawing

/// "SolidCraft is not connected" in the settings (design file, page "Device warnings", W11 dark / W12 light): a card with
/// the triangle, the problem, the fix and "Open SolidCraft". On SolidCraft's app page under the header, and on the
/// device's Device and Cap tabs. Shown while own screen mode runs, "Move SolidCraft's view" is on and SolidCraft is open
/// but not on the bridge (`SolidCraftLink.notConnected`).
struct SolidCraftWarningCard: View {
    /// Opens or brings SolidCraft forward; tests give their own.
    var open: () -> Void = { SolidCraftOpener.live.open() }
    @Environment(\.colorScheme) private var scheme

    /// Shown for this state of the link (and, on an app's page, only for SolidCraft's).
    static func shows(_ link: SolidCraftLink, app: String? = nil) -> Bool {
        link == .notConnected && (app == nil || app == SolidCraftLink.bundleID)
    }

    // The design's tokens: bg/warning, border/warning, text/warning (dark, light).
    private var background: Color { scheme == .dark ? Self.hex(0x3A2A0E) : Self.hex(0xFDF1DC) }
    private var border: Color { scheme == .dark ? Self.hex(0xF5A524) : Self.hex(0xE0921A) }
    private var warningText: NSColor { scheme == .dark ? Self.nsHex(0xF5A524) : Self.nsHex(0x8A5300) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            triangle.frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("settings.apps.solidcraft.notConnected.title", "SolidCraft is not connected"))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(nsColor: warningText))
                Text(tr("settings.apps.solidcraft.notConnected.fix", "The cap can't move SolidCraft's view. In SolidCraft, turn on Navigate with a device app on this computer (Preferences › 3D mouse › Advanced)."))
                    .font(.system(size: 12)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                Button(tr("settings.apps.solidcraft.openSolidCraft", "Open SolidCraft"), action: open)
                    .buttonStyle(.link).font(.system(size: 12))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(background))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(border, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    /// Lucide's triangle-alert, drawn by the same code as the device's icons.
    @ViewBuilder private var triangle: some View {
        if let icon = IconLibrary.current.icon(named: "triangle-alert") {
            Image(nsImage: IconArtist.image(icon, size: 24, weight: .regular, colour: warningText))
        } else {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color(nsColor: warningText))
        }
    }

    static func nsHex(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
    static func hex(_ value: Int) -> Color { Color(nsColor: nsHex(value)) }
}

/// "Open SolidCraft": launches it or brings it to the front, through macOS, without waiting for it (never blocks the main
/// thread). Open Orbital never changes SolidCraft's settings; the user turns the switch on there.
struct SolidCraftOpener: Sendable {
    /// Where SolidCraft is installed (nil: not installed).
    var locate: @Sendable (String) -> URL?
    /// Opens the app at that place.
    var launch: @Sendable (URL) -> Void

    static let live = SolidCraftOpener(
        locate: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        launch: { url in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        })

    /// True when SolidCraft was found and asked to open.
    @discardableResult
    func open() -> Bool {
        guard let url = locate(SolidCraftLink.bundleID) else { return false }
        launch(url)
        return true
    }
}
