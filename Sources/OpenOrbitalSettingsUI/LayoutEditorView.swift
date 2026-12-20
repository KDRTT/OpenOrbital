import SwiftUI
import OpenOrbitalCore
import OpenOrbitalDrawing

// Screens 03 and 06 (the screen and its display keys) and 05 (side keys), for the app chosen in Configure. Every change
// goes through `DeviceLayouts` (tested); the views only show it.

extension DeviceSettingsView {
    // MARK: 03 / 06 Screen

    @ViewBuilder var screenContent: some View {
        if draft != nil {
            if pickingIcon { iconPickerPage } else { blockEditorPage }
        } else {
            screenPage
        }
    }

    @ViewBuilder private var screenPage: some View {
        if case .appContext(let app, let mode) = configure, !store.layouts.modeHasScreen(mode, forApp: app) {
            modeWithoutScreen(app: app, mode: mode)
        } else {
            ownScreenPage
        }
    }

    @ViewBuilder private var ownScreenPage: some View {
        let layouts = store.layouts
        let shown = layouts.shownScreen(configure)
        let isNew = configure.context == nil && configure.app.map { ModuleCatalog.module(forApp: $0) == nil && !layouts.hasScreen(configure) } ?? !layouts.hasScreen(.anyApp)
        scopeRows(.screen)
        Section {
            ScreenGrid(layout: shown, pinned: Set(layouts.pinned.flatMap(\.keys)), selection: screenKey, scopeApp: configure.app,
                       onSelect: { key in screenKey = screenKey == key ? nil : key },
                       onDrop: { payload, key in place(LibraryItem(payload: payload), at: key) })
            .padding(.vertical, 4)
            HStack(spacing: 14) {
                Label(tr("settings.layout.screen.pinned", "Pinned: stays in every app"), systemImage: "pin.fill")
                if !shown.doubledKeys().isEmpty {
                    Label(tr("settings.layout.screen.sameAsOther", "Same as another key"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text(isNew ? tr("settings.layout.screen.hintNew", "Empty keys do nothing and show nothing.") : tr("settings.layout.screen.hintClick", "Click a key to change it."))
            }
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        } header: {
            HStack {
                Text(tr("settings.layout.screen.header", "Screen and display keys in {scope}", ["scope": scopeName(configure)])).lineLimit(1).truncationMode(.tail)
                Spacer()
                if isNew { Text(tr("settings.layout.screen.new", "New · nothing set yet")).foregroundStyle(.secondary) }
            }
        }
        if isNew, configure.context == nil, let app = configure.app, layouts.hasScreen(.anyApp) || !(layouts.layouts.first { $0.id == LayoutStore.anyID }?.keys.isEmpty ?? true) {
            Section(tr("settings.layout.copy.header", "Start with")) {
                HStack {
                    Image(systemName: "doc.on.doc").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tr("settings.layout.copy.title", "A copy of Any Application"))
                        Text(tr("settings.layout.copy.detail", "Then change only what should differ in {app}.", ["app": Apps.name(app)])).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(tr("settings.layout.copy.button", "Copy")) { store.editLayouts { $0.copyAnyApplication(into: app) } }.buttonStyle(.borderedProminent)
                }
            }
        }
        if let key = screenKey {
            displayKeyPanel(key)
        }
        if case .app(let app) = configure { claudeScreenOptions(app) }
        blockLibrary
        if let app = configure.app, ModuleCatalog.module(forApp: app) == nil {
            Section {
                Text(tr("settings.layout.noModule", "{app} has no built-in module, so it has no live tiles. Keys send keystrokes, media keys, or commands of other apps such as Music.", ["app": Apps.name(app)]))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(Color.clear)
        } else if case .app(let app) = configure, layouts.hasStoredLayout(app), layouts.layouts.contains(where: { $0.isLayer && $0.id == layouts.screenLayoutID(configure) }) {
            Section {
                HStack {
                    Text(store.screenKey(showing: ModuleCatalog.module(forApp: app)?.layerID).map { tr("settings.layout.alsoLayer.key", "This is also the {key} screen over every app.", ["key": $0]) }
                         ?? tr("settings.layout.alsoLayer.plain", "This is also its screen over every app.")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("settings.layout.useBuiltIn", "Use the Built-in Screen")) { store.editLayouts { $0.resetScreen(configure) }; screenKey = nil }.buttonStyle(.link)
                }
            }
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private func displayKeyPanel(_ key: Int) -> some View {
        let layouts = store.layouts
        let covered = layouts.block(at: key, configure)
        let action = covered.map { $0.block.action(for: key) } ?? .builtIn
        let liveBlock = covered.flatMap { $0.block.kind == "action" ? nil : ModuleCatalog.block($0.block.kind)?.block }
        let built = covered?.block.built
        let pinned = covered?.pinned ?? false
        let sizes = layouts.sizes(ofBlockAt: key, configure)
        Section {
            if let built {
                HStack(spacing: 12) {
                    Image(nsImage: BlockArtist.previewImage(built)).resizable().interpolation(.none)
                        .frame(width: BlockArtist.size(keys: built.size).width * 0.8, height: BlockArtist.size(keys: built.size).height * 0.8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(built.name).font(.headline)
                        Text(tr("settings.layout.panel.yourBlock", "Your block · a press: {action}", ["action": Apps.describe(built.action, builtIn: tr("settings.layout.panel.nothing", "Nothing"))])).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(tr("settings.layout.panel.editBlock", "Edit Block…")) { openEditor(store.builtBlocks.first { $0.id == built.id } ?? built, isNew: false) }
                }
            }
            if sizes.count > 1, let covered {
                LabeledContent {
                    Picker(tr("settings.layout.panel.sizePicker", "Size"), selection: Binding(get: { covered.block.keys.count }, set: { size in
                        store.editLayouts { $0.resizeBlock(at: key, to: size, in: configure) }
                    })) {
                        ForEach(sizes, id: \.self) { Text(trPlural("settings.layout.panel.sizeOption", count: $0, one: "{count} key", other: "{count} keys")).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tr("settings.layout.panel.size", "Size"))
                        Text(tr("settings.layout.panel.sizeNote", "A block offers only the sizes it was made for.")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if built == nil, let covered, covered.block.keys.count > 1 || liveBlock != nil {
                Text(trPlural("settings.layout.panel.partOf", count: covered.block.keys.count,
                              one: "Part of {block} ({count} key). Choosing an action here removes the whole block.",
                              other: "Part of {block} ({count} keys). Choosing an action here removes the whole block.",
                              ["block": liveBlock.flatMap { ModuleCatalog.block($0.kind) }.map { $0.module.shownLabel($0.block) } ?? ModuleCatalog.switchedOffBlock(covered.block.kind)?.label ?? covered.block.kind]))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            KeyActionRows(action: liveBlock == nil && built == nil ? action : .builtIn, scopeApp: configure.app, forDisplayKey: true,
                          actionTitle: built.map { tr("settings.layout.panel.yourBlockTitle", "{name} (your block)", ["name": $0.name]) }
                              ?? liveBlock.flatMap { ModuleCatalog.block($0.kind) }.map { tr("settings.layout.panel.liveBlockTitle", "{label} ({module})", ["label": $0.module.shownLabel($0.block), "module": $0.module.shownName]) }
                              ?? (covered == nil ? tr("settings.layout.panel.empty", "Empty") : Apps.describe(action, builtIn: tr("settings.layout.panel.emptyBuiltIn", "Empty"))),
                          builtInLabel: tr("settings.layout.panel.emptyKey", "Empty Key"), targetApps: layouts.apps,
                          onChoose: { choice in pick(choice, displayKey: key) },
                          setAction: { new in store.editLayouts { $0.setDisplayKey(key, to: new, label: covered?.block.labels[key], in: configure) } })
            if let doubled = doubledNote(key, covered: covered) { doubled }
            if let covered, covered.block.kind == "action" {
                LabelField(label: covered.block.labels[key] ?? "", placeholder: ActionText.short(action, appName: Apps.name)) { text in
                    store.editLayouts { $0.setLabel(text, forKey: key, in: configure) }
                }
            }
            if covered != nil {
                ToggleRow(title: tr("settings.layout.panel.pin.title", "Keep on every screen"),
                          detail: tr("settings.layout.panel.pin.detail", "If on, key {key} shows this in every app, over what an app's screen has there.", ["key": String(key)]),
                          isOn: Binding(get: { pinned }, set: { on in store.editLayouts { if on { $0.pin(key, from: configure) } else { $0.unpin(key, into: configure) } } }))
                HStack {
                    Spacer()
                    Button(covered!.block.keys.count > 1 ? tr("settings.layout.panel.removeBlock", "Remove Block") : tr("settings.layout.panel.clearKey", "Clear Key")) { store.editLayouts { $0.clearDisplayKey(key, in: configure) } }
                        .buttonStyle(.link)
                }
            }
        } header: {
            if let keys = covered?.block.keys.sorted(), keys.count > 1 {
                Text(tr("settings.layout.panel.headerKeys", "Keys {first}–{last}", ["first": String(keys.first!), "last": String(keys.last!)]))
            } else {
                Text(tr("settings.layout.panel.headerKey", "Key {key}", ["key": String(key)]))
            }
        } footer: {
            if pinned { Text(tr("settings.layout.panel.pinnedFooter", "Pinned: changes here apply in every app.")) }
        }
    }

    /// "Keys 9 and 12 do the same." with a button that clears the others; nil when the key is not doubled.
    private func doubledNote(_ key: Int, covered: (block: Block, pinned: Bool)?) -> AnyView? {
        let layouts = store.layouts
        let anchor = covered.map { $0.block.kind == "action" ? key : ($0.block.keys.min() ?? key) } ?? key
        guard let others = layouts.shownScreen(configure).doubledKeys()[anchor], !others.isEmpty else { return nil }
        let pinnedKeys = Set(layouts.pinned.flatMap(\.keys))
        let clearable = others.filter { !pinnedKeys.contains($0) }
        let names = Self.keyList(others)
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            Label(trPlural("settings.layout.doubled.title", count: others.count, one: "Key {keys} does the same.", other: "Keys {keys} do the same.", ["keys": names]),
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).font(.callout)
            if !clearable.isEmpty {
                Button(trPlural("settings.layout.doubled.clear", count: clearable.count, one: "Clear Key {keys}", other: "Clear Keys {keys}", ["keys": Self.keyList(clearable)])) {
                    store.editLayouts { for other in clearable { $0.clearDisplayKey(other, in: configure) } }
                }
            }
            if clearable.count < others.count {
                Text(tr("settings.layout.doubled.pinnedNote", "A pinned key is changed under Any Application.")).font(.caption).foregroundStyle(.secondary)
            }
        })
    }

    /// "9", "9 and 12", "3, 9 and 12".
    static func keyList(_ keys: [Int]) -> String {
        let names = keys.sorted().map(String.init)
        guard names.count > 1 else { return names.first ?? "" }
        if names.count == 2 { return tr("settings.layout.keyList.two", "{first} and {second}", ["first": names[0], "second": names[1]]) }
        return tr("settings.layout.keyList.many", "{rest} and {last}", ["rest": names.dropLast().joined(separator: ", "), "last": names.last!])
    }

    /// Runs what was picked in the action menu for a display key (or a side key, `displayKey` nil).
    func pick(_ choice: ActionChoice, displayKey: Int? = nil, sideKey: String? = nil) {
        func set(_ action: Action) {
            if let key = displayKey { store.editLayouts { $0.setDisplayKey(key, to: action, in: configure) } }
            if let name = sideKey { editPageLayouts { $0.setSideKey(name, to: action, in: configure) } }
        }
        switch choice {
        case .action(let action): set(action)
        case .block(let kind, let size):
            if let key = displayKey { store.editLayouts { $0.placeBlock(kind, size: size, at: key, in: configure) } }
        case .recordKeystroke: break                                     // the panel shows the recorder
        case .openApp: if let picked = store.chooseApp(prompt: tr("settings.layout.chooseApp.prompt", "Choose")) { set(.open(picked.id)) }
        case .openLink: if let link = askForLink() { set(.open(link)) }
        }
    }

    // MARK: 05 Side keys

    /// The keys of a device whose actions are in layouts: the Enterprise's side keys, and every key of an added device.
    @ViewBuilder func keysContent(_ page: DevicePage) -> some View {
        let recipe = page.recipe, layouts = pageLayouts
        let assigned = Set(recipe.keys.filter { $0.job != .screenKey && layouts.sideKey($0.id, in: configure) != .builtIn }.map(\.id))
        let reserved = Set(recipe.keys.filter { !$0.assignable }.map(\.id))
        let drawings = recipe.drawings.map { LineArtDrawing($0, of: recipe) }
        // Keys no drawing has: an added device can come without a drawing, or with one that misses a key.
        let undrawn = recipe.keys.filter { key in !drawings.contains { $0.keys.contains { $0.id == key.id } } }
        scopeRows(.keys)
        Section {
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 6) {
                    ForEach(drawings.indices, id: \.self) { index in
                        LineArtView(drawing: drawings[index], selection: pickedKey, assigned: assigned, fixed: reserved,
                                    onSelect: { pickedKey = $0 }, onHover: { hoveredKey = $0 })
                            .frame(width: page.width(of: drawings[index]))
                    }
                    if !drawings.isEmpty {
                        Text(hoveredKey.flatMap { recipe.shownLabel(ofKey: $0) } ?? " ").font(.caption).foregroundStyle(.secondary)
                    }
                    if !undrawn.isEmpty { KeyList(recipe: recipe, keys: undrawn, selection: pickedKey, assigned: assigned) { pickedKey = $0 } }
                }
                VStack(alignment: .leading, spacing: 10) {
                    if let key = pickedKey.flatMap(recipe.key) {
                        keyPanel(key, page)
                    } else {
                        keyHint(nil, kind: .key)
                    }
                    Divider()
                    Label(tr("settings.layout.keys.blue", "Blue: set for {scope}", ["scope": scopeName(configure)]), systemImage: "square.fill").foregroundStyle(lineArtBlue)
                        .font(.caption)
                    if configure != .anyApp {
                        Text(tr("settings.layout.keys.fallbackNote", "Keys not set here use the Any Application setting.")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.vertical, 4)
        } header: {
            Text(tr("settings.layout.keys.header", "Keys in {scope}", ["scope": scopeName(configure)])).lineLimit(1)
        }
    }

    @ViewBuilder private func keyPanel(_ key: DeviceRecipe.Key, _ page: DevicePage) -> some View {
        let layouts = pageLayouts
        VStack(alignment: .leading, spacing: 2) {
            Text(page.recipe.shownLabel(ofKey: key.id) ?? key.id).font(.title3.weight(.semibold))
            Text(page.recipe.does(key)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if key.job == .screenKey, page.hasScreen {
            Label(tr("settings.layout.side.displayKeys", "Display keys are set on the Screen tab."), systemImage: "rectangle.grid.3x2").font(.callout).foregroundStyle(.secondary)
            Button(tr("settings.layout.side.openScreenTab", "Open Screen Tab")) { screenKey = key.cell; appTab = .screen }.buttonStyle(.link)
        } else if !key.assignable {
            if page.hasScreen {
                Label(tr("settings.layout.side.reserved", "Reserved: V1–V3 switch screens and Lock holds the device on an app."), systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            let effective = layouts.effectiveSideKey(key.id, in: configure)
            let builtIn = Self.defaultLabel(key)
            let title = effective.from == .anyApp && configure != .anyApp
                ? tr("settings.layout.side.fromAny", "{action} (Any Application)", ["action": Apps.describe(effective.action)])
                : Apps.describe(effective.action, builtIn: builtIn)
            KeyActionRows(action: layouts.sideKey(key.id, in: configure), scopeApp: configure.app, forDisplayKey: false,
                          actionTitle: title, builtInLabel: configure == .anyApp ? builtIn : tr("settings.layout.side.useAny", "Use the Any Application Setting"),
                          targetApps: layouts.apps,
                          onChoose: { choice in pick(choice, sideKey: key.id) },
                          setAction: { new in editPageLayouts { $0.setSideKey(key.id, to: new, in: configure) } })
            let elsewhere = layouts.sideKeyElsewhere(key.id).filter { $0.scope != configure }
            if !elsewhere.isEmpty {
                Divider()
                Text(tr("settings.layout.side.elsewhere", "This key in other apps")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(elsewhere, id: \.scope) { item in
                    HStack {
                        Text(scopeName(item.scope)).font(.caption)
                        Spacer()
                        Text(Apps.describe(item.action)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
    }

    /// "Default", or "Default (⎋)" for a key whose recipe gives it something to do.
    static func defaultLabel(_ key: DeviceRecipe.Key) -> String {
        let does: String? = switch key.defaultAction {
        case .builtIn, .nothing: nil
        case .keystroke(let text, .frontApp): KeyShortcut.symbols(text)
        case let action: Apps.describe(action)
        }
        return does.map { tr("settings.layout.side.defaultWith", "Default ({shortcut})", ["shortcut": $0]) } ?? tr("settings.layout.side.default", "Default")
    }
}

// MARK: Pieces

/// Keys as a list, for what no drawing shows.
struct KeyList: View {
    let recipe: DeviceRecipe
    let keys: [DeviceRecipe.Key]
    let selection: String?
    let assigned: Set<String>
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(keys, id: \.id) { key in
                    Button { onSelect(key.id) } label: {
                        Text(recipe.shownLabel(ofKey: key.id) ?? key.id).lineLimit(1)
                            .foregroundStyle(assigned.contains(key.id) ? lineArtBlue : Color.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 5).fill(selection == key.id ? lineArtBlue.opacity(0.22) : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == key.id ? .isSelected : [])
                }
            }
        }
        .frame(width: 220).frame(maxHeight: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Action, keystroke and "Goes to" rows for one key (display or side key).
struct KeyActionRows: View {
    /// What the scope stores for the key (`.builtIn`: nothing of its own).
    let action: Action
    let scopeApp: String?
    let forDisplayKey: Bool
    let actionTitle: String
    let builtInLabel: String?
    /// Apps a keystroke can be sent to by name.
    let targetApps: [String]
    let onChoose: (ActionChoice) -> Void
    let setAction: (Action) -> Void

    @State private var recording = false

    var body: some View {
        LabeledContent(tr("settings.layout.rows.action", "Action")) {
            ActionMenu(scopeApp: scopeApp, forDisplayKey: forDisplayKey, title: actionTitle, builtInLabel: builtInLabel) { choice in
                if choice == .recordKeystroke { recording = true } else { recording = false; onChoose(choice) }
            }
            .frame(maxWidth: 260)
        }
        if recording || isKeystroke {
            LabeledContent(tr("settings.layout.rows.keystroke", "Keystroke")) {
                KeystrokeRecorder(current: keystroke?.keys, startRecording: recording) { text in
                    recording = false
                    setAction(.keystroke(text, keystroke?.target ?? .frontApp))
                }
            }
        }
        if let keystroke {
            Picker(tr("settings.layout.rows.goesToPicker", "Goes to"), selection: Binding(get: { keystroke.target }, set: { setAction(.keystroke(keystroke.keys, $0)) })) {
                Text(tr("settings.layout.rows.frontApp", "The app in front")).tag(Target.frontApp)
                ForEach(targetApps, id: \.self) { app in Text(Apps.name(app)).tag(Target.app(app)) }
                if case .app(let other) = keystroke.target, !targetApps.contains(other) { Text(Apps.name(other)).tag(keystroke.target) }
            }
        } else if case .command(let id) = action, let module = ModuleCatalog.command(id)?.module {
            LabeledContent(tr("settings.layout.rows.goesTo", "Goes to")) { Text(module.shownName) }
            Text(tr("settings.layout.rows.commandNote", "A {name} command always goes to {name}, also when another app is in front.", ["name": module.shownName]))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var keystroke: (keys: String, target: Target)? {
        if case .keystroke(let keys, let target) = action { (keys, target) } else { nil }
    }
    private var isKeystroke: Bool { keystroke != nil }
}

/// A key's own label: typed, saved on Return or when the field loses focus.
struct LabelField: View {
    let label: String
    let placeholder: String
    let save: (String) -> Void
    @State private var text = ""

    var body: some View {
        LabeledContent(tr("settings.layout.label.row", "Label")) {
            // Counted in Unicode scalars under the text rule, as `DeviceLayouts.cleanLabel` stores it.
            FittedTextField(title: tr("settings.layout.label.field", "Label"), prompt: placeholder, limit: DeviceLayouts.labelLimit, text: $text, onSubmit: { save(text) })
        }
        .onAppear { text = label }
        .onChange(of: label) { text = $0 }
        .onDisappear { if text != label { save(text) } }
    }
}

/// The 6 × 2 display keys as the device lays them out (`ScreenLayout`: keys 100 × 68, groups at x 6 and 326), drawn
/// from the shown layout. A block is one tile over its keys.
struct ScreenGrid: View {
    let layout: OpenOrbitalCore.Layout
    let pinned: Set<Int>
    let selection: Int?
    let scopeApp: String?
    let onSelect: (Int) -> Void
    /// Something from the block library was dropped on a key (its payload, the key).
    var onDrop: ((String, Int) -> Void)?

    static let size = CGSize(width: 640, height: 150)

    static func cell(_ key: Int) -> CGRect {
        let index = key - 1
        let row = index / 6, column = index % 6
        let group = column / 3, inGroup = column % 3
        return CGRect(x: (group == 0 ? 6 : 326) + CGFloat(inGroup) * 104, y: 4 + CGFloat(row) * 74, width: 100, height: 68)
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / Self.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12 * scale).fill(Color.black.opacity(0.85))
                ForEach(1...12, id: \.self) { key in
                    if layout.block(covering: key) == nil {
                        tile(rect: Self.cell(key), scale: scale, key: key) {
                            RoundedRectangle(cornerRadius: 6 * scale).strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            Image(systemName: "plus").foregroundStyle(Color.white.opacity(0.35))
                        }
                    }
                }
                ForEach(Array(layout.blocks.enumerated()), id: \.offset) { _, block in
                    let rect = block.keys.map(Self.cell).reduce(CGRect.null) { $0.union($1) }
                    if block.kind == "action", let key = block.keys.first {
                        tile(rect: rect, scale: scale, key: key) { actionFace(block, key: key, scale: scale) }
                    } else if let built = block.built, let first = block.keys.min() {
                        // Drawn by the device's own code, at its pixels.
                        tile(rect: rect, scale: scale, key: first, keys: block.keys) {
                            Image(nsImage: BlockArtist.previewImage(built)).resizable().interpolation(.none)
                        }
                    } else if let first = block.keys.min() {
                        tile(rect: rect, scale: scale, key: first, keys: block.keys) { liveFace(block, scale: scale) }
                    }
                }
            }
        }
        .aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
        .frame(minWidth: 520, maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private func tile<Content: View>(rect: CGRect, scale: CGFloat, key: Int, keys: [Int]? = nil, @ViewBuilder content: () -> Content) -> some View {
        let all = keys ?? [key]
        let selected = selection.map(all.contains) ?? false
        let doubled = layout.doubledKeys()[all.min() ?? key] != nil
        return Button { onSelect(selection.map { all.contains($0) } == true ? selection! : key) } label: {
            ZStack { content() }
                .frame(width: rect.width * scale, height: rect.height * scale)
                .overlay(RoundedRectangle(cornerRadius: 6 * scale).strokeBorder(Color.orange.opacity(0.8), lineWidth: doubled && !selected ? 1.5 : 0))
                .overlay(RoundedRectangle(cornerRadius: 6 * scale).strokeBorder(Color.accentColor, lineWidth: selected ? 2.5 : 0))
                .overlay(alignment: .top) {
                    if doubled {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange)
                            .padding(.top, 4 * scale + 2).accessibilityLabel(tr("settings.layout.grid.sameAsOther", "Same as another key"))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if all.contains(where: pinned.contains) {
                        Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.7)).padding(6 * scale + 2)
                            .accessibilityLabel(tr("settings.layout.grid.pinned", "Pinned"))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            guard let onDrop, let provider = providers.first else { return false }
            nonisolated(unsafe) let handler = onDrop                       // only called on the main queue below
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = object as? String else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { handler(payload, key) } }
            }
            return true
        }
        .offset(x: rect.minX * scale, y: rect.minY * scale)
        .accessibilityLabel(tr("settings.layout.grid.key", "Key {key}", ["key": String(key)]))
    }

    @ViewBuilder private func actionFace(_ block: Block, key: Int, scale: CGFloat) -> some View {
        let action = block.action(for: key)
        let label = block.labels[key] ?? ActionText.short(action, appName: Apps.name)
        let app = ActionText.app(of: action)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6 * scale).fill(Color.white.opacity(action == .nothing ? 0.06 : 0.13))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: Self.symbol(action)).foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    Spacer(minLength: 0)
                    if let app, app != scopeApp { AppBadge(bundleID: app, size: 13) }
                }
                Spacer(minLength: 0)
                Text(action == .nothing ? tr("settings.layout.grid.nothing", "Nothing") : label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(2).truncationMode(.tail)
            }
            .padding(6 * scale + 2)
        }
    }

    @ViewBuilder private func liveFace(_ block: Block, scale: CGFloat) -> some View {
        let known = ModuleCatalog.block(block.kind)
        let off = known == nil ? ModuleCatalog.switchedOffBlock(block.kind) : nil       // its recipe is switched off
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6 * scale).fill(Color.white.opacity(0.10))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Image(systemName: known?.block.symbol ?? "square.dashed").foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    Spacer(minLength: 0)
                    if let app = known?.module.app, app != scopeApp { AppBadge(bundleID: app, size: 13) }
                }
                Spacer(minLength: 0)
                Text(known.map { $0.module.shownLabel($0.block) } ?? off?.label ?? block.kind).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(known?.module.shownName.uppercased() ?? off.map { ModuleCatalog.needsRecipe($0.recipe).uppercased() } ?? "").font(.system(size: 9, weight: .medium)).foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(6 * scale + 2)
        }
    }

    static func symbol(_ action: Action) -> String {
        switch action {
        case .command(let id): ModuleCatalog.command(id)?.command.symbol ?? "questionmark"
        case .keystroke: "keyboard"
        case .media(let key):
            switch key {
            case .playPause: "playpause"
            case .next: "forward.end"
            case .previous: "backward.end"
            case .volumeUp: "speaker.wave.3"
            case .volumeDown: "speaker.wave.1"
            case .mute: "speaker.slash"
            }
        case .open(let thing): thing.contains(":") ? "link" : "macwindow"
        case .showLayer: "rectangle.on.rectangle"
        case .system(let action):
            switch action {
            case .lockMac: "lock"
            case .sleepDisplay: "moon"
            case .handBack: "arrow.uturn.backward"
            }
        case .nothing: "nosign"
        case .builtIn: "circle"
        }
    }
}
