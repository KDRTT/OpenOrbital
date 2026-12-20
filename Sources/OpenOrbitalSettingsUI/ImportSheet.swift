import SwiftUI
import OpenOrbitalCore

// The import sheet (docs/history/DESIGN-stage-B.md 6.5; frames I01 Import a backup, I02 Import done; the restore of an automatic
// backup is the same sheet with its own title), drawn from `ImportReview` with the review sheet's views. Ticks rebuild the
// model through `BackupImport.review(choosing:context:)`. The Import button waits as the review sheet's confirm button
// does: only while the window is key, and again from the start whenever a red row appears after a tick.

/// What the import sheet can end in, as the screens show it (the app maps the backup service's results onto it).
public enum ImportSheetOutcome: Hashable, Sendable {
    case imported(ImportDone)
    case undone(ImportUndone)
    /// Nothing changed (with an optional second line).
    case notStarted(ReviewPhrase, ReviewLine?)
    /// The write did not take; the settings were put back.
    case failed(ReviewPhrase)
}

/// What the sheet asks of the backup service.
@MainActor
public protocol ImportPerforming: AnyObject {
    func importBackup(_ backup: BackupImport, choosing groups: Set<BackupPlan.Group>) async -> ImportSheetOutcome
    func undoImport(_ done: ImportDone) async -> ImportSheetOutcome
}

@MainActor
public final class ImportSheetModel: ObservableObject, Identifiable {
    public enum Phase: Equatable {
        case review, working, finished(ImportSheetOutcome)
    }

    public let backup: BackupImport
    let context: ReviewContext
    let performer: ImportPerforming?
    private let clock: () -> TimeInterval
    private let sleep: @Sendable (Double) async -> Void

    @Published public private(set) var chosen: Set<BackupPlan.Group>
    @Published public private(set) var review: ImportReview
    @Published public private(set) var phase: Phase = .review
    @Published public private(set) var confirmEnabled = false
    /// Called once when the sheet should go away.
    public var onClose: (() -> Void)?

    private var armedAt: TimeInterval?
    private var isKey = false
    private var generation = 0

    public init(backup: BackupImport, context: ReviewContext, performer: ImportPerforming?,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.backup = backup; self.context = context; self.performer = performer; self.clock = clock; self.sleep = sleep
        let review = backup.review(context: context)
        self.review = review
        chosen = Set(review.groups.filter(\.chosen).flatMap(\.groups) + review.groups.flatMap(\.recipes).filter(\.chosen).map(\.group))
    }

    // MARK: Ticks

    public func isChosen(_ row: ImportReview.GroupRow) -> Bool { row.chosen }

    /// A group's tick box (the Recipes row ticks every recipe).
    public func toggle(_ row: ImportReview.GroupRow) {
        if row.chosen { chosen.subtract(row.groups) } else { chosen.formUnion(row.groups) }
        rebuild()
    }

    /// One recipe's tick under the Recipes row.
    public func toggle(_ tick: ImportReview.RecipeTick) {
        if tick.chosen { chosen.remove(tick.group) } else { chosen.insert(tick.group) }
        rebuild()
    }

    private func rebuild() {
        let hadDanger = review.danger != nil
        review = backup.review(choosing: chosen, context: context)
        // A red row that appears after a tick: the wait starts over (with its longer delay).
        if !hadDanger && review.danger != nil { Task { await rearm() } }
    }

    // MARK: The wait

    /// The sheet's window became key: the wait starts (over).
    public func becameKey() async {
        isKey = true
        await rearm()
    }

    public func resignedKey() {
        isKey = false
        generation += 1
        armedAt = nil
        confirmEnabled = false
    }

    private func rearm() async {
        guard isKey else { return }
        generation += 1
        let mine = generation
        armedAt = clock()
        confirmEnabled = false
        for _ in 0..<5 where mine == generation && !confirmEnabled {
            refresh()
            if confirmEnabled { return }
            await sleep(Double(review.buttons.confirmDelay) + 0.05)
            guard mine == generation else { return }
        }
        refresh()
    }

    /// Asks the clock whether Import works now.
    public func refresh() {
        guard let armedAt else { confirmEnabled = false; return }
        confirmEnabled = clock() - armedAt >= Double(review.buttons.confirmDelay)
    }

    /// Whether a review button works now.
    public func isEnabled(_ role: ReviewButtons.Role) -> Bool {
        guard phase == .review else { return false }
        return role != .confirm || (confirmEnabled && review.canImport)
    }

    // MARK: Buttons

    /// A review button: Import, or Cancel. False when it did nothing.
    @discardableResult
    public func press(_ role: ReviewButtons.Role) async -> Bool {
        guard isEnabled(role) else { return false }
        switch role {
        case .confirm:
            guard let performer else { return false }
            phase = .working
            phase = .finished(await performer.importBackup(backup, choosing: chosen))
        default:
            close()
        }
        return true
    }

    /// Escape: Cancel while reviewing; Done afterwards.
    public func escape() async {
        if phase == .review { await press(review.keyboard.escape) } else if phase != .working { close() }
    }

    /// Return: the review's default button (none with anything that needs attention); Done afterwards.
    public func returnKey() async {
        switch phase {
        case .review: if let role = review.keyboard.returnKey { await press(role) }
        case .finished: close()
        case .working: break
        }
    }

    /// Undo Import (frame I02).
    public func undo() async {
        guard case .finished(.imported(let done)) = phase, done.undo != nil, let performer else { return }
        phase = .working
        phase = .finished(await performer.undoImport(done))
    }

    /// Shows an outcome without doing anything (pictures of frame I02).
    public func show(_ outcome: ImportSheetOutcome) { phase = .finished(outcome) }

    public func close() {
        let close = onClose
        onClose = nil
        close?()
    }
}

/// Frames I01 and I02.
public struct ImportSheetView: View {
    @ObservedObject var model: ImportSheetModel
    let scrolls: Bool

    public init(model: ImportSheetModel, scrolls: Bool = true) { self.model = model; self.scrolls = scrolls }

    public var body: some View {
        Group {
            switch model.phase {
            case .review, .working: reviewBody
            case .finished(let outcome): finished(outcome)
            }
        }
        .frame(width: 608)
        .onExitCommand { Task { await model.escape() } }
    }

    // MARK: I01

    private var reviewBody: some View {
        let review = model.review
        return VStack(spacing: 0) {
            if scrolls { ScrollView { reviewContent(review) } } else { reviewContent(review) }
            HStack(spacing: 12) {
                Spacer()
                ForEach(Array(review.buttons.buttons.enumerated()), id: \.offset) { _, button in
                    let label = ReviewInk.string(button.key)
                    let base = Button { Task { await model.press(button.role) } } label: { Text(verbatim: label).frame(minWidth: 72) }
                        .controlSize(.large).disabled(!model.isEnabled(button.role))
                    if review.keyboard.returnKey == button.role { base.keyboardShortcut(.defaultAction) } else { base }
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
    }

    private func reviewContent(_ review: ImportReview) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(symbol: "archivebox", title: review.title, lines: review.headerLines)
            VStack(alignment: .leading, spacing: 10) {
                ReviewInk.key(review.groupsHeader).font(.headline).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(review.groups.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Divider().padding(.leading, 34) }
                        groupRow(row)
                    }
                }
                .padding(.horizontal, 12)
                .background(Card(danger: false))
            }
            if let danger = review.danger { ReviewGroupView(group: danger) }
            if let header = review.attentionHeader {
                ReviewInk.phrase(header).font(.headline).accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(review.parts.enumerated()), id: \.offset) { _, part in ReviewGroupView(group: part) }
            if let later = review.askLater {
                ReviewInk.phrase(later).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            leftOut(review.leftOut)
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func groupRow(_ row: ImportReview.GroupRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Toggle(isOn: Binding(get: { row.chosen }, set: { _ in model.toggle(row) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        ReviewInk.value(row.label)
                        ReviewInk.phrase(row.detail).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(model.phase != .review)
                Spacer(minLength: 8)
                EffectBadge(effect: row.effect)
            }
            ForEach(Array(row.recipes.enumerated()), id: \.offset) { _, tick in
                Toggle(isOn: Binding(get: { tick.chosen }, set: { _ in model.toggle(tick) })) { ReviewInk.file(tick.name) }
                    .toggleStyle(.checkbox).padding(.leading, 28)
                    .disabled(model.phase != .review)
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private func leftOut(_ left: ImportReview.LeftOut) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let header = left.header { ReviewInk.phrase(header).font(.headline).accessibilityAddTraits(.isHeader) }
            VStack(alignment: .leading, spacing: 0) {
                ReviewGroupView(rows: left.rows).padding(.horizontal, -12)
                ReviewInk.key(left.note).font(.callout).foregroundStyle(.secondary).padding(.leading, 34).padding(.vertical, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .background(Card(danger: false))
        }
    }

    // MARK: I02, and what an undo or a stop says

    @ViewBuilder private func finished(_ outcome: ImportSheetOutcome) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch outcome {
            case .imported(let done):
                SheetHeader(symbol: "archivebox", title: done.title, lines: [[.phrase(ReviewPhrase(done.body))]])
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(([done.imported] + [done.leftOut, done.recipesWaiting, done.recipesStay].compactMap { $0 }).enumerated()), id: \.offset) { _, phrase in
                        ReviewInk.phrase(phrase).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 50)
                HStack(spacing: 12) {
                    Spacer()
                    if let undo = done.undoButton {
                        Button { Task { await model.undo() } } label: { Text(verbatim: ReviewInk.string(undo)) }.controlSize(.large)
                    }
                    Button { model.close() } label: { Text(verbatim: ReviewInk.string(done.doneButton)).frame(minWidth: 72) }
                        .controlSize(.large).keyboardShortcut(.defaultAction)
                }
            case .undone(let undone):
                SheetHeader(symbol: "arrow.uturn.backward.circle", title: undone.title, lines: [])
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(([undone.restored] + [undone.changedSince, undone.shortcuts, undone.cancelledRecipes].compactMap { $0 } + [undone.kept]).enumerated()), id: \.offset) { _, phrase in
                        ReviewInk.phrase(phrase).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 50)
                doneButton
            case .notStarted(let phrase, let line):
                SheetHeader(symbol: "xmark.octagon", title: .importRefusedTitle, lines: [])
                ReviewInk.phrase(phrase).fixedSize(horizontal: false, vertical: true)
                if let line { ReviewLineView(line: line).foregroundStyle(.secondary) }
                doneButton
            case .failed(let phrase):
                SheetHeader(symbol: "xmark.octagon", title: .importRefusedTitle, lines: [])
                ReviewInk.phrase(phrase).fixedSize(horizontal: false, vertical: true)
                doneButton
            }
        }
        .padding(24)
    }

    private var doneButton: some View {
        HStack {
            Spacer()
            Button { model.close() } label: { Text(verbatim: ReviewInk.string(.done)).frame(minWidth: 72) }
                .controlSize(.large).keyboardShortcut(.defaultAction)
        }
    }
}

/// The symbol, the fixed title and the lines under it, as every review-type sheet starts.
struct SheetHeader: View {
    let symbol: String
    let title: ReviewKey
    let lines: [ReviewLine]

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 30, weight: .light)).frame(width: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ReviewInk.key(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    ReviewLineView(line: line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// "Replaces yours", "Added to yours", "Keeps yours".
struct EffectBadge: View {
    let effect: ImportReview.Effect
    var body: some View {
        let tint: Color = effect == .adds ? .accentColor : .secondary
        HStack(spacing: 5) {
            Circle().frame(width: 6, height: 6)
            ReviewInk.key(effect.key)
        }
        .font(.callout).foregroundStyle(tint)
        .padding(.horizontal, 10).padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
    }
}

/// Frame I03: the automatic backups, newest first, each with Restore….
public struct AutomaticBackupsView: View {
    let entries: [AutomaticBackupItem]
    let restore: (AutomaticBackupItem) -> Void
    let showInFinder: () -> Void
    let done: () -> Void

    public init(entries: [AutomaticBackupItem], restore: @escaping (AutomaticBackupItem) -> Void, showInFinder: @escaping () -> Void,
                done: @escaping () -> Void) {
        self.entries = entries; self.restore = restore; self.showInFinder = showInFinder; self.done = done
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "archivebox").font(.system(size: 30, weight: .light)).frame(width: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    tx("backups.title").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    tx("backups.intro").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                        if index > 0 { Divider() }
                        HStack(spacing: 12) {
                            Text(verbatim: ReviewInk.day(entry.created, time: .shortened)).fontWeight(.medium).frame(width: 170, alignment: .leading)
                            tx("backup.reason." + entry.reason.rawValue).foregroundStyle(.secondary)
                            Spacer()
                            Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file)).foregroundStyle(.secondary)
                            Button(st("backups.button.restore")) { restore(entry) }
                        }
                        .padding(.vertical, 10)
                    }
                }
                .padding(.horizontal, 12)
                .background(Card(danger: false))
            }
            HStack {
                Button(st("backups.button.showInFinder")) { showInFinder() }
                Spacer()
                Button(st("common.button.done")) { done() }.keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 608)
        .onExitCommand { done() }
    }
}
