import SwiftUI
import OpenOrbitalCore

// Screen 10: special actions (hold one key, press another), for every device with a key that can be held. Pairs are chosen with two pickers:
// the settings (also in the pane) can't read the device, so "press it on the device" is a later, app-only extra.

/// A pair being added.
struct PairDraft: Equatable {
    var pair: KeyPair
    var action: Action = .media(.mute)
}

extension DeviceSettingsView {
    /// Special actions of Any Application (`app` nil: the device's pairs, as before the app bar) or of one app: Any
    /// Application's pairs (each on, or off in this app) and the app's own.
    @ViewBuilder func specialContent(_ page: DevicePage, app: String?) -> some View {
        let recipe = page.recipe
        let special = store.pairs(of: recipe)
        let hasModifiers = recipe.keys.contains { $0.modifier && $0.canHold }
        let label: (String) -> String = { recipe.shownLabel(ofKey: $0) ?? $0 }
        let quiet: (KeyPair) -> Bool = { recipe.key($0.first)?.modifier == true }
        let running = Array(special.effective(for: app).keys)
        if page.hasAppBar { specialSource(page, special, app: app) }
        if let app {
            appPairsSection(page, special, app: app)
        } else {
            anyPairsSection(page, special)
        }
        if let draft = newPair, recipe.key(draft.pair.first) != nil { newPairSection(draft, recipe, special, hasModifiers: hasModifiers, app: app) }
        Section {
            if running.contains(where: { !quiet($0) }) {
                let keys = Set(running.filter { !quiet($0) }.map { label($0.first) }).sorted()
                Label(trPlural("settings.specialActions.slowed", count: keys.count,
                               one: "{keys} is the first key of a pair, so it does its job when you let go, not when you press. The second key is never slowed.",
                               other: "{keys} are the first key of a pair, so they do their job when you let go, not when you press. The second key is never slowed.",
                               ["keys": keys.joined(separator: ", ")]),
                      systemImage: "timer").foregroundStyle(.orange)
            }
            if hasModifiers { Label(tr("settings.specialActions.tipShift", "Start a pair with Shift, Ctrl, Alt or Menu and nothing is slowed: those keys do nothing by themselves."), systemImage: "bolt")
                .foregroundStyle(.secondary) }
            Label(tr("settings.specialActions.tipLocked", "Nothing here works while the Mac is locked, and no special action can unlock it."), systemImage: "lock.shield")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .listRowBackground(Color.clear)
    }

    /// Hold first then second → what it does, with a caption under it.
    private func pairLine(_ recipe: DeviceRecipe, _ pair: KeyPair, action: Action?, caption: String?, on: Bool) -> some View {
        let label: (String) -> String = { recipe.shownLabel(ofKey: $0) ?? $0 }
        let quiet = recipe.key(pair.first)?.modifier == true
        return HStack(spacing: 8) {
            Text(tr("settings.specialActions.row.hold", "Hold")).foregroundStyle(.secondary)
            KeyChip(name: label(pair.first))
            Text(tr("settings.specialActions.row.then", "then")).foregroundStyle(.secondary)
            KeyChip(name: label(pair.second))
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 1) {
                Text(Apps.describe(action ?? .nothing)).lineLimit(1).truncationMode(.middle)
                if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            }
            .opacity(on ? 1 : 0.5)
            Spacer(minLength: 6)
            if on {
                Text(recipe.slowedNote(pair)).font(.caption.weight(.medium)).lineLimit(1).fixedSize()
                    .foregroundStyle(quiet ? Color.green : Color.orange)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill((quiet ? Color.green : Color.orange).opacity(0.15)))
            }
        }
    }

    /// Any Application's pairs: the recipe's (switched) and the user's (removed), as the device's list was before the app bar.
    @ViewBuilder private func anyPairsSection(_ page: DevicePage, _ special: DevicePairs) -> some View {
        let recipe = page.recipe
        let label: (String) -> String = { recipe.shownLabel(ofKey: $0) ?? $0 }
        let rows = special.rows
        Section {
            if rows.allSatisfy({ !$0.isOn }) {
                Text(tr("settings.specialActions.none", "No special actions are on.")).foregroundStyle(.secondary)
            }
            ForEach(rows, id: \.pair) { row in
                HStack(spacing: 8) {
                    pairLine(recipe, row.pair, action: row.action ?? special.defaults[row.pair],
                             caption: row.isDefault ? tr("settings.specialActions.row.default", "Default") : nil, on: row.isOn)
                    if row.isDefault {
                        Toggle("", isOn: Binding(get: { row.isOn }, set: { on in
                            store.editPairs(of: recipe) { $0.set(on ? special.defaults[row.pair] : nil, for: row.pair) }
                        }))
                        .labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(tr("settings.specialActions.row.switchLabel", "{first} then {second}", ["first": label(row.pair.first), "second": label(row.pair.second)]))
                    } else {
                        Button { store.editPairs(of: recipe) { $0.set(nil, for: row.pair) } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help(tr("settings.specialActions.row.removeHelp", "Remove this special action"))
                            .accessibilityLabel(tr("settings.specialActions.row.removeLabel", "Remove {first} then {second}", ["first": label(row.pair.first), "second": label(row.pair.second)]))
                    }
                }
            }
            if newPair == nil {
                HStack {
                    Button { newPair = recipe.newPair.map { PairDraft(pair: $0) } } label: { Label(tr("settings.specialActions.add", "Add Special Action…"), systemImage: "plus") }.buttonStyle(.link)
                    Spacer()
                    if special.differsFromDefaults {
                        Button(tr("settings.specialActions.restore", "Restore Defaults")) { store.editPairs(of: recipe) { $0 = DevicePairs(recipe: recipe) } }.buttonStyle(.link)
                    }
                }
            }
        } header: {
            Text(tr("settings.specialActions.header", "Special actions"))
        } footer: {
            FormNote(page.hasAppBar ? tr("settings.specialActions.footerAny", "Hold one key, press another. They work in every app that doesn't change them, and come before an app's own keys.")
                                    : tr("settings.specialActions.footer", "Hold one key, press another. They work in every app and come before an app's own keys."))
        }
    }

    /// One app's pairs (A04): Any Application's, each switched on or off for the app, then the app's own, which can go.
    @ViewBuilder private func appPairsSection(_ page: DevicePage, _ special: DevicePairs, app: String) -> some View {
        let recipe = page.recipe
        let name = Apps.name(app)
        let label: (String) -> String = { recipe.shownLabel(ofKey: $0) ?? $0 }
        Section {
            ForEach(special.appRows(app), id: \.pair) { row in
                HStack(spacing: 8) {
                    let caption = switch row.source {
                    case .fromAny: tr("settings.specialActions.row.fromAny", "From Any Application")
                    case .offHere: tr("settings.specialActions.row.offHere", "Off in {app}", ["app": name])
                    case .onlyHere: tr("settings.specialActions.row.onlyHere", "Only in {app}", ["app": name])
                    }
                    pairLine(recipe, row.pair, action: row.action ?? special.actions[row.pair], caption: caption, on: row.action != nil)
                    if special.actions[row.pair] != nil {
                        Toggle("", isOn: Binding(get: { row.action != nil }, set: { on in
                            store.editPairs(of: recipe) { $0.setApp(on ? nil : .nothing, for: row.pair, app: app) }
                        }))
                        .labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(tr("settings.specialActions.row.switchLabel", "{first} then {second}", ["first": label(row.pair.first), "second": label(row.pair.second)]))
                    } else {
                        Button { store.editPairs(of: recipe) { $0.setApp(nil, for: row.pair, app: app) } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help(tr("settings.specialActions.row.removeHelp", "Remove this special action"))
                            .accessibilityLabel(tr("settings.specialActions.row.removeLabel", "Remove {first} then {second}", ["first": label(row.pair.first), "second": label(row.pair.second)]))
                    }
                }
            }
            if newPair == nil {
                Button { newPair = recipe.newPair.map { PairDraft(pair: $0) } } label: { Label(tr("settings.specialActions.add", "Add Special Action…"), systemImage: "plus") }.buttonStyle(.link)
            }
        } header: {
            Text(tr("settings.specialActions.header", "Special actions"))
        } footer: {
            FormNote(tr("settings.specialActions.footerApp", "Hold one key, press another. These work while {app} is in front and come before its own keys.", ["app": name]))
        }
    }

    /// The Special segment's first line: Any Application's, or how much the app changed, with Reset All….
    @ViewBuilder private func specialSource(_ page: DevicePage, _ special: DevicePairs, app: String?) -> some View {
        Section {
            if let app {
                let name = Apps.name(app)
                let count = special.appActions(app).count
                if count == 0 {
                    SourceLine(symbol: "arrow.turn.down.right", title: tr("settings.apps.source.special.inherited", "{app} uses Any Application's special actions", ["app": name]),
                               detail: tr("settings.apps.source.special.inheritedDetail", "Turn one off for {app}, or add one that works only in {app}.", ["app": name]))
                } else {
                    SourceLine(symbol: "square.stack.3d.up", title: trPlural("settings.apps.source.special.some", count: count,
                                                                             one: "{count} special action changed for {app}", other: "{count} special actions changed for {app}", ["app": name]),
                               detail: tr("settings.apps.source.special.someDetail", "The others come from Any Application."),
                               button: (tr("settings.apps.reset.specialButton", "Reset All…"), { resettingSpecial = app }))
                    .modifier(ResetSpecialAlert(view: self, recipe: page.recipe, app: app))
                }
            } else {
                SourceLine(symbol: "square.grid.2x2", title: tr("settings.apps.source.anyApp.special", "Every app uses these unless it changes them"),
                           detail: usedBy(listedApps(page).filter { special.appActions($0).isEmpty }))
            }
        }
    }

    /// "Used by Claude, Music and Xcode"; nil for no app.
    func usedBy(_ apps: [String]) -> String? {
        guard !apps.isEmpty else { return nil }
        let names = apps.map(Apps.name)
        let list = names.count == 1 ? names[0] : names.count == 2
            ? tr("settings.layout.keyList.two", "{first} and {second}", ["first": names[0], "second": names[1]])
            : tr("settings.layout.keyList.many", "{rest} and {last}", ["rest": names.dropLast().joined(separator: ", "), "last": names.last!])
        return tr("settings.apps.source.usedBy", "Used by {apps}", ["apps": list])
    }

    @ViewBuilder private func newPairSection(_ draft: PairDraft, _ recipe: DeviceRecipe, _ special: DevicePairs, hasModifiers: Bool, app: String?) -> some View {
        let pair = draft.pair
        let own = app.map { special.appActions($0)[pair] != nil } ?? false
        let problem = own ? tr("action.special.problem.duplicate", "{first} then {second} is already in the list.",
                               ["first": recipe.shownLabel(ofKey: pair.first) ?? pair.first, "second": recipe.shownLabel(ofKey: pair.second) ?? pair.second])
                          : recipe.problem(adding: pair, to: special)
        let first = recipe.shownLabel(ofKey: pair.first) ?? pair.first
        Section {
            Picker(tr("settings.specialActions.new.first", "First key (hold)"), selection: Binding(get: { pair.first }, set: { newPair?.pair.first = $0 })) {
                ForEach(special.firstKeys, id: \.id) { key in Text(recipe.shownLabel(ofKey: key.id) ?? key.id).tag(key.id) }
            }
            Picker(tr("settings.specialActions.new.second", "Second key (press)"), selection: Binding(get: { pair.second }, set: { newPair?.pair.second = $0 })) {
                ForEach(recipe.keys.filter { $0.id != pair.first }, id: \.id) { key in Text(recipe.shownLabel(ofKey: key.id) ?? key.id).tag(key.id) }
            }
            LabeledContent(tr("settings.specialActions.new.does", "Does")) {
                ActionMenu(scopeApp: nil, forDisplayKey: false, title: Apps.describe(draft.action), builtInLabel: nil) { choice in
                    switch choice {
                    case .action(let action): newPair?.action = action
                    case .openApp: if let picked = store.chooseApp(prompt: tr("settings.specialActions.new.choose", "Choose")) { newPair?.action = .open(picked.id) }
                    case .openLink: if let link = askForLink() { newPair?.action = .open(link) }
                    case .recordKeystroke, .block: break
                    }
                }
                .frame(maxWidth: 260)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(recipe.key(pair.first)?.modifier == true ? tr("settings.specialActions.new.noSlow", "No key slowed: {key} does nothing by itself.", ["key": first])
                                                  : tr("settings.specialActions.new.slow", "{key} will do its own job when you let go of it, not when you press it.", ["key": first]))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(tr("common.cancel", "Cancel")) { newPair = nil }.keyboardShortcut(.cancelAction)
                Button(tr("common.add", "Add")) {
                    store.editPairs(of: recipe) { if let app { $0.setApp(draft.action, for: pair, app: app) } else { $0.set(draft.action, for: pair) } }
                    newPair = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil || draft.action == .nothing)
            }
        } header: {
            Text(tr("settings.specialActions.new.header", "New special action"))
        } footer: {
            if hasModifiers { FormNote(tr("settings.specialActions.new.footer", "Shift, Ctrl, Alt and Menu are best as the first key: they do nothing by themselves, so no key is slowed. Keys the device can't report while another is down (11, 12, Enter, Delete, Tab, Space, V1–V3) and keys that act while held (T/B, F/BK, R/L) can't be first.")) }
        }
    }
}

struct KeyChip: View {
    let name: String
    var body: some View {
        Text(name.uppercased()).font(.caption2.weight(.semibold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.18)))
    }
}

/// "Reset All…" of an app's special actions: asks first, then the app's own pairs go. Apart, so it names only texts an added
/// language file can't change (`GuardedTexts`).
struct ResetSpecialAlert: ViewModifier {
    let view: DeviceSettingsView
    let recipe: DeviceRecipe
    let app: String

    func body(content: Content) -> some View {
        let name = Apps.name(app)
        content.alert(tr("settings.apps.reset.specialTitle", "Reset {app}'s special actions?", ["app": name]),
                      isPresented: Binding(get: { view.resettingSpecial == app }, set: { if !$0 { view.resettingSpecial = nil } })) {
            Button(tr("common.cancel", "Cancel"), role: .cancel) { view.resettingSpecial = nil }
            Button(tr("settings.apps.reset.confirm", "Reset"), role: .destructive) {
                view.store.editPairs(of: recipe) { $0.resetApp(app) }
                view.resettingSpecial = nil
            }
        } message: {
            Text(tr("settings.apps.reset.specialMessage", "{app} then uses Any Application's special actions.", ["app": name]))
        }
    }
}
