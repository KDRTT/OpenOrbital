import SwiftUI
import OpenOrbitalCore
import OpenOrbitalDrawing

// Screen 12: choose an icon from the built-in set (Lucide), by name or another word for the same thing, in categories;
// then the icon sets in use (recipes of kind `icons`), one section each, searched by the same words. Every icon is drawn by
// the device's own code, in the block's line weight. A designer will revisit this screen.

extension DeviceSettingsView {
    @ViewBuilder var iconPickerPage: some View {
        if let draft {
            IconPicker(start: draft.icon, weight: draft.iconWeight, colour: draft.iconColour, recent: store.recentIcons, query: iconSearch,
                       onCancel: { pickingIcon = false },
                       onChoose: { icon, weight in
                           self.draft?.icon = icon
                           self.draft?.iconWeight = weight
                           if case .line(let name) = icon { store.noteIconUsed(name) }
                           pickingIcon = false
                       })
        }
    }
}

struct IconPicker: View {
    let start: BlockIcon
    let recent: [String]
    let colour: BlockColour
    let onCancel: () -> Void
    let onChoose: (BlockIcon, LineWeight) -> Void

    @State private var query = ""
    @State private var category: String = IconPicker.all
    @State private var chosen: BlockIcon
    @State private var weight: LineWeight
    @State private var shown = IconPicker.pageSize
    @State private var showingLicence = false

    static let all = "all", recentID = "recent"
    static let pageSize = 120
    /// The categories offered as chips (Lucide's own, the ones a key on a device most often needs, with short names); the
    /// others are in More.
    static var chips: [(id: String, title: String)] {
        [("multimedia", tr("settings.iconPicker.chip.media", "Media")), ("text", tr("settings.iconPicker.chip.text", "Text")),
         ("files", tr("settings.iconPicker.chip.files", "Files")), ("arrows", tr("settings.iconPicker.chip.arrows", "Arrows")),
         ("development", tr("settings.iconPicker.chip.coding", "Coding")), ("shapes", tr("settings.iconPicker.chip.shapes", "Shapes"))]
    }
    /// What All shows first while nothing is typed: icons a key often needs (screen 12's first rows).
    static let common = ["hammer", "play", "square", "bug", "git-branch", "terminal", "folder", "file-code", "search", "save",
                         "undo-2", "redo-2", "scissors", "copy", "clipboard", "trash-2", "zoom-in", "zoom-out", "maximize", "box",
                         "rotate-3d", "move-3d", "layers", "grid-3x3", "eye", "eye-off", "lock", "lock-open", "mic", "volume-2",
                         "music", "skip-forward", "pause", "camera", "image", "pen-tool", "type", "palette", "ruler", "wrench",
                         "settings", "send", "message-square", "check", "x", "plus", "star", "house", "clock", "calendar",
                         "bell", "mail", "globe", "link", "download", "upload"]

    init(start: BlockIcon, weight: LineWeight, colour: BlockColour, recent: [String], query: String = "", onCancel: @escaping () -> Void,
         onChoose: @escaping (BlockIcon, LineWeight) -> Void) {
        self.start = start; self.recent = recent; self.colour = colour; self.onCancel = onCancel; self.onChoose = onChoose
        _query = State(initialValue: query)
        _chosen = State(initialValue: start)
        _weight = State(initialValue: weight)
    }

    var set: IconSet { library.builtIn }
    /// The built-in set and the icon sets in use, read once for the picker.
    let library = IconLibrary.current

    /// The icon sets in use and their icons matching the query, shown after the built-in set under All (an empty query
    /// shows them whole). None under Recent and the built-in categories.
    var setResults: [(set: IconSetRecipe, icons: [LineIcon])] {
        guard category == Self.all else { return [] }
        return library.sets.map { ($0, library.search(query, in: $0)) }.filter { !$0.icons.isEmpty }
    }

    var results: [LineIcon] {
        if category == Self.recentID {
            let icons = recent.compactMap(library.icon(named:))
            guard !query.isEmpty else { return icons }
            let found = Set(set.search(query).map(\.name) + library.sets.flatMap { library.search(query, in: $0).map(\.name) })
            return icons.filter { found.contains($0.name) }
        }
        let found = set.search(query, category: category == Self.all ? nil : category)
        guard query.isEmpty, category == Self.all else { return found }
        let first = Self.common.compactMap(set.icon(named:))
        let firstNames = Set(first.map(\.name))
        return first + found.filter { !firstNames.contains($0.name) }
    }

    var body: some View {
        Section {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("settings.iconPicker.title", "Choose an icon")).font(.title2.weight(.semibold))
                    Text(tr("settings.iconPicker.subtitle", "Built in, drawn as lines so the block's line weight and colour apply.")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("common.cancel", "Cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                Button(tr("settings.iconPicker.use", "Use Icon")) { onChoose(chosen, weight) }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            TextField(tr("settings.iconPicker.search", "Search"), text: $query,
                      prompt: Text(trPlural("settings.iconPicker.searchPrompt", count: library.count, one: "Search {count} icon by name or another word", other: "Search {count} icons by name or another word", [:])))
                .textFieldStyle(.roundedBorder).labelsHidden()
                .onChange(of: query) { _ in shown = Self.pageSize }
            chipRow
        }
        Section {
            let found = results
            if found.isEmpty && setResults.isEmpty {
                Text(category == Self.recentID && recent.isEmpty ? tr("settings.iconPicker.emptyRecent", "Icons you use show here.")
                                                   : tr("settings.iconPicker.emptySearch", "No icon is called \"{query}\" or found by that word.", ["query": query]))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 20)
            } else {
                grid(found)
            }
        } footer: {
            let count = results.count + setResults.reduce(0) { $0 + $1.icons.count }
            Text(trPlural("settings.iconPicker.count", count: count, one: "{count} icon", other: "{count} icons", [:])).font(.caption).foregroundStyle(.secondary)
        }
        ForEach(setResults, id: \.set.prefix) { entry in
            Section {
                grid(entry.icons)
            } header: {
                // The set's own text, quoted and cut as the review sheet shows a file's text.
                Text(verbatim: tr("settings.iconPicker.setHeader", "Icon set {name} · {licence}",
                                  ["name": RecipeText.quote(entry.set.name), "licence": RecipeText.excerpt(entry.set.license)]))
            }
        }
        Section {
            HStack(spacing: 12) {
                IconWell(icon: chosen, colour: colour, weight: weight).scaleEffect(1.6).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(chosen)).font(.headline)
                    Text(detail(chosen)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Picker(tr("settings.iconPicker.weight", "Line weight"), selection: $weight) {
                    Text(tr("settings.iconPicker.weight.thin", "Thin")).tag(LineWeight.thin)
                    Text(tr("settings.iconPicker.weight.regular", "Regular")).tag(LineWeight.regular)
                    Text(tr("settings.iconPicker.weight.bold", "Bold")).tag(LineWeight.bold)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 18) {
                Button { chosen = .letters(lettersFromQuery) } label: { Label(tr("settings.iconPicker.useLetters", "Use Letters Instead"), systemImage: "textformat") }
                Button { chosen = .none } label: { Label(tr("settings.iconPicker.noIcon", "No Icon"), systemImage: "nosign") }
            }
            .buttonStyle(.link)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("settings.iconPicker.builtInNote", "The built-in set is Lucide {version}, an open-source icon library shipped inside the app under its licence. No brand logos are included.", ["version": set.version]))
                Button(tr("settings.iconPicker.licence", "Licence…")) { showingLicence = true }.buttonStyle(.link)
            }
            .font(.caption).foregroundStyle(.secondary)
            .sheet(isPresented: $showingLicence) {
                VStack(alignment: .trailing) {
                    LicencesView().frame(width: 520, height: 460)
                    Button(tr("common.done", "Done")) { showingLicence = false }.keyboardShortcut(.defaultAction)
                }
                .padding(16)
            }
        }
    }

    /// Icons in rows of nine, a page at a time.
    @ViewBuilder private func grid(_ icons: [LineIcon]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 56), spacing: 4), count: 9), spacing: 4) {
            ForEach(icons.prefix(shown)) { icon in cell(icon) }
        }
        .padding(.vertical, 4)
        if icons.count > shown {
            Button(tr("settings.iconPicker.showMore", "Show {shown} More ({left} left)",
                      ["shown": String(min(Self.pageSize, icons.count - shown)), "left": String(icons.count - shown)])) { shown += Self.pageSize }
                .buttonStyle(.link).frame(maxWidth: .infinity)
        }
    }

    private var lettersFromQuery: String {
        let letters = query.filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? tr("settings.iconPicker.sampleLetters", "Ab") : String(letters.prefix(2)).capitalized
    }

    private var chipRow: some View {
        HStack(spacing: 6) {
            chip(Self.all, tr("settings.iconPicker.chip.all", "All"))
            chip(Self.recentID, tr("settings.iconPicker.chip.recent", "Recent"))
            ForEach(Self.chips.filter { chip in set.categories.contains { $0.id == chip.id } }, id: \.id) { chip in
                self.chip(chip.id, chip.title)
            }
            Menu {
                ForEach(set.categories, id: \.id) { category in
                    Button(category.title) { self.category = category.id; shown = Self.pageSize }
                }
            } label: {
                Text(Self.chips.contains { $0.id == category } || category == Self.all || category == Self.recentID ? tr("settings.iconPicker.chip.more", "More") : set.title(ofCategory: category))
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
    }

    private func chip(_ id: String, _ title: String) -> some View {
        Button { category = id; shown = Self.pageSize } label: {
            Text(title).font(.callout).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(category == id ? Color.accentColor : Color.primary.opacity(0.08)))
                .foregroundStyle(category == id ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(category == id ? .isSelected : [])
    }

    private func cell(_ icon: LineIcon) -> some View {
        let selected = chosen == .line(icon.name)
        return Button { chosen = .line(icon.name) } label: {
            VStack(spacing: 4) {
                Image(nsImage: IconArtist.image(icon, size: 20, weight: weight, colour: .labelColor))
                Text(icon.name).font(.system(size: 10)).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.18) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: selected ? 1.5 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(([icon.name] + icon.otherWords.prefix(6)).joined(separator: ", "))
        .accessibilityLabel(icon.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func title(_ icon: BlockIcon) -> String {
        switch icon {
        case .line(let name): name
        case .letters(let letters): tr("settings.iconPicker.lettersTitle", "Letters “{letters}”", ["letters": letters])
        case .none: tr("settings.iconPicker.noIconTitle", "No icon")
        }
    }

    private func detail(_ icon: BlockIcon) -> String {
        switch icon {
        case .line(let name):
            guard let icon = library.icon(named: name) else {
                return IconSetRecipe.split(name) == nil ? tr("settings.iconPicker.missingIcon", "This version of Open Orbital does not have this icon: the key shows a dashed square.")
                                                        : tr("settings.iconPicker.missingSet", "Its icon set is not loaded: the key shows a dashed square.")
            }
            let words = icon.otherWords
            return words.isEmpty ? tr("settings.iconPicker.noOtherWords", "No other words")
                : tr("settings.iconPicker.otherWords", "Also found as: {words}", ["words": words.prefix(8).joined(separator: ", ")])
        case .letters: return tr("settings.iconPicker.lettersDetail", "Drawn as text in the icon's place, in its colour.")
        case .none: return tr("settings.iconPicker.noIconDetail", "The label alone.")
        }
    }
}
