import SwiftUI
import OpenOrbitalCore
import OpenOrbitalDrawing

// Screens 07–09: the block library under the screen. A block is placed on the chosen key with a click, or dragged onto
// a key (decided 2026-12-13: both; the click works without a mouse and in the snapshots). Every change goes through
// `DeviceLayouts` (tested). Also: saving the screen to a file and opening one (task 6).

/// One thing in the library, and its drag payload.
enum LibraryItem: Equatable {
    /// A module's live block in a size.
    case module(kind: String, size: Int)
    /// A module's command as a one-key block.
    case command(String)
    /// A block the user built, by id.
    case built(String)
    case keystroke, openApp, openLink
    /// A new text block (opens the editor).
    case text

    var payload: String {
        switch self {
        case .module(let kind, let size): "module:\(kind):\(size)"
        case .command(let id): "command:\(id)"
        case .built(let id): "built:\(id)"
        case .keystroke: "keystroke"
        case .openApp: "openApp"
        case .openLink: "openLink"
        case .text: "text"
        }
    }

    init?(payload: String) {
        let parts = payload.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts.first {
        case "module":
            let rest = parts.count > 1 ? parts[1] : ""
            guard let colon = rest.lastIndex(of: ":"), let size = Int(rest[rest.index(after: colon)...]) else { return nil }
            self = .module(kind: String(rest[..<colon]), size: size)
        case "command" where parts.count > 1: self = .command(parts[1])
        case "built" where parts.count > 1: self = .built(parts[1])
        case "keystroke": self = .keystroke
        case "openApp": self = .openApp
        case "openLink": self = .openLink
        case "text": self = .text
        default: return nil
        }
    }
}

extension DeviceSettingsView {
    /// Puts a library item on `key` of the screen being configured.
    func place(_ item: LibraryItem?, at key: Int) {
        guard let item else { return }
        screenKey = key
        switch item {
        case .module(let kind, let size): store.editLayouts { $0.placeBlock(kind, size: size, at: key, in: configure) }
        case .command(let id): store.editLayouts { $0.setDisplayKey(key, to: .command(id), in: configure) }
        case .built(let id):
            guard let built = store.builtBlocks.first(where: { $0.id == id }) else { return }
            store.editLayouts { $0.placeBuilt(built, at: key, in: configure) }
        case .keystroke: break                                                // the key's panel offers the recorder
        case .openApp: if let picked = store.chooseApp(prompt: tr("settings.blockLibrary.chooseApp", "Choose")) { store.editLayouts { $0.setDisplayKey(key, to: .open(picked.id), in: configure) } }
        case .openLink: if let link = askForLink() { store.editLayouts { $0.setDisplayKey(key, to: .open(link), in: configure) } }
        case .text: openEditor(Self.textTemplate(app: configure.app), isNew: true, placeOn: key)
        }
    }

    static func textTemplate(app: String?) -> BuiltBlock {
        BuiltBlock(name: tr("settings.blockLibrary.template.textName", "Text"), app: app, icon: .none,
                   label: tr("settings.blockLibrary.template.textLabel", "Text"), textSize: .large, textPlace: .textOnly, background: .tileGrey)
    }

    static func newBlockTemplate(app: String?) -> BuiltBlock {
        BuiltBlock(name: tr("settings.blockLibrary.template.newName", "New block"), app: app, icon: .line("square"),
                   label: tr("settings.blockLibrary.template.newLabel", "Label"))
    }

    /// All, one per module of the recipes in use, Yours, Any App.
    static var libraryFilters: [(id: String, title: String)] {
        [("all", tr("settings.blockLibrary.filter.all", "All"))] + ModuleCatalog.all.map { ($0.id, $0.shownName) }
            + [("yours", tr("settings.blockLibrary.filter.yours", "Yours")), ("any", tr("settings.blockLibrary.filter.any", "Any App"))]
    }

    @ViewBuilder var blockLibrary: some View {
        let target = screenKey
        Section {
            if libraryFilter == "all" || libraryFilter == "yours" { yourBlocks(target) }
            ForEach(ModuleCatalog.all.filter { module in
                (libraryFilter == "all" || libraryFilter == module.id) && (!module.blocks.isEmpty || !module.commands.isEmpty)
            }, id: \.id) { module in
                LibraryGroup(title: module.shownName, app: module.app) {
                    ForEach(module.blocks, id: \.kind) { block in
                        libraryTile(.module(kind: block.kind, size: block.sizes[0]), title: module.shownLabel(block),
                                    detail: Self.sizesText(block.sizes), symbol: block.symbol, width: block.sizes[0] >= 3 ? 150 : 90, target: target)
                    }
                    ForEach(module.commands, id: \.id) { command in
                        libraryTile(.command(command.id), title: module.shownLabel(command), detail: tr("settings.blockLibrary.oneKey", "1 key"), symbol: command.symbol, width: 90, target: target)
                    }
                }
            }
            if libraryFilter == "all" || libraryFilter == "any" {
                LibraryGroup(title: tr("settings.blockLibrary.group.anyApp", "Any app"), app: nil) {
                    libraryTile(.keystroke, title: tr("settings.blockLibrary.keystroke", "Keystroke"), detail: tr("settings.blockLibrary.oneKey", "1 key"), symbol: "keyboard", width: 90, target: target)
                    libraryTile(.openApp, title: tr("settings.blockLibrary.openApp", "Open app"), detail: tr("settings.blockLibrary.oneKey", "1 key"), symbol: "macwindow", width: 90, target: target)
                    libraryTile(.openLink, title: tr("settings.blockLibrary.openLink", "Open link"), detail: tr("settings.blockLibrary.oneKey", "1 key"), symbol: "link", width: 90, target: target)
                    libraryTile(.text, title: tr("settings.blockLibrary.text", "Text"), detail: tr("settings.blockLibrary.textKeys", "1 to 3 keys"), symbol: "textformat", width: 120, target: target)
                }
            }
        } header: {
            HStack {
                Text(tr("settings.blockLibrary.header", "Blocks"))
                Spacer()
                Picker(tr("settings.blockLibrary.show", "Show"), selection: $libraryFilter) {
                    ForEach(Self.libraryFilters, id: \.id) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        } footer: {
            FormNote(target.map { tr("settings.blockLibrary.noteKey", "Click a block to put it on key {key}, or drag it onto any key. What it covers goes, whole.", ["key": String($0)]) }
                     ?? tr("settings.blockLibrary.noteNoKey", "Choose a key on the screen, then click a block; or drag a block onto a key."))
        }
        Section {
            HStack {
                Button(tr("settings.blockLibrary.saveScreen", "Save Screen to a File…")) {
                    fileMessage = store.exportLayout(configure, name: scopeName(configure))
                }
                // An app with screens for its modes: all of them in one file (format version 2).
                if let app = configure.app, !store.layouts.contextLayouts(forApp: app).isEmpty {
                    Button(tr("settings.blockLibrary.saveAllScreens", "Save All Its Screens…")) {
                        fileMessage = store.exportScreenSet(app: app, name: Apps.name(app))
                    }
                }
                if store.canOpenScreenFiles {
                    // To the review sheet, aimed at this scope; nothing changes before Replace.
                    Button(tr("settings.blockLibrary.openScreen", "Open a Screen File…")) {
                        fileMessage = nil
                        store.chooseScreenFile(into: configure)
                        screenKey = nil
                    }
                }
                Spacer()
            }
            if let fileMessage { Text(fileMessage).font(.callout).foregroundStyle(.orange) }
        } header: {
            Text(tr("settings.blockLibrary.share", "Share"))
        } footer: {
            FormNote(tr("settings.blockLibrary.shareNote", "A screen file holds this screen, its side keys and the blocks you built for it. Opening one replaces {scope}'s screen and side keys.", ["scope": scopeName(configure)]))
        }
    }

    @ViewBuilder private func yourBlocks(_ target: Int?) -> some View {
        LibraryGroup(title: tr("settings.blockLibrary.group.yours", "Your blocks"), app: nil, systemImage: "square.on.square") {
            ForEach(store.builtBlocks) { block in
                Button { if let target { place(.built(block.id), at: target) } } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Image(nsImage: BlockArtist.previewImage(block)).resizable().interpolation(.none)
                            .frame(width: BlockArtist.size(keys: block.size).width * 0.7, height: BlockArtist.size(keys: block.size).height * 0.7)
                        Text(block.name).font(.callout).lineLimit(1)
                        Text(block.app.map(Apps.name) ?? tr("settings.blockLibrary.anyApp", "Any app")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .onDrag { NSItemProvider(object: LibraryItem.built(block.id).payload as NSString) }
                .contextMenu {
                    Button(tr("settings.blockLibrary.editBlock", "Edit Block…")) { openEditor(block, isNew: false) }
                    Button(tr("settings.blockLibrary.duplicate", "Duplicate")) {
                        var copy = block; copy.id = BuiltBlock.newID(); copy.name = tr("settings.blockLibrary.copyName", "{name} copy", ["name": block.name])
                        store.saveBuiltBlock(copy)
                    }
                    Divider()
                    Button(tr("settings.blockLibrary.deleteFromLibrary", "Delete from Library")) { store.deleteBuiltBlock(block.id) }
                }
                .help(target.map { tr("settings.blockLibrary.putOnKey", "Put on key {key}", ["key": String($0)]) }
                    ?? tr("settings.blockLibrary.chooseKeyFirst", "Choose a key first, or drag the block onto a key"))
                .accessibilityLabel(tr("settings.blockLibrary.yoursLabel", "{name}, your block", ["name": block.name]))
            }
            Button { openEditor(Self.newBlockTemplate(app: configure.app), isNew: true, placeOn: target) } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus").font(.title3)
                    Text(tr("settings.blockLibrary.newBlock", "New Block…")).font(.callout)
                }
                .frame(width: 90, height: 64)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
            .buttonStyle(.plain)
        }
    }

    private func libraryTile(_ item: LibraryItem, title: String, detail: String, symbol: String, width: CGFloat, target: Int?) -> some View {
        Button { if let target { place(item, at: target) } } label: {
            VStack(alignment: .leading, spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1)
                    Image(systemName: symbol).foregroundStyle(.secondary)
                }
                .frame(width: width, height: 34)
                Text(title).font(.callout).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: max(width, 90), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrag { NSItemProvider(object: item.payload as NSString) }
        .help(target.map { tr("settings.blockLibrary.putOnKey", "Put on key {key}", ["key": String($0)]) }
                    ?? tr("settings.blockLibrary.chooseKeyFirst", "Choose a key first, or drag the block onto a key"))
        .accessibilityLabel(tr("settings.blockLibrary.tileLabel", "{title}, {detail}", ["title": title, "detail": detail]))
    }

    /// "1 key", "2 keys", "1 or 2 keys", "1, 2 or 3 keys": one sentence per shape, never a joined list of pieces.
    static func sizesText(_ sizes: [Int]) -> String {
        let words = sizes.map(String.init)
        switch words.count {
        case 0: return ""
        case 1: return trPlural("settings.blockLibrary.sizes.single", count: sizes[0], one: "{size} key", other: "{size} keys", ["size": words[0]])
        case 2: return tr("settings.blockLibrary.sizes.two", "{first} or {second} keys", ["first": words[0], "second": words[1]])
        default: return tr("settings.blockLibrary.sizes.many", "{list} or {last} keys",
                           ["list": words.dropLast().joined(separator: ", "), "last": words.last!])
        }
    }
}

/// One module's (or your, or any app's) blocks in the library.
struct LibraryGroup<Content: View>: View {
    let title: String
    let app: String?
    var systemImage: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let app { AppBadge(bundleID: app, size: 16) }
                else { Image(systemName: systemImage ?? "square.grid.2x2").foregroundStyle(.secondary) }
                Text(title).font(.headline)
            }
            FlowRow(spacing: 12) { content() }
        }
        .padding(.vertical, 4)
    }
}

/// Lays its children out left to right, wrapping to the next line (macOS 13: a `Layout`).
struct FlowRow: SwiftUI.Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; line = max(line, size.height)
        }
    }
}
