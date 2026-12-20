import SwiftUI
import OpenOrbitalCore
import OpenOrbitalDrawing

// Screen 11: the block editor. Everything is shown on a draft; Save puts it in the library (and on every screen that has
// a copy). The preview is drawn by the device's own code (`BlockArtist`) at the device's pixels, in 16-bit colour.

extension DeviceSettingsView {
    @ViewBuilder var blockEditorPage: some View {
        if let draft {
            Section {
                HStack {
                    Button { closeEditor() } label: { Label(tr("settings.blockEditor.back", "Blocks"), systemImage: "chevron.left") }.buttonStyle(.link)
                    Spacer()
                    Button(tr("common.cancel", "Cancel")) { closeEditor() }.keyboardShortcut(.cancelAction)
                    Button(tr("settings.blockEditor.save", "Save Block")) { saveDraft() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text(draftIsNew ? tr("settings.blockEditor.titleNew", "New block") : tr("settings.blockEditor.titleEdit", "Edit block")).font(.title2.weight(.semibold))
                LabeledContent(tr("settings.blockEditor.name", "Name")) {
                    FittedTextField(title: tr("settings.blockEditor.name", "Name"), prompt: tr("settings.blockEditor.namePrompt", "Name in the library"), limit: LayoutValidator.builtNameLimit,
                                    text: Binding(get: { draft.name }, set: { self.draft?.name = $0 }), width: 220)
                }
                Picker(tr("settings.blockEditor.for", "For"), selection: draftBinding(\.app)) {
                    Text(tr("settings.blockEditor.anyApp", "Any App")).tag(String?.none)
                    ForEach(store.layouts.apps, id: \.self) { app in Text(Apps.name(app)).tag(String?.some(app)) }
                    if let app = draft.app, !store.layouts.apps.contains(app) { Text(Apps.name(app)).tag(String?.some(app)) }
                }
                LabeledContent(tr("settings.blockEditor.size", "Size")) {
                    Picker(tr("settings.blockEditor.size", "Size"), selection: draftBinding(\.size)) {
                        ForEach(BuiltBlock.sizes, id: \.self) {
                            Text(trPlural("settings.blockEditor.sizeKeys", count: $0, one: "{count} key", other: "{count} keys", [:])).tag($0)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            Section {
                BlockPreview(block: draft)
            } footer: {
                FormNote(tr("settings.blockEditor.previewNote", "The preview is drawn by the same code as the device screen (640 × 150, 16-bit colour), so thin lines and small text look here as they will there."))
            }
            Section(tr("settings.blockEditor.icon.section", "Icon")) {
                LabeledContent(tr("settings.blockEditor.icon.label", "Icon")) {
                    HStack(spacing: 8) {
                        IconWell(icon: draft.icon, colour: draft.iconColour, weight: draft.iconWeight)
                        Button(iconTitle(draft.icon)) { pickingIcon = true }
                    }
                }
                if case .letters(let letters) = draft.icon {
                    LabeledContent(tr("settings.blockEditor.letters", "Letters")) {
                        FittedTextField(title: tr("settings.blockEditor.letters", "Letters"), prompt: "", limit: LayoutValidator.lettersLimit,
                                        text: Binding(get: { letters }, set: { self.draft?.icon = .letters($0); self.draft?.clamp() }), width: 80)
                    }
                }
                Picker(tr("settings.blockEditor.weight", "Line weight"), selection: draftBinding(\.iconWeight)) {
                    Text(tr("settings.blockEditor.weight.thin", "Thin")).tag(LineWeight.thin)
                    Text(tr("settings.blockEditor.weight.regular", "Regular")).tag(LineWeight.regular)
                    Text(tr("settings.blockEditor.weight.bold", "Bold")).tag(LineWeight.bold)
                }
                .pickerStyle(.segmented)
                LabeledContent(tr("settings.blockEditor.icon.size", "Size")) {
                    HStack {
                        Slider(value: rounded(\.iconSize, to: 2), in: BuiltBlock.iconSizes).frame(maxWidth: 200)
                        Text(tr("settings.blockEditor.pixels", "{value} px", ["value": String(Int(draft.iconSize))])).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                    }
                }
                SwatchRow(title: tr("settings.blockEditor.icon.colour", "Colour"), colours: BlockColour.bright, value: draftBinding(\.iconColour))
            }
            Section(tr("settings.blockEditor.text.section", "Text")) {
                LabeledContent(tr("settings.blockEditor.label", "Label")) {
                    FittedTextField(title: tr("settings.blockEditor.label", "Label"), prompt: tr("settings.blockEditor.labelPrompt", "Shown on the key"), limit: BuiltBlock.labelLimit,
                                    text: Binding(get: { draft.label }, set: { self.draft?.label = $0 }))
                }
                LabeledContent(tr("settings.blockEditor.textSizeWeight", "Size and weight")) {
                    HStack {
                        Picker(tr("settings.blockEditor.textSize", "Size"), selection: draftBinding(\.textSize)) {
                            Text(tr("settings.blockEditor.textSize.small", "S")).tag(TextSize.small)
                            Text(tr("settings.blockEditor.textSize.medium", "M")).tag(TextSize.medium)
                            Text(tr("settings.blockEditor.textSize.large", "L")).tag(TextSize.large)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        Picker(tr("settings.blockEditor.textWeight", "Weight"), selection: draftBinding(\.textBold)) {
                            Text(tr("settings.blockEditor.textWeight.regular", "Regular")).tag(false)
                            Text(tr("settings.blockEditor.textWeight.bold", "Bold")).tag(true)
                        }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
                Picker(tr("settings.blockEditor.place", "Place"), selection: draftBinding(\.textPlace)) {
                    Text(tr("settings.blockEditor.place.below", "Below")).tag(TextPlace.below)
                    Text(tr("settings.blockEditor.place.beside", "Beside")).tag(TextPlace.beside)
                    Text(tr("settings.blockEditor.place.textOnly", "Text only")).tag(TextPlace.textOnly)
                }
                .pickerStyle(.segmented)
                SwatchRow(title: tr("settings.blockEditor.text.colour", "Colour"), colours: BlockColour.bright, value: draftBinding(\.textColour))
            }
            Section(tr("settings.blockEditor.tile.section", "Tile")) {
                SwatchRow(title: tr("settings.blockEditor.background", "Background"), colours: BlockColour.dark, value: draftBinding(\.background))
                Picker(tr("settings.blockEditor.outline", "Outline"), selection: draftBinding(\.outline)) {
                    Text(tr("common.none", "None")).tag(0)
                    Text(verbatim: "1").tag(1); Text(verbatim: "2").tag(2); Text(verbatim: "3").tag(3)
                }
                .pickerStyle(.segmented)
                if draft.outline > 0 { SwatchRow(title: tr("settings.blockEditor.outlineColour", "Outline colour"), colours: BlockColour.bright, value: draftBinding(\.outlineColour)) }
                LabeledContent(tr("settings.blockEditor.corners", "Corners")) {
                    HStack {
                        Slider(value: rounded(\.corners, to: 1), in: BuiltBlock.cornerRange).frame(maxWidth: 200)
                        Text(tr("settings.blockEditor.pixels", "{value} px", ["value": String(Int(draft.corners))])).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle(tr("settings.blockEditor.pulse", "Pulse"), isOn: draftBinding(\.pulse))
                if draft.pulse, pulseIsFull(draft) {
                    FormNote(tr("settings.blockEditor.pulseFull", "This screen already has two pulsing tiles. Only the first two of a screen pulse: here this one stays in its brighter colour, and a saved file keeps the pulse of those two only."))
                }
                FormNote(tr("settings.blockEditor.pulseNote", "The tile breathes slowly toward its icon colour, to draw the eye. At most two tiles of a screen pulse; with Reduce motion on, the brighter colour stays. The preview shows the brighter colour."))
            }
            Section {
                KeyActionRows(action: draft.action, scopeApp: draft.app, forDisplayKey: false,
                              actionTitle: Apps.describe(draft.action, builtIn: tr("settings.blockEditor.actionNothing", "Nothing")), builtInLabel: nil,
                              targetApps: store.layouts.apps,
                              onChoose: { choice in pickForDraft(choice) },
                              setAction: { self.draft?.action = $0 })
                Picker(tr("settings.blockEditor.pressedLook", "Pressed look"), selection: draftBinding(\.pressedLook)) {
                    Text(tr("settings.blockEditor.pressedLook.fill", "Fill")).tag(PressedLook.fill)
                    Text(tr("settings.blockEditor.pressedLook.outline", "Outline")).tag(PressedLook.outline)
                    Text(tr("common.none", "None")).tag(PressedLook.none)
                }
                .pickerStyle(.segmented)
                Picker(tr("settings.blockEditor.activeWhen", "Active when"), selection: draftBinding(\.activeWhen)) {
                    Text(tr("settings.blockEditor.activeWhen.never", "Never")).tag(ActiveWhen.never)
                    Text(activeAppTitle(draft)).tag(ActiveWhen.appInFront)
                    Text(tr("settings.blockEditor.activeWhen.music", "Music is playing")).tag(ActiveWhen.musicPlaying)
                }
            } header: {
                Text(tr("settings.blockEditor.behaviour", "Behaviour"))
            } footer: {
                if draft.activeWhen == .appInFront && draft.activeApp == nil {
                    FormNote(tr("settings.blockEditor.behaviourNoteApp", "Choose the app under For, or send the keystroke to a named app, for the block to know when to show as active."))
                } else {
                    FormNote(tr("settings.blockEditor.behaviourNote", "A press runs the action on every key of the block. Active shows as an outline in the text colour."))
                }
            }
        }
    }

    /// True when the screen being configured already has `LayoutValidator.maxPulsing` other pulsing tiles before this
    /// block would pulse (the renderer's own rule, `LayoutValidator.pulsingBlocks`).
    func pulseIsFull(_ draft: BuiltBlock) -> Bool {
        let blocks = store.layouts.screen(configure).blocks.map { block -> Block in
            var block = block
            if block.built?.id == draft.id { block.built = draft }
            return block
        }
        let pulsing = LayoutValidator.pulsingBlocks(blocks)
        return !pulsing.contains { $0.built?.id == draft.id } && pulsing.count >= LayoutValidator.maxPulsing
    }

    func draftBinding<Value>(_ path: WritableKeyPath<BuiltBlock, Value>) -> Binding<Value> {
        Binding(get: { draft?[keyPath: path] ?? BuiltBlock()[keyPath: path] },
                set: { value in draft?[keyPath: path] = value; draft?.clamp() })
    }

    /// A slider's value, kept to whole steps (a slider with a step draws tick marks on macOS).
    func rounded(_ path: WritableKeyPath<BuiltBlock, Double>, to step: Double) -> Binding<Double> {
        Binding(get: { draft?[keyPath: path] ?? 0 }, set: { draft?[keyPath: path] = ($0 / step).rounded() * step; draft?.clamp() })
    }

    func iconTitle(_ icon: BlockIcon) -> String {
        switch icon {
        case .none: tr("settings.blockEditor.iconTitle.none", "No Icon")
        case .line(let name): name
        case .letters: tr("settings.blockEditor.iconTitle.letters", "Letters")
        }
    }

    func activeAppTitle(_ block: BuiltBlock) -> String {
        block.activeApp.map { tr("settings.blockEditor.appInFront", "{app} is in front", ["app": Apps.name($0)]) }
            ?? tr("settings.blockEditor.itsAppInFront", "Its app is in front")
    }

    private func pickForDraft(_ choice: ActionChoice) {
        switch choice {
        case .action(let action): draft?.action = action
        case .openApp: if let picked = store.chooseApp(prompt: tr("settings.blockEditor.chooseApp", "Choose")) { draft?.action = .open(picked.id) }
        case .openLink: if let link = askForLink() { draft?.action = .open(link) }
        case .block, .recordKeystroke: break
        }
    }

    /// Opens the editor on a new block (placed on `key` when saved, if given) or on one from the library.
    func openEditor(_ block: BuiltBlock, isNew: Bool, placeOn key: Int? = nil) {
        draft = block; draftIsNew = isNew; draftPlaceKey = key; pickingIcon = false
    }

    func closeEditor() { draft = nil; pickingIcon = false; draftPlaceKey = nil }

    private func saveDraft() {
        guard var block = draft else { return }
        block.name = block.name.trimmingCharacters(in: .whitespaces)
        block.clamp()
        store.saveBuiltBlock(block)
        if let key = draftPlaceKey { store.editLayouts { $0.placeBuilt(block, at: key, in: configure) }; screenKey = key }
        if case .line(let name) = block.icon { store.noteIconUsed(name) }
        closeEditor()
    }
}

/// The block large (twice the device's pixels, kept sharp) and in its three states at the device's size.
struct BlockPreview: View {
    let block: BuiltBlock

    var body: some View {
        let size = BlockArtist.size(keys: block.size)
        HStack(alignment: .top, spacing: 20) {
            pixels(BlockArtist.previewImage(block), scale: block.size == 1 ? 2 : 1.4, size: size)
                .accessibilityLabel(tr("settings.blockEditor.previewLabel", "Preview of {name}", ["name": block.name]))
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("settings.blockEditor.asOnDevice", "As on the device")).font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 10) {
                    state(tr("settings.blockEditor.state.normal", "Normal"), BlockArtist.previewImage(block), size)
                    state(tr("settings.blockEditor.state.pressed", "Pressed"), BlockArtist.previewImage(block, pressed: true), size)
                    state(tr("settings.blockEditor.state.active", "Active"), BlockArtist.previewImage(block, active: true), size)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: BlockArtist.screenBackground)))
        .listRowInsets(EdgeInsets())
    }

    private func pixels(_ image: NSImage, scale: CGFloat, size: CGSize) -> some View {
        Image(nsImage: image).resizable().interpolation(.none).frame(width: size.width * scale, height: size.height * scale)
    }

    private func state(_ title: String, _ image: NSImage, _ size: CGSize) -> some View {
        let scale = block.size == 1 ? 1.0 : (block.size == 2 ? 0.62 : 0.42)
        return VStack(spacing: 4) {
            pixels(image, scale: scale, size: size)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// The chosen icon, small, in its colour and weight (drawn by the device's code).
struct IconWell: View {
    let icon: BlockIcon
    let colour: BlockColour
    let weight: LineWeight

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08))
            switch icon {
            case .line(let name):
                if let line = IconLibrary.current.icon(named: name) {
                    Image(nsImage: IconArtist.image(line, size: 18, weight: weight, colour: NSColor(deviceRed: colour.red, green: colour.green, blue: colour.blue, alpha: 1)))
                } else {
                    Image(systemName: "square.dashed").foregroundStyle(.secondary)     // its icon set is not loaded
                }
            case .letters(let letters): Text(letters).font(.system(size: 12, weight: .bold))
            case .none: Image(systemName: "nosign").foregroundStyle(.secondary)
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}

/// A row of colour swatches and a colour well for any other colour.
struct SwatchRow: View {
    let title: String
    let colours: [BlockColour]
    @Binding var value: BlockColour

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                ForEach(colours, id: \.self) { colour in
                    Button { value = colour } label: {
                        Circle().fill(Self.swiftUI(colour)).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                            .padding(2)
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: value == colour ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(colour.hex)
                    .accessibilityAddTraits(value == colour ? .isSelected : [])
                }
                ColorPicker(tr("settings.blockEditor.otherColour", "Other colour"), selection: Binding(get: { Self.swiftUI(value) }, set: { value = Self.block($0) }), supportsOpacity: false)
                    .labelsHidden()
            }
        }
    }

    static func swiftUI(_ c: BlockColour) -> Color { Color(nsColor: NSColor(deviceRed: c.red, green: c.green, blue: c.blue, alpha: 1)) }

    static func block(_ color: Color) -> BlockColour {
        let ns = NSColor(color).usingColorSpace(.deviceRGB) ?? .white
        return BlockColour(red: Double(ns.redComponent), green: Double(ns.greenComponent), blue: Double(ns.blueComponent))
    }
}
