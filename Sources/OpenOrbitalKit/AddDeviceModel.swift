import Foundation
import Combine
import OpenOrbitalCore

// The "Add a Device…" window without the window (docs/history/DESIGN-device-recipe.md, "Stage D, part 2"): six steps, the listening
// session, the keys with undo, the cap, the drawing and the summary. Tested without a window and without a device. Nothing
// is stored here: the recipe goes to `review` (the validator and the review sheet), and only an approval there adds it.

@MainActor
public final class AddDeviceModel: ObservableObject {
    public enum Step: Int, CaseIterable, Sendable { case choose = 1, before, keys, cap, drawing, summary }
    /// What step 2 shows after Start was refused.
    public enum BeforeState: Hashable, Sendable { case ready, refused(String), permission, cannotOpen }
    /// The listening bar and the cards for its end (steps 3 and 4).
    /// `refused`: the check during the lesson stopped it (`refusedNow` says why).
    public enum Listening: Hashable, Sendable { case off, on, stopped, timeUp, unplugged, refused }
    /// `full`: the recipe holds no more keys (`RecipeValidator.maxKeys`).
    public enum KeyPrompt: Hashable, Sendable { case waiting, heard(String), known(String), two, full }
    public enum CapPrompt: Hashable, Sendable { case asking, unclear, same(CapMovement), done }
    public enum CapState: Hashable, Sendable { case learned, now, next, skipped }

    public let rules: LearningRules
    private let access: LearningAccess
    private let known: (Int, Int) -> LearningCheck.Known?
    private let taken: () -> Set<String>
    private let now: () -> TimeInterval
    /// The made recipe to the validator and the review sheet; true when the user approved and it was stored.
    private let review: @MainActor (Data, String) async -> Bool
    /// After approval: the window closes and the device's page opens (its settings key).
    public var onAdded: ((String) -> Void)?
    /// "Default name" of a key: `settings.addDevice.keys.defaultName` in the window, plain in tests.
    public var defaultName: (Int) -> String = { "Key \($0)" }

    @Published public private(set) var step: Step = .choose
    @Published public private(set) var devices: [LearnableDevice] = []
    @Published public var chosenID: String?
    @Published public private(set) var before: BeforeState = .ready
    @Published public private(set) var listening: Listening = .off
    /// Updated by `tick`: what the bar shows.
    @Published public private(set) var secondsLeft = 0
    @Published public private(set) var offersMoreTime = false
    @Published public private(set) var nothingHeard = false

    @Published public private(set) var keys: [TaughtDevice.Key] = []
    @Published public private(set) var keyPrompt: KeyPrompt = .waiting
    /// The key whose name field has the focus (the one just heard, or one clicked in the list).
    @Published public private(set) var naming: String?
    /// What the name field holds. It is kept (as the key's name) before anything else happens: the next key, Continue,
    /// Go Back, a click in the list. Undo drops it.
    @Published public var draft = ""
    /// Why listening stopped while the lesson ran (`Listening.refused`): a refusal code, "supported" or "added".
    @Published public private(set) var refusedNow: String?
    /// Keys down now, by id.
    @Published public private(set) var lit: Set<String> = []

    @Published public private(set) var movement: CapMovement = .right
    @Published public private(set) var cap: [CapMovement: TaughtAxis] = [:]
    @Published public private(set) var skippedMovements: Set<CapMovement> = []
    @Published public private(set) var capPrompt: CapPrompt = .asking
    /// 0…1 per movement: learned ones from their axis, the asked one from what moves now.
    @Published public private(set) var bars: [CapMovement: Double] = [:]
    @Published public private(set) var capSkipped = false

    @Published public private(set) var sketch = DeviceSketch()
    @Published public private(set) var drawingSkipped = false
    /// The key the arrow keys move.
    @Published public var selected: String?
    @Published public var name = ""
    @Published public var brand = ""
    @Published public private(set) var reviewing = false

    private var session: LearningSession?
    private var decoder = LearningDecoder(nil)
    private var teacher = CapTeacher(nil)
    private var seen: [[UInt8]] = []
    private var skipped: Set<KeySource> = []
    private var nextNumber = 1
    /// New keys down together: nothing is added until all are up.
    private var tooMany = false
    private struct Snapshot { var keys: [TaughtDevice.Key]; var skipped: Set<KeySource>; var nextNumber: Int }
    private var undoKeys: [Snapshot] = []
    private var undoDrawing: [DeviceSketch] = []
    private var sketchMade = false
    private var namedFromDevice: String?

    public init(access: LearningAccess, rules: LearningRules = .standard, known: @escaping (Int, Int) -> LearningCheck.Known?,
                taken: @escaping () -> Set<String>, now: @escaping () -> TimeInterval, review: @escaping @MainActor (Data, String) async -> Bool) {
        self.access = access; self.rules = rules; self.known = known; self.taken = taken; self.now = now; self.review = review
    }

    // MARK: Step 1

    /// The device picked in step 1; from step 2 on, the one taken on (it stays while it is unplugged).
    public var chosen: LearnableDevice? { step == .choose ? devices.first { $0.id == chosenID } : picked }
    @Published public private(set) var picked: LearnableDevice?
    public var available: [LearnableDevice] { devices.filter(\.canBeAdded) }
    public var unavailable: [LearnableDevice] { devices.filter { !$0.canBeAdded } }

    /// Reads the list again (the window does this when a device comes or goes). The choice stays while its device is there
    /// and can be added; else the first that can be added is chosen.
    public func refreshDevices() {
        devices = LearningCheck.devices(access.allInterfaces(), known: known)
        if step == .choose, chosen?.canBeAdded != true { chosenID = available.first?.id }
    }

    /// Is the chosen device there now? ("Listen Again" is off until it is back.)
    public var deviceIsThere: Bool { chosen.map { LearningCheck.find($0, in: access.allInterfaces()) != nil } ?? false }

    // MARK: Moving between steps

    public var canContinue: Bool {
        switch step {
        case .choose: chosen?.canBeAdded == true
        case .before: false                                                  // only Start goes on
        case .keys: true
        case .cap: capComplete
        case .drawing: true
        case .summary: false
        }
    }
    /// Return belongs to the name field while a key is being named: the way on is then not the default button.
    public var continueIsDefault: Bool { !(step == .keys && naming != nil) }
    public var capComplete: Bool { CapMovement.allCases.allSatisfy { cap[$0] != nil || skippedMovements.contains($0) } }
    /// Skip the Cap: off when there are no keys (a device needs a key or a movement).
    public var canSkipCap: Bool { !keys.isEmpty }
    public var canReview: Bool { !name.trimmed.isEmpty && !brand.trimmed.isEmpty && !reviewing }

    public func goOn() {
        switch step {
        case .choose:
            guard let device = chosen, device.canBeAdded else { return }
            // Another device than the one taught so far: nothing of that one is kept.
            if let picked, picked.id != device.id { forgetLesson() }
            picked = device
            if namedFromDevice != device.id { name = Self.shown(device.name); brand = Self.shown(device.brand); namedFromDevice = device.id }
            before = .ready; step = .before
        case .keys: commitNaming(); teacher.reset(); movement = nextMovement(after: nil) ?? .right; capPrompt = capComplete ? .done : .asking; step = .cap
        case .cap: guard capComplete else { return }; capSkipped = false; enterDrawing()
        case .drawing: drawingSkipped = false; step = .summary
        case .before, .summary: break
        }
    }

    public func goBack() {
        switch step {
        case .choose: break
        case .before: step = .choose; refreshDevices()
        case .keys: commitNaming(); session?.stop(.leftStep); step = .before
        case .cap: step = .keys
        case .drawing: step = .cap
        case .summary: step = .drawing
        }
    }

    // MARK: Step 2 and the session

    /// The only way listening starts.
    public func start() {
        guard let device = chosen else { return }
        let session = LearningSession(device: device, access: access, rules: rules, known: known, now: now,
                                      onReport: { [weak self] bytes, time in self?.received(bytes, at: time) },
                                      onEnd: { [weak self] end in self?.ended(end) })
        switch session.start() {
        case .listening:
            self.session = session
            if decoderFor != device.id {
                let descriptor = session.device.interface.flatMap { try? HIDDescriptor.parse($0.descriptor) }
                decoder = LearningDecoder(descriptor); teacher = CapTeacher(descriptor); decoderFor = device.id
            }
            listening = .on; refusedNow = nil; keyPrompt = keyPrompt == .two ? .waiting : keyPrompt
            if step == .before { step = .keys }
            tick()
        case .refused(let code): before = .refused(code); step = .before
        case .needsPermission: before = .permission; step = .before
        case .cannotOpen: before = .cannotOpen; step = .before
        case .gone: before = .cannotOpen; refreshDevices(); step = .before
        }
    }
    private var decoderFor: String?

    /// "Listen Again" after Stop, time up or unplugging: a new session of the full length.
    public func listenAgain() { guard listening != .on, deviceIsThere else { return }; start() }
    public func stop() { session?.stop(.stopped) }
    /// "10 More Minutes": the time back at 10:00, or a new session once the time is up.
    public func moreTime() { if session?.isListening == true { session?.extend(); tick() } else { listenAgain() } }
    /// The window came to the front: a permission given in System Settings meanwhile is tried at once.
    public func windowBecameKey() { if step == .before, before == .permission, access.inputMonitoring() == .granted { start() } }
    /// 3DxWare would read the chosen device while 3DconnexionHelper runs: step 2 and the device's page say so.
    public var isThreeDxWareDevice: Bool { chosen.map { DeviceDrivers.is3DxWareDevice(vendorID: $0.vendorID, productID: $0.productID) } ?? false }

    /// What was taught of the device picked before.
    private func forgetLesson() {
        session?.stop(.leftStep); session = nil
        keys = []; skipped = []; nextNumber = 1; undoKeys = []; naming = nil; draft = ""; lit = []; tooMany = false; keyPrompt = .waiting
        cap = [:]; skippedMovements = []; capPrompt = .asking; bars = [:]; capSkipped = false; movement = .right; seen = []
        sketch = DeviceSketch(); sketchMade = false; undoDrawing = []; drawingSkipped = false; selected = nil
        decoder = LearningDecoder(nil); teacher = CapTeacher(nil); decoderFor = nil
        listening = .off; refusedNow = nil
    }

    /// "Choose Another Device": stops listening and goes back to step 1.
    public func chooseAnother() { session?.stop(.leftStep); before = .ready; step = .choose; refreshDevices() }

    /// The window calls this a few times a second: the bar, the end of the time, and keys of vendor bytes that settled.
    public func tick() {
        session?.tick()
        if let session, session.isListening {
            handle(decoder.tick(at: session.elapsed))
            secondsLeft = session.secondsLeft; offersMoreTime = session.offersMoreTime; nothingHeard = session.nothingHeard
        } else {
            nothingHeard = false; offersMoreTime = listening == .timeUp
        }
    }

    private func ended(_ end: LearningSession.End) {
        decoder.release(); lit = []; tooMany = false
        if keyPrompt == .two { keyPrompt = .waiting }
        switch end {
        case .timeUp: listening = .timeUp
        case .unplugged: listening = .unplugged; refreshDevices()
        case .stopped: listening = .stopped
        case .refused: listening = .refused; refusedNow = session?.refusal; refreshDevices()
        case .windowClosed, .leftStep, .appQuit, .sleep, .macLocked: listening = .stopped
        }
        secondsLeft = 0; nothingHeard = false; offersMoreTime = end == .timeUp
    }

    /// The window closes (Cancel, Escape, the close button, Discard): listening stops.
    public func close() { commitNaming(); session?.stop(.windowClosed) }
    /// Closing asks first once something was found.
    public var asksBeforeClosing: Bool { !keys.isEmpty || !cap.isEmpty }

    // MARK: Reports

    func received(_ bytes: [UInt8], at time: TimeInterval) {
        nothingHeard = false
        switch step {
        case .keys:
            handle(decoder.read(bytes, at: time))
        case .cap:
            // Keys still light their rows; their bytes are never an axis.
            handle(decoder.read(bytes, at: time))
            teacher.keyBytes = Set(keys.map { CapTeacher.place($0.source.report, Self.byte($0.source)) })
            if seen.count < rules.keptCapReports { seen.append(bytes) }
            if capPrompt != .done, let outcome = teacher.read(bytes, for: movement, taught: cap) { learned(outcome) }
            refreshBars(bytes)
        default: break
        }
    }

    private func handle(_ events: [LearningDecoder.Event]) {
        guard !events.isEmpty else { return }
        for event in events {
            switch event {
            case .renamed(let old, let new):
                if let index = keys.firstIndex(where: { $0.source == old }) { keys[index].source = new }
                if skipped.remove(old) != nil { skipped.insert(new) }
            case .up(let source):
                if let key = keys.first(where: { $0.source == source }) { lit.remove(key.id) }
            case .down(let source):
                guard !skipped.contains(source) else { continue }
                if let key = keys.first(where: { $0.source == source }) {
                    lit.insert(key.id)
                    if step == .keys { commitNaming(); keyPrompt = .known(key.id) }
                    continue
                }
                guard step == .keys, !tooMany else { continue }
                guard keys.count < rules.maxKeys else { commitNaming(); keyPrompt = .full; continue }
                let newDown = decoder.held.filter { held in !skipped.contains(held) && !keys.contains { $0.source == held } }
                if newDown.count > 1 { tooMany = true; keyPrompt = .two; continue }
                guard TaughtDevice(name: "", brand: "", vendorID: 0, productID: 0, usagePage: 0, usage: 0, keys: keys).accepts(source) else { continue }
                commitNaming()
                pushKeys()
                let key = TaughtDevice.Key(id: "key\(nextNumber)", name: defaultName(keys.count + 1), source: source)
                nextNumber += 1
                keys.append(key); lit.insert(key.id)
                naming = key.id; draft = key.name; keyPrompt = .heard(key.id)
            }
        }
        if tooMany, decoder.held.isEmpty { tooMany = false; keyPrompt = .waiting }
    }

    private static func byte(_ source: KeySource) -> Int {
        switch source { case .bit(_, let byte, _), .code(_, let byte, _): byte }
    }

    // MARK: Step 3: keys

    /// Return in the name field, or the next key: the name is kept. Empty goes back to "Key n"; at most 40 characters.
    public func rename(_ id: String, to text: String) {
        guard let index = keys.firstIndex(where: { $0.id == id }) else { return }
        var value = RecipeText.fitted(text.trimmed, limit: Self.keyNameLength)
        if value.isEmpty { value = defaultName(index + 1) }
        if naming == id { draft = value }
        guard value != keys[index].name else { return }
        pushKeys()
        keys[index].name = value
    }

    /// The name field lost the focus, Return, the next key: the draft becomes the key's name.
    public func commitNaming() {
        guard let id = naming else { return }
        naming = nil
        rename(id, to: draft)
        if case .heard = keyPrompt { keyPrompt = .waiting }
    }
    /// Escape in the field: the name stays as it was.
    public func cancelNaming() { guard naming != nil else { return }; naming = nil; if case .heard = keyPrompt { keyPrompt = .waiting } }
    /// Click a name to change it: a field in its row.
    public func beginNaming(_ id: String) {
        guard let key = keys.first(where: { $0.id == id }) else { return }
        commitNaming()
        naming = id; draft = key.name
    }

    /// Skip This Key: out of the list, and ignored until Undo.
    public func skipKey() {
        guard case .heard(let id) = keyPrompt, let key = keys.first(where: { $0.id == id }) else { return }
        pushKeys()
        skipped.insert(key.source); keys.removeAll { $0.id == id }; lit.remove(id)
        naming = nil; draft = ""; keyPrompt = .waiting
    }

    public func remove(_ id: String) {
        guard keys.contains(where: { $0.id == id }) else { return }
        if naming != id { commitNaming() }
        pushKeys()
        keys.removeAll { $0.id == id }; lit.remove(id)
        if naming == id { naming = nil }
        if keyPrompt == .heard(id) || keyPrompt == .known(id) || keyPrompt == .full { keyPrompt = .waiting }
    }

    public var canUndo: Bool { step == .drawing ? !undoDrawing.isEmpty : !undoKeys.isEmpty }
    /// Takes back the last add, skip, remove or rename (on the drawing: the last move or Arrange). A name being typed is
    /// dropped, not kept: with the field of a new key open, Undo takes the key back.
    public func undo() {
        if step == .drawing { if let last = undoDrawing.popLast() { sketch = last }; return }
        naming = nil; draft = ""
        guard let last = undoKeys.popLast() else { return }
        keys = last.keys; skipped = last.skipped; nextNumber = last.nextNumber
        naming = nil; keyPrompt = .waiting; lit = lit.filter { id in keys.contains { $0.id == id } }
    }

    private func pushKeys() { undoKeys.append(Snapshot(keys: keys, skipped: skipped, nextNumber: nextNumber)); if undoKeys.count > 200 { undoKeys.removeFirst() } }

    // MARK: Step 4: cap

    public func state(of movement: CapMovement) -> CapState {
        if cap[movement] != nil, !(capPrompt != .done && movement == self.movement) { return .learned }
        if skippedMovements.contains(movement) { return .skipped }
        return movement == self.movement && capPrompt != .done ? .now : .next
    }

    /// Click a movement: it is taught again.
    public func teach(_ movement: CapMovement) {
        self.movement = movement; skippedMovements.remove(movement); teacher.reset(); capPrompt = .asking
    }

    public func skipMovement() {
        guard capPrompt != .done else { return }
        skippedMovements.insert(movement); cap[movement] = nil; teacher.reset()
        advance()
    }

    /// Skip the Cap: to the drawing without one. What was learned stays for Go Back but is not in the recipe.
    public func skipCap() {
        guard canSkipCap else { return }
        capSkipped = true
        enterDrawing()
    }

    private func learned(_ outcome: CapTeacher.Outcome) {
        switch outcome {
        case .learned(let axis): cap[movement] = axis; advance()
        case .unclear: capPrompt = .unclear
        case .same(let other): capPrompt = .same(other)
        }
    }

    private func advance() {
        teacher.reset()
        if let next = nextMovement(after: movement) { movement = next; capPrompt = .asking } else { capPrompt = .done }
    }

    private func nextMovement(after: CapMovement?) -> CapMovement? {
        let all = CapMovement.allCases
        let start = after.flatMap { all.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        return (all[start...] + all[..<start]).first { cap[$0] == nil && !skippedMovements.contains($0) }
    }

    private func refreshBars(_ bytes: [UInt8]) {
        var bars: [CapMovement: Double] = [:]
        for (movement, axis) in cap { if let push = axis.push(movement, bytes) { bars[movement] = max(0, push) } }
        if capPrompt != .done { bars[movement] = teacher.live() }
        self.bars = bars
    }

    /// The axes as the recipe says them: their length settled from every report of the cap step.
    var settledCap: [CapMovement: TaughtAxis] {
        capSkipped ? [:] : CapTeacher.settled(cap, seen: seen, keyBytes: Set(keys.map { CapTeacher.place($0.source.report, Self.byte($0.source)) }))
    }

    // MARK: Step 5: drawing

    private func enterDrawing() {
        session?.stop(.leftStep)
        let hasCap = !capSkipped && !cap.isEmpty
        if !sketchMade || (sketch.cap != nil) != hasCap { sketch.arrange(keys.map(\.id), hasCap: hasCap); sketchMade = true; undoDrawing = [] }
        // Keys found or removed since: new ones go in rows only by Arrange; removed ones leave the drawing.
        for id in sketch.keys.keys where !keys.contains(where: { $0.id == id }) { sketch.remove(id) }
        step = .drawing
    }

    public var unplaced: [TaughtDevice.Key] { keys.filter { sketch.keys[$0.id] == nil } }

    public func setOutline(_ outline: DeviceSketch.Outline) { guard outline != sketch.outline else { return }; undoDrawing.append(sketch); sketch.outline = outline }
    public func place(_ id: String, at place: DeviceSketch.Place) { undoDrawing.append(sketch); sketch.place(id, at: place) }
    public func placeCap(at place: DeviceSketch.Place) { undoDrawing.append(sketch); sketch.placeCap(at: place) }
    /// Arrow keys: 1 step, with Shift 8.
    public func move(_ id: String, x: Int, y: Int) { undoDrawing.append(sketch); sketch.move(id, x: x, y: y) }
    public func arrange() { undoDrawing.append(sketch); sketch.arrange(keys.map(\.id), hasCap: !capSkipped && !cap.isEmpty) }
    public func skipDrawing() { drawingSkipped = true; step = .summary }

    // MARK: Step 6: summary and review

    public var placedCount: Int { keys.filter { sketch.keys[$0.id] != nil }.count }
    public var capCount: Int { capSkipped ? 0 : cap.count }

    /// What the recipe says; nil when nothing was taught.
    public func made() -> (data: Data, id: String, settingsKey: String)? {
        guard let device = session?.device ?? chosen, let interface = device.interface else { return nil }
        let taught = TaughtDevice(name: name.trimmed, brand: brand.trimmed, vendorID: device.vendorID, productID: device.productID,
                                  usagePage: interface.primaryUsagePage, usage: interface.primaryUsage, keys: keys, cap: settledCap,
                                  sketch: drawingSkipped ? nil : sketch)
        return taught.recipe(taken: taken())
    }

    /// Review…: the existing sheet. Cancel there comes back here with everything kept.
    public func startReview() async {
        guard canReview, let made = made() else { return }
        reviewing = true
        let approved = await review(made.data, made.id)
        reviewing = false
        if approved { onAdded?(made.settingsKey) }
    }

    // MARK: Texts from the device

    public static let keyNameLength = 40
    /// A name or brand as the device gives it, on one line and at most 40 characters.
    static func shown(_ text: String) -> String { RecipeText.fitted(text, limit: LearningCheck.shownLength) }
}

private extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
