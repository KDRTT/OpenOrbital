import SwiftUI
import OpenOrbitalCore

// The Configure picker's second level (frames C01 and C02): an app with modes opens a submenu ("All modes", then one entry per
// mode, "Add a Mode…"), and a mode without a screen of its own shows the app's screen dimmed with one button. Every change goes
// through `DeviceLayouts` (`AppModes.swift`, tested); every text comes from the texts' table.

extension DeviceSettingsView {
    /// The second level for an app: "All modes" (the app's own screen), one entry per mode, "Add a Mode…".
    @ViewBuilder func modeMenu(_ app: String, _ modes: [String]) -> some View {
        Section(st("settings.configure.modes.section")) {
            Toggle(isOn: choosing(.app(app))) { Text(verbatim: st("settings.configure.allModes")) }
            Divider()
            ForEach(modes, id: \.self) { mode in
                let detail = pageLayouts.modeHasScreen(mode, forApp: app)
                    ? st("settings.configure.mode.own")
                    : StageBText.text("settings.configure.mode.usesApp", ["app": Apps.name(app)])
                Toggle(isOn: choosing(.appContext(app, context: mode))) {
                    Text(verbatim: AppModes.shownLabel(mode, forApp: app) + "  ·  " + detail)
                }
            }
        }
        Divider()
        Button(st("settings.configure.addMode")) { addingModeTo = app }
    }

    private func choosing(_ scope: LayoutScope) -> Binding<Bool> {
        Binding(get: { configure == scope }, set: { _ in configure = scope })
    }

    /// The Screen tab for a mode that has no screen of its own: the notice with its one button, then the app's screen dimmed.
    @ViewBuilder func modeWithoutScreen(app: String, mode: String) -> some View {
        let names = ["app": Apps.name(app), "mode": AppModes.shownLabel(mode, forApp: app)]
        scopeRows(.screen)
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: StageBText.text("settings.configure.noScreen.title", names)).font(.headline)
                    Text(verbatim: StageBText.text("settings.configure.noScreen.detail", names))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(st("settings.configure.noScreen.button")) { store.editLayouts { $0.makeModeScreen(mode, forApp: app) } }
                }
                Spacer(minLength: 0)
            }
        } header: {
            Text(verbatim: StageBText.text("settings.configure.appAndMode", names)).lineLimit(1).truncationMode(.tail)
        }
        Section {
            ScreenGrid(layout: store.layouts.shownScreen(.app(app)), pinned: Set(store.layouts.pinned.flatMap(\.keys)),
                       selection: nil, scopeApp: app, onSelect: { _ in }, onDrop: { _, _ in })
                .padding(.vertical, 4)
                .opacity(0.45)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Text(verbatim: StageBText.text("settings.configure.referenceCaption", names))
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }

}

/// An app's id as something a sheet can be shown for.
struct ModeSheetApp: Identifiable { let app: String; var id: String { app } }

/// "Add a Mode…": the user types the mode id; one that is not valid shows the rule in one line.
struct AddModeSheet: View {
    let app: String
    /// Adds the mode and chooses it; false for an id that is not valid.
    let add: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: StageBText.text("settings.configure.addMode.title", ["app": Apps.name(app)])).font(.headline)
            Text(verbatim: StageBText.text("settings.configure.addMode.detail", ["app": Apps.name(app)]))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField(st("settings.configure.addMode.field"), text: $text, prompt: Text(verbatim: st("settings.configure.addMode.placeholder")))
                .onSubmit(submit)
                .onChange(of: text) { _ in refused = false }
            if refused {
                Text(verbatim: AppModes.rule).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(st("common.button.cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(st("settings.configure.addMode.button"), action: submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func submit() {
        if add(text) { dismiss() } else { refused = true }
    }
}
