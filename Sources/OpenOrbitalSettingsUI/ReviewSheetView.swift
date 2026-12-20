import SwiftUI
import OpenOrbitalCore

/// The review sheet (docs/history/DESIGN-stage-B.md 2 and 11.1; FigCraft frames B01–B15): drawn only from a `RecipeReview`. Every
/// text goes through `ReviewInk` (app text from a key, file text quoted). Tall content scrolls; the buttons stay at the
/// bottom. Escape presses the review's Escape button (the reply field takes the first one); Return presses the default
/// button only when the review has one; the confirm button waits for `PendingReview`.
public struct ReviewSheetView: View {
    @ObservedObject var model: ReviewSheetModel
    @SwiftUI.FocusState private var replyFocused: Bool

    /// 560 points of content (the designs' sheet); a proposed screen needs room for the 640-pixel device screen.
    public static func width(_ review: RecipeReview) -> CGFloat {
        review.regions.contains { if case .screens = $0 { true } else { false } } ? 688 : 608
    }

    /// False: the content at its whole height, without scrolling (to measure it, and for pictures).
    let scrolls: Bool

    public init(model: ReviewSheetModel, scrolls: Bool = true) { self.model = model; self.scrolls = scrolls }

    public var body: some View {
        VStack(spacing: 0) {
            if scrolls { ScrollView { content } } else { content }
            footer
        }
        .frame(width: Self.width(model.review))
        .onExitCommand { Task { await model.escape() } }
        .onChange(of: replyFocused) { model.replyFocused = $0 }
        .onChange(of: model.replyFocused) { if !$0 { replyFocused = false } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            ForEach(Array(model.review.regions.enumerated()), id: \.offset) { _, region in
                regionView(region)
            }
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Header

    private var symbolName: String {
        switch model.review.symbol {
        case .recipe: "puzzlepiece.extension"
        case .device: "cpu"
        case .icons: "photo.on.rectangle"
        case .language: "globe"
        case .update: "arrow.up.circle"
        case .refused: "xmark.octagon"
        case .assistant: "sparkles"
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbolName).font(.system(size: 30, weight: .light)).frame(width: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ReviewInk.key(model.review.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(model.review.headerLines.enumerated()), id: \.offset) { _, line in
                    ReviewLineView(line: line)
                        .foregroundStyle(isQuestion(line) ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(Text(verbatim: ReviewInk.spoken(line)))
                }
            }
            Spacer(minLength: 8)
            if let queue = model.review.queue {
                ReviewInk.phrase(queue).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func isQuestion(_ line: ReviewLine) -> Bool {
        if case .phrase(let phrase) = line.first, phrase.key == .layoutQuestion { return true }
        return false
    }

    // MARK: Regions

    @ViewBuilder private func regionView(_ region: ReviewRegion) -> some View {
        switch region {
        case .points(let group): ReviewGroupView(group: group)
        case .facts(let facts): factsView(facts)
        case .screens(let screens): screensView(screens)
        case .assistantMessage(let header, let message): assistantBox(header, message)
        case .fileBox(let box): fileBox(box)
        case .refusal(let refusal): refusalView(refusal)
        case .reply(let reply): replyView(reply)
        }
    }

    private func factsView(_ facts: ReviewFacts) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ReviewInk.key(facts.header).font(.headline).accessibilityAddTraits(.isHeader)
            fieldGrid(facts.fields, labelWidth: 150, labelStyle: .secondary)
                .padding(.horizontal, 12).padding(.vertical, 12)
                .background(Card(danger: false))
        }
    }

    private func fieldGrid(_ fields: [ReviewField], labelWidth: CGFloat, labelStyle: HierarchicalShapeStyle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ReviewInk.key(field.label).foregroundStyle(labelStyle).frame(width: labelWidth, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(field.lines.enumerated()), id: \.offset) { index, line in
                            ReviewLineView(line: line)
                                .foregroundStyle(index == 0 ? .primary : .secondary)
                                .font(index == 0 ? .body : .callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: ([ReviewInk.string(field.label)] + field.lines.map(ReviewInk.spoken)).joined(separator: ". ")))
                if let more = field.more { ReviewMoreView(more: more).padding(.leading, labelWidth + 8) }
            }
        }
    }

    private func screensView(_ screens: ReviewScreens) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ReviewInk.key(screens.nowCaption).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            screenPicture(model.pictures?.now)
            ReviewInk.key(screens.proposedCaption).font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.top, 6)
            screenPicture(model.pictures?.proposed)
        }
    }

    /// The device's 640 × 150 screen at real size (one point per pixel).
    private func screenPicture(_ image: NSImage?) -> some View {
        Group {
            if let image { Image(nsImage: image).interpolation(.none).resizable() } else { Color.black }
        }
        .frame(width: 640, height: 150)
        .accessibilityHidden(true)
    }

    private func assistantBox(_ header: ReviewKey, _ message: FileText) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "quote.bubble").accessibilityHidden(true)
                ReviewInk.key(header)
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            ReviewInk.file(message).lineLimit(4).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(DashedBox(fill: true))
        .accessibilityElement(children: .combine)
    }

    private func fileBox(_ box: ReviewFileBox) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").accessibilityHidden(true)
                ReviewInk.key(box.header)
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
            fieldGrid(box.fields, labelWidth: 100, labelStyle: .primary)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(DashedBox(fill: false))
    }

    private func refusalView(_ refusal: ReviewRefusal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ReviewInk.phrase(refusal.phrase).fixedSize(horizontal: false, vertical: true)
            ReviewInk.key(refusal.closing).foregroundStyle(.secondary)
        }
    }

    private func replyView(_ reply: ReviewReplyField) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ReviewInk.key(reply.label).font(.headline)
            TextField(ReviewInk.string(reply.label), text: $model.reply, prompt: ReviewInk.key(reply.placeholder))
                .labelsHidden().textFieldStyle(.roundedBorder)
                .focused($replyFocused)
        }
    }

    // MARK: Buttons

    private var footer: some View {
        HStack(spacing: 12) {
            if let note = model.review.footnote { ReviewInk.key(note).foregroundStyle(.secondary).font(.callout) }
            Spacer(minLength: 8)
            ForEach(Array(model.review.buttons.buttons.enumerated()), id: \.offset) { _, button in
                sheetButton(button)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    @ViewBuilder private func sheetButton(_ button: ReviewButtons.Button) -> some View {
        let label = ReviewInk.string(button.key)
        let base = Button { Task { await model.press(button.role) } } label: {
            Text(verbatim: label).frame(minWidth: 72)
        }
        .controlSize(.large)
        .disabled(!model.isEnabled(button.role))
        .accessibilityLabel(Text(verbatim: label))
        // Only the review's default button answers Return; with anything that needs attention there is none.
        if model.defaultRole == button.role {
            base.keyboardShortcut(.defaultAction)
        } else {
            base
        }
    }
}

/// A rounded card behind a group of rows: the window's control colour, or a red tint for the danger group.
struct Card: View {
    let danger: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(danger ? Color.red.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(danger ? Color.red.opacity(0.3) : Color.primary.opacity(0.08)))
    }
}

/// The dashed box around what a file or an assistant claims.
struct DashedBox: View {
    let fill: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(fill ? Color.primary.opacity(0.04) : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

/// A group of rows with its header (red danger, orange attention, a part of a backup, notes): the review sheet's and the
/// import sheet's.
struct ReviewGroupView: View {
    let kind: ReviewGroup.Kind
    let header: ReviewPhrase?
    let rows: [ReviewRow]

    init(group: ReviewGroup) { kind = group.kind; header = group.header; rows = group.rows }
    /// Rows without a header (an import sheet's left-out list).
    init(rows: [ReviewRow]) { kind = .notes; header = nil; self.rows = rows }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let header = header {
                if kind == .danger {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.octagon").accessibilityHidden(true)
                        ReviewInk.phrase(header)
                    }
                    .font(.headline).foregroundStyle(Color.red)
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                } else {
                    ReviewInk.phrase(header).font(.headline).accessibilityAddTraits(.isHeader)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().padding(.leading, 34) }
                    pointRow(row)
                }
            }
            .padding(.horizontal, 12)
            .background(Card(danger: kind == .danger))
        }
        .accessibilityElement(children: .contain)
    }

    func pointRow(_ row: ReviewRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            // The warning column: only the app's marks ever sit here.
            mark(row.mark).frame(width: 22, alignment: .center).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if row.isNew {
                        ReviewInk.key(.updateNewTag).font(.callout.weight(.medium)).foregroundStyle(Color.orange)
                            .padding(.horizontal, 8).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                    }
                    ReviewInk.phrase(row.title).foregroundStyle(row.mark == .none ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(row.details.enumerated()), id: \.offset) { _, line in
                    ReviewLineView(line: line).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ([ReviewInk.spoken(row.title)] + row.details.map(ReviewInk.spoken)).joined(separator: ". ")))
    }

    @ViewBuilder func mark(_ mark: ReviewRow.Mark) -> some View {
        switch mark {
        case .risky: Image(systemName: "exclamationmark.octagon").foregroundStyle(Color.red).font(.title3)
        case .warning: Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.orange).font(.title3)
        case .info: Image(systemName: "info.circle").foregroundStyle(.secondary).font(.title3)
        case .none: Color.clear.frame(height: 1)
        }
    }

}

/// One line of values (`ReviewInk`).
struct ReviewLineView: View {
    let line: ReviewLine

    /// One line of values. A list of names that ends with "and N more" is cut with "…" before it, and "and N more"
    /// stays visible.
    var body: some View {
        if ReviewInk.endsWithAndMore(line) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ReviewInk.line(line.dropLast()).lineLimit(1).truncationMode(.tail)
                ReviewInk.value(line[line.count - 1]).foregroundColor(.secondary).fixedSize()
            }
        } else {
            ReviewInk.line(line[...])
        }
    }

}

/// A long list, closed until it is opened; nothing in it is cut. Drawn as it scrolls into view.
struct ReviewMoreView: View {
    let more: ReviewMore
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(more.lines.enumerated()), id: \.offset) { _, line in
                    ReviewLineView(line: line).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 4)
        } label: {
            ReviewInk.phrase(more.title).font(.callout)
        }
    }
}
