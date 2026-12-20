import SwiftUI
import OpenOrbitalCore
import OpenOrbitalDrawing

/// The About window (menu bar: About Open Orbital): version, the "not affiliated" line, and the licences of what ships
/// inside, Lucide's LICENSE whole. The settings show the licence part too (the icon picker's licence link), so the pane
/// has it as well.
public struct AboutView: View {
    /// True for a build made without the 3DxWare driver (a developer build): the window says so.
    let isStubBuild: Bool

    public init(isStubBuild: Bool = false) { self.isStubBuild = isStubBuild }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? tr("settings.about.developmentBuild", "development build")
        return (info?["CFBundleVersion"] as? String).map { "\(short) (\($0))" } ?? short
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage()).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Open Orbital").font(.title2.weight(.semibold))
                    Text(tr("settings.about.version", "Version {version}", ["version": Self.version])).foregroundStyle(.secondary)
                    Text(tr("settings.about.notAffiliated", "Not affiliated with Anthropic, 3Dconnexion or Apple.")).font(.callout).foregroundStyle(.secondary)
                    if isStubBuild {
                        Text(tr("settings.about.stubBuild", "Developer build without the 3DxWare driver: 3DxWare mode is not available."))
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            LicencesView()
        }
        .padding(20)
        .frame(minWidth: 520, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The licences of what ships inside the app: Open Orbital's notice and Lucide's LICENSE, whole.
public struct LicencesView: View {
    public init() {}

    static var notice: String {
        Resources.url("NOTICE", "").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !Self.notice.isEmpty {
                    Text(Self.notice).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Divider()
                }
                Text(tr("settings.about.iconsHeading", "Icons: Lucide {version}", ["version": IconSet.lucide.version])).font(.headline)
                Text(tr("settings.about.iconsNote", "The block editor's built-in line icons. No brand logos are included. Lucide's licence, as it ships:"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(IconSet.licenseText.isEmpty ? tr("settings.about.licenceMissing", "The licence file is missing from this build.") : IconSet.licenseText)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(tr("settings.about.licenceLabel", "Lucide licence"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }
}
