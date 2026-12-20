import SwiftUI
import AppKit
import OpenOrbitalCore

/// What the app tells the General page about its assistants: whether it serves them, and who asked for what. The pane has
/// none of it (it only stores the switch).
@MainActor
public final class AssistantsModel: ObservableObject {
    /// The most calls the list keeps (docs/history/DESIGN-mcp.md 3.0). In memory only.
    public static let maxCalls = 50

    /// The activity list starts open (the pictures set it; nothing else does).
    nonisolated(unsafe) public static var activityOpen = false
    @Published public var state = AssistantsState.off
    /// Newest first.
    @Published public private(set) var calls: [AssistantCall] = []
    /// Proposals that wait for the user: an id and the menu's line for each.
    @Published public var proposals: [(id: String, title: String)] = []
    /// Opens a proposal's review sheet (the app sets it).
    public var review: (String) -> Void = { _ in }
    private var lastID = 0

    public init() {}

    /// The MCP helper inside an app bundle, which the user registers with an assistant (docs/history/DESIGN-mcp.md 1.1). The app
    /// never writes another app's configuration.
    public nonisolated static func helper(in app: URL) -> URL { app.appendingPathComponent("Contents/Helpers/openorbital-mcp") }

    /// An assistant used a tool. Only the tool's name and the name the assistant gives itself are kept.
    public func called(tool: String, client: String, at date: Date = Date()) {
        lastID += 1
        calls = Array(([AssistantCall(id: lastID, date: date, tool: tool, client: .client(client))] + calls).prefix(Self.maxCalls))
    }
}

/// "AI assistants" on the General page (docs/history/DESIGN-mcp.md, stage E): the switch, how to connect an assistant, and what
/// assistants asked for.
struct AssistantsSection: View {
    @ObservedObject var settings: SettingsStore
    /// Nil in the pane.
    let model: AssistantsModel?
    /// The helper in the app bundle; nil when there is none (a development build outside a bundle).
    let helper: URL?
    @State private var copied = false
    @State private var setup = AssistantSetup.initial

    var body: some View {
        Section {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    tx("general.ai.toggle")
                    caption(tr("settings.general.assistants.detail", "An assistant on this Mac can then see your devices, apps and screens, and propose recipes and screens. Nothing changes until you approve it."))
                }
                Spacer()
                Toggle(isOn: Binding(get: { settings.assistantsEnabled }, set: { settings.setAssistantsEnabled($0) })) { tx("general.ai.toggle") }
                    .labelsHidden().toggleStyle(.switch).disabled(settings.isReadOnly)
            }
            if settings.assistantsEnabled {
                if let model { StateRow(model: model); ProposalRows(model: model) }
                if let helper { connect(helper.path) }
                if let model { ActivityRows(model: model) }
            }
        } header: {
            tx("general.ai.header").font(.headline).foregroundStyle(.primary)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// The text that registers the helper with the chosen assistant, to copy.
    private func connect(_ path: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(verbatim: tr("settings.general.assistants.connect", "Connect an assistant"))
                Spacer()
                Picker(selection: $setup) {
                    ForEach(AssistantSetup.allCases) { Text(verbatim: $0.name).tag($0) }
                } label: { Text(verbatim: tr("settings.general.assistants.connect", "Connect an assistant")) }
                .labelsHidden().fixedSize()
            }
            caption(setup.file.map { tr("settings.general.assistants.addToFile", "Add this to {file}, then restart the assistant:", ["file": $0]) }
                    ?? tr("settings.general.assistants.runInTerminal", "Run this once in Terminal:"))
            HStack(alignment: .top, spacing: 8) {
                Text(verbatim: setup.text(helper: path)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .padding(8).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.05)))
                Button(copied ? tr("settings.general.assistants.copied", "Copied") : tr("settings.general.assistants.copy", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(setup.text(helper: path), forType: .string)
                    copied = true
                }
            }
            caption(tr("settings.general.assistants.chatApps", "The chat apps of ChatGPT, Grok and Gemini can't connect: they reach only servers on the internet."))
        }
        .padding(.vertical, 2)
        .onChange(of: setup) { _ in copied = false }
    }

    /// Only shown when the app cannot serve.
    private struct StateRow: View {
        @ObservedObject var model: AssistantsModel
        var body: some View {
            switch model.state {
            case .off, .serving: EmptyView()
            case .servedElsewhere: row(tr("settings.general.assistants.servedElsewhere", "Another copy of Open Orbital is connected to your assistants. Quit it, then turn this off and on again."))
            case .failed: row(tr("settings.general.assistants.failed", "Open Orbital could not open the connection for assistants. Turn this off and on again."))
            }
        }
        private func row(_ text: String) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
                Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private struct ProposalRows: View {
        @ObservedObject var model: AssistantsModel
        var body: some View {
            ForEach(model.proposals, id: \.id) { proposal in
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(verbatim: proposal.title).lineLimit(2)
                    Spacer()
                    Button(st("general.recipes.button.review")) { model.review(proposal.id) }
                }
            }
        }
    }

    private struct ActivityRows: View {
        @ObservedObject var model: AssistantsModel
        @State private var open = AssistantsModel.activityOpen
        var body: some View {
            DisclosureGroup(isExpanded: $open) {
                if model.calls.isEmpty {
                    FormNote(tr("settings.general.assistants.noActivity", "No assistant has asked for anything since Open Orbital started."))
                }
                ForEach(model.calls) { call in
                    HStack(spacing: 10) {
                        Text(verbatim: call.tool).font(.system(.callout, design: .monospaced))
                        // The name is the assistant's own claim: quoted, after the app's words.
                        (Text(verbatim: tr("settings.general.assistants.callsItself", "calls itself") + " ") + ReviewInk.file(call.client)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(verbatim: call.date.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } label: { Text(verbatim: tr("settings.general.assistants.activity", "Assistant activity")) }
        }
    }
}
