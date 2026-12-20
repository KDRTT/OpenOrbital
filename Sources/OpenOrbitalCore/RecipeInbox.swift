import Foundation

// The one entry point of the review sheet (docs/history/DESIGN-stage-B.md 11.1): a subject and a source in, the user's answer
// out. The inbox makes the sheet's model and hands it to whoever draws it (the app's window, step B7); the decision comes
// back through `PendingReview`. Nothing here opens a window or writes a file.

/// The user's answer.
public enum ReviewAnswer: Hashable, Sendable {
    /// Add Recipe, Update or Replace.
    case approved
    /// Don't Add or Don't Replace (a proposal): the assistant hears it, with the user's reply if one was typed.
    case declined(reply: ReviewReply?)
    /// Cancel, Keep Current Version, OK, or the sheet closed without a decision.
    case cancelled
}

/// Seconds on a clock that never goes back (`ProcessInfo.systemUptime`): what the review's timing rules use.
public typealias MonotonicClock = @Sendable () -> TimeInterval

/// The system's monotonic clock.
let systemMonotonicClock: MonotonicClock = { ProcessInfo.processInfo.systemUptime }

/// A sheet on screen, waiting for the user. The view calls `appeared()` once when it shows, then `press(_:reply:)`.
/// Times come from the review's own monotonic clock, never from the caller, so nobody can pass an old time to confirm
/// at once.
public actor PendingReview {
    public nonisolated let review: RecipeReview
    private let clock: MonotonicClock
    private var shownAt: TimeInterval?
    private var answer: ReviewAnswer?
    private var waiting: [CheckedContinuation<ReviewAnswer, Never>] = []

    public init(review: RecipeReview) { self.init(review: review, clock: systemMonotonicClock) }

    /// Tests only: a clock the test moves.
    init(review: RecipeReview, clock: @escaping MonotonicClock) { self.review = review; self.clock = clock }

    /// The sheet is visible from now on; the confirm button works `confirmDelay` seconds later. Only the first call counts.
    public func appeared() { if shownAt == nil { shownAt = clock() } }

    /// The sheet's window became key again after it lost the keyboard (review F3): the wait starts over from now.
    public func rearm() { if answer == nil { shownAt = clock() } }

    /// The sheet's window is no longer key: the confirm button stops working until `rearm()`.
    public func suspend() { shownAt = nil }

    /// True when the confirm button works now.
    public func confirmWorks() -> Bool {
        guard let shownAt else { return false }
        return clock() - shownAt >= Double(review.buttons.confirmDelay)
    }

    /// A button was pressed (or its key: Escape, Return). Returns false when the press does nothing: a role the sheet has
    /// no button for, the confirm button before its delay (or before the sheet appeared), or a sheet already answered.
    @discardableResult
    public func press(_ role: ReviewButtons.Role, reply typed: String? = nil) -> Bool {
        guard answer == nil, review.buttons.buttons.contains(where: { $0.role == role }) else { return false }
        if role == .confirm, !confirmWorks() { return false }
        let result: ReviewAnswer = switch role {
        case .confirm: .approved
        case .decline: .declined(reply: typed.flatMap(ReviewReply.init(typed:)))
        case .cancel, .dismiss: .cancelled
        }
        finish(result)
        return true
    }

    /// Return: presses the default button; nothing when there is none.
    @discardableResult
    public func pressReturn() -> Bool {
        guard let role = review.keyboard.returnKey else { return false }
        return press(role)
    }

    /// Escape: presses the Escape button.
    @discardableResult
    public func pressEscape() -> Bool { press(review.keyboard.escape) }

    /// The sheet went away without a decision (its window closed, the app quits).
    public func close() { if answer == nil { finish(.cancelled) } }

    /// Waits for the answer.
    public func result() async -> ReviewAnswer {
        if let answer { return answer }
        return await withCheckedContinuation { waiting.append($0) }
    }

    private func finish(_ result: ReviewAnswer) {
        answer = result
        for continuation in waiting { continuation.resume(returning: result) }
        waiting = []
    }
}

/// Proposals the user declined: the same recipe id, or the same device and app for a screen, is refused for 10 minutes
/// (docs/history/DESIGN-stage-B.md 11.1, `declinedRecently`). Pure state; the caller passes the time, in seconds of a monotonic
/// clock. Ids and bundle ids are compared ignoring case.
///
/// This keeps an assistant from nagging; it is not a security boundary. An assistant can propose under another id, and
/// the review sheet with the user's decision stays the control.
public struct DeclineMemory: Hashable, Sendable {
    public static let duration: TimeInterval = 10 * 60

    /// What a decline blocks. Lower-cased when made.
    public enum Key: Hashable, Sendable {
        case recipe(id: String)
        case screen(device: String, app: String?)

        public static func recipe(_ id: String) -> Key { .recipe(id: id.lowercased()) }
        public static func screen(_ device: String, _ app: String?) -> Key { .screen(device: device.lowercased(), app: app?.lowercased()) }

        /// The key of a subject; nil for a refusal (nothing to block).
        public init?(_ subject: ReviewSubject) {
            switch subject {
            case .recipe(let recipe): self = .recipe(recipe.id)
            case .layout(_, let device, let scope): self = .screen(device, scope == .anyApp ? nil : scope.text)
            case .screens(let set, let device): self = .screen(device, set.file.app)
            case .refusedRecipe, .refusedLayout, .deviceRecipeFromFile: return nil
            }
        }
    }

    private var until: [Key: TimeInterval] = [:]

    public init() {}

    /// The user declined `key` at `now`.
    public mutating func declined(_ key: Key, at now: TimeInterval) { until[key] = now + Self.duration }

    /// Seconds until the block on `key` ends; nil when it is not blocked at `now`.
    public func blocked(_ key: Key, at now: TimeInterval) -> TimeInterval? {
        guard let end = until[key], now < end else { return nil }
        return end - now
    }

    /// Forgets blocks that ended by `now`.
    public mutating func forget(endedBy now: TimeInterval) { until = until.filter { now < $0.value } }

    public var isEmpty: Bool { until.isEmpty }
}

/// The review sheet's entry point (docs/history/DESIGN-stage-B.md 11.1), and the rules for what may arrive as a recipe file.
public actor RecipeInbox {
    // What may arrive as a recipe file (docs/history/PLAN-open-platform.md, "Files the app receives"); moved here unchanged from
    // the folder scan's file (step B3), which reads files through the same rules.

    /// Device recipes from a file (and from a backup or "Add a Device…") are taken, since stage D: the generic, listen-only
    /// driver reads them. False refuses them everywhere with a sentence.
    public static let acceptsDeviceRecipes = true
    /// The sentence for a device recipe from a file (the contract's words).
    public static let deviceRecipeSentence = "Device recipes from a file come with a later version of Open Orbital."
    /// The sentence for a file with an added recipe's id and another kind (ruling 7).
    public static let otherKindSentence = "It has the id of an added recipe of another kind."
    /// The sentence for an entry that is not a plain file.
    public static let notAFileSentence = "It is not a plain file (a link, a folder or a device file is never read)."
    public static let cannotReadSentence = "The file could not be read."

    /// Why a subject gets no sheet.
    public enum Refusal: Error, Hashable, Sendable {
        /// The user declined the same proposal less than 10 minutes ago; it can come again in `retryAfter` seconds.
        case declinedRecently(retryAfter: TimeInterval)
        /// A proposal with the same recipe id (or device and app) is on screen already.
        case alreadyInReview
    }

    private let context: ReviewContext
    private let clock: MonotonicClock
    private let present: @Sendable (PendingReview) -> Void
    public private(set) var declines = DeclineMemory()
    /// Proposals on screen now, reserved before the sheet is shown.
    private var inReview = Set<DeclineMemory.Key>()

    /// `present` shows the sheet (the app's window; a test answers it).
    public init(context: ReviewContext, present: @escaping @Sendable (PendingReview) -> Void) {
        self.init(context: context, clock: systemMonotonicClock, present: present)
    }

    /// Tests only: a monotonic clock the test moves.
    init(context: ReviewContext, clock: @escaping MonotonicClock, present: @escaping @Sendable (PendingReview) -> Void) {
        self.context = context; self.clock = clock; self.present = present
    }

    /// Makes the sheet for `subject` from `source`, has it shown, and waits for the answer. A proposal the user declined
    /// less than 10 minutes ago is refused at once (`Refusal.declinedRecently`), with no sheet. A declined proposal starts
    /// that block. A file's Cancel never blocks anything.
    public func review(_ subject: ReviewSubject, source: ReviewSource, queue: (position: Int, total: Int)? = nil) async throws -> ReviewAnswer {
        let key = source.isProposal ? DeclineMemory.Key(subject) : nil
        if let key {
            declines.forget(endedBy: clock())
            if let wait = declines.blocked(key, at: clock()) { throw Refusal.declinedRecently(retryAfter: wait) }
            // Reserved before the await: a second proposal of the same id while this one waits gets no second sheet.
            guard inReview.insert(key).inserted else { throw Refusal.alreadyInReview }
        }
        let pending = PendingReview(review: RecipeReview.make(subject, source: source, context: context, queue: queue), clock: clock)
        present(pending)
        let answer = await pending.result()
        if let key {
            inReview.remove(key)
            if case .declined = answer { declines.declined(key, at: clock()) }
        }
        return answer
    }
}
