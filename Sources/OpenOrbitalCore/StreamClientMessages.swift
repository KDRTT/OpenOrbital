import Foundation

// What a client may send over the motion stream, and the one strict decoder (docs/DESIGN-motion-stream.md, "Versioning and
// the hello", "Values from the app to its blocks", "Wire format of the state lines"). The text comes from another program:
// a message is taken whole or refused whole, never cut or repaired. Nothing a client sends can run anything.

/// A client's hello.
public struct StreamHello: Equatable, Sendable {
    public enum Profile: String, CaseIterable, Sendable {
        /// The messages of `StreamServerMessage`.
        case axes
        /// SolidCraft's navigation messages (step F4).
        case navigation
    }
    /// The highest stream version the client speaks.
    public var stream: Int
    /// For display only: the client's own claim.
    public var name: String
    public var profile: Profile
    public var axes: [StreamAxis]
    public var keys: Bool
    public var rate: Int
    public var blocks: Bool
    /// Version 2's `want.devices`: each device's cap as a stream of its own. Read only from a client that says version 2 or
    /// later; a version 1 client's field of that name is ignored, as every unknown field was.
    public var devices = false

    /// The version both sides use.
    public var version: Int { StreamLimits.negotiated(stream) }

    /// What the client gets: what it asked for and its app's recipe allows. Nil recipe: nothing. `devices` goes with the
    /// movement: granted whenever some axis is (no recipe field of its own: the same data, said per device).
    public func grant(by recipe: AppRecipe?) -> StreamServerMessage.Grant {
        let allowed = Set(recipe?.motion?.axes ?? [])
        let axes = axes.filter(allowed.contains)
        return .init(axes: axes, keys: keys && recipe?.commands.contains { $0.run == .stream } == true,
                     rate: rate, blocks: blocks && recipe?.blocks.contains(where: \.live) == true,
                     devices: devices && version >= 2 && !axes.isEmpty)
    }
}

/// New contents for one live block. A field left out is empty: each message replaces the one before.
public struct StreamShow: Equatable, Sendable {
    public var kind: String
    public var title: String?
    public var line: String?
    public var value: Double?
    public var unit: String?
    /// 0…1, drawn as a bar.
    public var level: Double?
    /// Version 2: the colour of the bar and the title, from a fixed palette. Read only from a client that speaks version 2.
    public var tone: StreamTone = .neutral
    /// Version 2: an installed icon's name (a built-in one, or `<prefix>.<name>` of an added icon set), drawn small before the
    /// title. One that is not installed draws nothing.
    public var icon: String?
}

/// A live block's tone (`show`'s `tone`, stream version 2): the colour of its bar and its title, and of its icon. Fixed
/// colours, chosen for the device's 16-bit panel and for contrast on the block's grey tile; a client never sends a colour.
/// The names are in clients' code: never rename one.
public enum StreamTone: String, CaseIterable, Sendable {
    /// As before version 2: a grey title, the screen's orange bar.
    case neutral
    /// All is well, ready, in reach.
    case go
    /// Take care: close to a limit.
    case warn
    /// Stop: a limit is reached, something went wrong.
    case alert
    /// A reward: a goal reached, a record.
    case gold

    /// The tone's colour as `#RRGGBB`; nil for `neutral`, which keeps the block's own grey title and orange bar.
    public var hex: String? {
        switch self {
        case .neutral: nil
        case .go: "#34C759"
        case .warn: "#FF9F0A"
        case .alert: "#FF453A"
        case .gold: "#FFD60A"
        }
    }

    /// The tone's colour; nil for `neutral`.
    public var colour: BlockColour? { hex.flatMap(BlockColour.init(hex:)) }
}

public enum StreamClientMessage: Equatable, Sendable {
    case hello(StreamHello)
    case show(StreamShow)
    /// The modes the app is in now, most specific first.
    case context([String])
    /// The app's own ids of the commands that cannot run now; `more`: the list was cut to fit the line.
    case unavailable([String], more: Bool)
    /// A type this version does not know: ignored, not an error.
    case unknown
}

/// Why a line was refused. `code` is stable; `field` is one of the protocol's own field names.
public struct StreamRefusal: Error, Equatable, Sendable {
    public var code: String
    public var field: String?
    /// True when the line is no message at all (too long, not JSON, nested too deep): the connection closes.
    public var isNoMessage = false

    static func noMessage(code: String) -> StreamRefusal { StreamRefusal(code: code, field: nil, isNoMessage: true) }
}

public enum StreamDecoder {
    /// The ids of commands in `unavailable`: the app's own, so wider than a recipe's (`sketch.line`, `plugin:x/y`).
    static let commandPattern = "[A-Za-z0-9._:/-]{1,64}"

    /// Reads one line (without its newline). `version`: the version both sides use (`StreamHello.version`), 1 before the
    /// hello; a `show`'s version 2 fields (`tone`, `icon`) are read only from 2 on, and for version 1 they are unknown fields,
    /// ignored as every unknown field always was. Throws `StreamRefusal` only.
    public static func read(_ line: Data, version: Int = 1) throws -> StreamClientMessage {
        guard line.count <= StreamLimits.maxLine else { throw StreamRefusal.noMessage(code: "too-long") }
        guard RecipeValidator.isUTF8Text(line) else { throw StreamRefusal.noMessage(code: "not-utf8") }
        guard RecipeValidator.depth(of: line) <= StreamLimits.maxDepth else { throw StreamRefusal.noMessage(code: "too-deep") }
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { throw StreamRefusal.noMessage(code: "not-json") }
        // A key named twice: this parser keeps the first value, a client's may keep the last. Refused as a bad line
        // (`duplicate-key`), never read; `field` only when the path is made of the protocol's own field names.
        do { try RecipeValidator.checkKeys(line) } catch RecipeError.duplicateKey(let path) {
            let names = path.split(whereSeparator: { $0 == "." || $0 == "[" || $0 == "]" }).filter { Int($0) == nil }
            throw StreamRefusal(code: "duplicate-key", field: names.allSatisfy { fieldNames.contains(String($0)) } ? path : nil)
        } catch { throw StreamRefusal.noMessage(code: "not-json") }
        let fields = RecipeValidator.Fields(object, path: "")
        do {
            // The recipes' own field reader and text rule: one set of checks for text from outside.
            switch try fields.string("t") {
            case "hello": return .hello(try hello(fields))
            case "show": return .show(try show(fields, version: version))
            case "context":
                guard let ids = LayoutContext.clean(try strings(fields, "ids")) else { throw RecipeError.badValue("ids", "") }
                return .context(ids)
            case "unavailable":
                let ids = try strings(fields, "commands")
                guard ids.allSatisfy({ RecipeValidator.matches($0, commandPattern) }) else { throw RecipeError.badValue("commands", "") }
                return .unavailable(ids, more: try fields.optionalBool("more") ?? false)
            default: return .unknown
            }
        } catch let error as RecipeError {
            throw StreamRefusal(code: error.code, field: error.path)
        }
    }

    private static func hello(_ fields: RecipeValidator.Fields) throws -> StreamHello {
        let stream = try fields.int("stream")
        let name = try fields.text("name", min: 1, max: 40)
        let profileName = try fields.string("profile")
        guard let profile = StreamHello.Profile(rawValue: profileName) else { throw RecipeError.badValue("profile", profileName) }
        let want = try fields.optionalObject("want")
        // An optional field that is null counts as left out, as in a recipe.
        let axes = try want.map { try $0.optionalArray("axes") == nil ? [] : self.axes($0) } ?? []
        var rate = StreamLimits.defaultRate
        if let want, !(want.dictionary["rate"] is NSNull), want.dictionary["rate"] != nil { rate = try want.int("rate") }
        guard StreamLimits.rates.contains(rate) else { throw RecipeError.badValue("want.rate", String(rate)) }
        // Version 2's field, read only from a client that speaks it: for a version 1 client it is an unknown field, ignored.
        let devices = stream >= 2 ? try want?.optionalBool("devices") ?? false : false
        return StreamHello(stream: stream, name: name, profile: profile, axes: axes, keys: try want?.optionalBool("keys") ?? false,
                           rate: rate, blocks: try want?.optionalBool("blocks") ?? false, devices: devices)
    }

    /// A list of axes, each a stream axis and none twice (a hello's `want.axes`, a recipe's `motion.axes`).
    static func axes(_ fields: RecipeValidator.Fields) throws -> [StreamAxis] {
        var out: [StreamAxis] = []
        for name in try strings(fields, "axes") {
            guard let axis = StreamAxis(rawValue: name) else { throw RecipeError.badValue(fields.path("axes"), name) }
            guard !out.contains(axis) else { throw RecipeError.duplicate(name, at: fields.path("axes")) }
            out.append(axis)
        }
        return out
    }

    private static func show(_ fields: RecipeValidator.Fields, version: Int) throws -> StreamShow {
        let kind = try fields.string("kind")
        guard RecipeValidator.matches(kind, RecipeValidator.commandPattern) else { throw RecipeError.badValue("kind", kind) }
        let title = try fields.optionalText("title", min: 1, max: 24)
        let line = try fields.optionalText("line", max: 40)
        let unit = try fields.optionalText("unit", max: 6)
        var show = StreamShow(kind: kind, title: title, line: line, value: try number(fields, "value", -1e9...1e9), unit: unit,
                              level: try number(fields, "level", 0...1))
        // Version 2's fields, read only when both sides speak it: for a version 1 client they are unknown, ignored.
        guard version >= 2 else { return show }
        if let name = try fields.optionalString("tone") {
            guard let tone = StreamTone(rawValue: name) else { throw RecipeError.badValue("tone", name) }
            show.tone = tone
        }
        if let icon = try fields.optionalString("icon") {
            // A name by the icon rule, never a path or a picture; whether it is installed is the drawing's question.
            guard RecipeValidator.matches(icon, RecipeValidator.iconPattern) else { throw RecipeError.badValue("icon", icon) }
            show.icon = icon
        }
        return show
    }

    /// What a notice may say of a line that was refused, read again on its own: its type when it is a type's name, and for
    /// a `show` its `kind` when that passes the recipes' pattern. Nothing else of the line is ever read for a notice.
    static func peek(_ line: Data) -> (of: String?, kind: String?) {
        guard line.count <= StreamLimits.maxLine, RecipeValidator.depth(of: line) <= StreamLimits.maxDepth,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return (nil, nil) }
        let type = (object["t"] as? String).flatMap { RecipeValidator.matches($0, typePattern) ? $0 : nil }
        let kind = type == "show" ? (object["kind"] as? String).flatMap { RecipeValidator.matches($0, RecipeValidator.commandPattern) ? $0 : nil } : nil
        return (type, kind)
    }

    /// The protocol's own field names, the only ones a refusal's `field` may repeat.
    static let fieldNames: Set<String> = ["t", "stream", "name", "profile", "want", "axes", "keys", "rate", "blocks", "devices",
                                          "kind", "title", "line", "value", "unit", "level", "tone", "icon", "ids", "commands", "more"]

    /// A message type's name, as a notice may repeat it (a newer version's type too).
    static let typePattern = "[a-z][a-z0-9-]{0,23}"

    private static func strings(_ fields: RecipeValidator.Fields, _ key: String) throws -> [String] {
        try fields.array(key).map { value in
            guard let text = value as? String else { throw RecipeError.wrongType(fields.path(key)) }
            return text
        }
    }

    private static func number(_ fields: RecipeValidator.Fields, _ key: String, _ range: ClosedRange<Double>) throws -> Double? {
        guard let value = fields.dictionary[key], !(value is NSNull) else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { throw RecipeError.wrongType(key) }
        guard number.doubleValue.isFinite, range.contains(number.doubleValue) else { throw RecipeError.badValue(key, "") }
        return number.doubleValue
    }
}

/// One client's side of the conversation: hello first, then only what its app's recipe allows, within the limits. The
/// server feeds it each line with a monotonic clock and does what it answers. It never waits and never throws.
public struct StreamSession: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The hello, once: answer with `StreamServerMessage.hello` and `granted`.
        case hello(StreamHello, granted: StreamServerMessage.Grant)
        /// New contents for a live block of this app.
        case show(StreamShow)
        /// The app's modes now, only those its recipe lists, most specific first (none: the app's own screen).
        case context([String])
        /// A `show` or `context` past its limit. The session keeps the newest (per block); `due` gives it later, so the
        /// last state always arrives.
        case held
        case unavailable([String], more: Bool)
        /// Nothing to do: an unknown type, or a message that is not allowed (with the reason, for the log).
        case ignored(StreamRefusal?)
        /// Send this, then close.
        case close(StreamServerMessage?)
        /// Version 2: notices of refused lines to send as events (`StreamClient` adds them after the session's outcome; the
        /// session itself never returns this).
        case notices([StreamServerMessage])
    }

    /// The recipe of the app that the client's code signature names; nil when no recipe in use names it.
    public private(set) var recipe: AppRecipe?
    public private(set) var hello: StreamHello?
    public private(set) var granted: StreamServerMessage.Grant?
    private var limiter = StreamRateLimiter()
    /// Held back, at most one per live block, in the order their blocks first waited.
    private var heldShows: [StreamShow] = []
    private var heldContext: [String]?
    /// Version 2's notices: those not taken yet, those said already on this connection (since the recipe last changed), and
    /// how many in all. Bounded by `StreamLimits.maxNotices`.
    private var notices: [StreamServerMessage] = []
    private var noticed = Set<StreamNotice>()
    private var noticeCount = 0

    /// The notices of refused lines made since the last call, to send as events.
    public mutating func takeNotices() -> [StreamServerMessage] {
        defer { notices = [] }
        return notices
    }

    /// True once the server has let the client in (`use`, or a session made with its recipe): a program the user has not
    /// approved, or refuses, never hears a notice, and none comes before the server's hello.
    private var admitted: Bool

    /// True when the client speaks version 2 with the `axes` profile and is let in: only then is it told what was refused.
    /// SolidCraft's `navigation` profile never is, whatever version it says (its parser was not made for new messages).
    private var hearsNotices: Bool { admitted && hello?.profile == .axes && (hello?.version ?? 1) >= 2 }

    /// Notes a notice, at most once per distinct notice and `StreamLimits.maxNotices` in all.
    private mutating func notice(_ notice: StreamNotice) {
        guard hearsNotices, noticeCount < StreamLimits.maxNotices, noticed.insert(notice).inserted else { return }
        noticeCount += 1
        notices.append(.refused(notice))
    }

    /// True while something waits: the server then asks `due` a few times a second.
    public var hasHeld: Bool { !heldShows.isEmpty || heldContext != nil }

    public init(recipe: AppRecipe?) { self.recipe = recipe; admitted = recipe != nil }

    /// The app's recipe changed while the client is connected: what it may send follows at once. Returns the new grant.
    public mutating func use(_ recipe: AppRecipe?) -> StreamServerMessage.Grant? {
        self.recipe = recipe
        admitted = true
        granted = hello?.grant(by: recipe)
        // What was refused under the old recipe may be said again (within the connection's count).
        noticed = []
        // What waits must still be allowed: nothing of a recipe that is gone comes later.
        heldShows = heldShows.filter { allows($0) }
        heldContext = known(heldContext ?? [], keep: heldContext != nil)
        return granted
    }

    /// What was held back and may go now, oldest block first.
    public mutating func due(now: TimeInterval) -> [Outcome] {
        var out: [Outcome] = []
        if let ids = heldContext, limiter.context(now: now) { heldContext = nil; out.append(.context(ids)) }
        while !heldShows.isEmpty, limiter.show(now: now) { out.append(.show(heldShows.removeFirst())) }
        return out
    }

    private func allows(_ show: StreamShow) -> Bool {
        granted?.blocks == true && recipe?.blocks.contains { $0.live && $0.kind == show.kind } == true
    }

    /// The ids the recipe lists; nil when it lists no contexts at all (or `keep` is false).
    private func known(_ ids: [String], keep: Bool = true) -> [String]? {
        guard keep, let contexts = recipe?.contexts, !contexts.isEmpty else { return nil }
        return ids.filter { id in contexts.contains { $0.id == id } }
    }

    public mutating func receive(_ line: Data, now: TimeInterval) -> Outcome {
        if hello != nil, !limiter.line(now: now) { return .close(.bye(.limit)) }
        let message: StreamClientMessage
        do {
            message = try StreamDecoder.read(line, version: hello?.version ?? 1)
        } catch {
            let refusal = error as? StreamRefusal ?? .noMessage(code: "not-json")
            if refusal.isNoMessage {
                // No message at all: the connection closes; a version 2 client is told why, with nothing from the line.
                guard hearsNotices, noticeCount < StreamLimits.maxNotices else { return .close(nil) }
                return .close(.refused(StreamNotice(of: nil, code: refusal.code)))
            }
            guard hello != nil else { return .close(refusal.field == "t" ? nil : .helloError(field: refusal.field)) }
            let peeked = StreamDecoder.peek(line)
            return refused(refusal, now: now, StreamNotice(of: refusal.field == "t" ? nil : peeked.of, code: refusal.code, field: refusal.field, kind: peeked.kind))
        }
        guard hello != nil else {
            guard case .hello(let hello) = message else { return .close(nil) }
            // The lower of the two versions (`StreamHello.version`): any client from version 1 on can talk to this app.
            guard hello.stream >= 1 else { return .close(.versionError) }
            self.hello = hello
            let granted = hello.grant(by: recipe)
            self.granted = granted
            return .hello(hello, granted: granted)
        }
        switch message {
        case .hello: return refused(StreamRefusal(code: "second-hello", field: "t"), now: now, StreamNotice(of: "hello", code: "second-hello", field: "t"))
        case .unknown:
            // Not counted, as before (a newer version's message); a version 2 client hears that this one does not know it.
            notice(StreamNotice(of: StreamDecoder.peek(line).of, code: "unknown-type", field: "t"))
            return .ignored(nil)
        case .show(let show):
            guard granted?.blocks == true else {
                return refused(StreamRefusal(code: "not-granted", field: "t"), now: now, StreamNotice(of: "show", code: "not-granted", field: "t", kind: show.kind))
            }
            guard allows(show) else {
                return refused(StreamRefusal(code: "not-a-live-block", field: "kind"), now: now, StreamNotice(of: "show", code: "not-a-live-block", field: "kind", kind: show.kind))
            }
            // Behind what waits already, so a busy block can't keep another one waiting.
            if heldShows.isEmpty, limiter.show(now: now) { return .show(show) }
            if let index = heldShows.firstIndex(where: { $0.kind == show.kind }) { heldShows[index] = show } else { heldShows.append(show) }
            return .held
        case .context(let ids):
            // Refused, never read as "no mode": that would clear a mode set another way.
            guard let known = known(ids) else {
                return refused(StreamRefusal(code: "no-contexts", field: "t"), now: now, StreamNotice(of: "context", code: "no-contexts", field: "t"))
            }
            // An id the recipe does not list is left out, as before (not a refusal); a version 2 client hears which.
            for id in ids where !known.contains(id) { notice(StreamNotice(of: "context", code: "unknown-context", field: "ids", id: id)) }
            let ids = known
            if limiter.context(now: now) { heldContext = nil; return .context(ids) }
            heldContext = ids
            return .held
        case .unavailable(let ids, let more):
            guard recipe?.commands.isEmpty == false else {
                return refused(StreamRefusal(code: "no-commands", field: "t"), now: now, StreamNotice(of: "unavailable", code: "no-commands", field: "t"))
            }
            return .unavailable(ids, more: more)
        }
    }

    /// A refused line counts toward the limit as before; a version 2 client is told (`notice`), and at the limit hears the
    /// last refusal's code in its `bye`.
    private mutating func refused(_ refusal: StreamRefusal, now: TimeInterval, _ notice: StreamNotice) -> Outcome {
        guard limiter.refusal(now: now) else { return .close(hearsNotices ? .byeRefused(code: refusal.code) : .bye(.limit)) }
        self.notice(notice)
        return .ignored(refusal)
    }
}

/// Counts one client's lines, shows, contexts and refused messages, each in a sliding window. Pure: the clock comes in; its
/// memory is bounded by the limits.
struct StreamRateLimiter: Sendable {
    private var lines: [TimeInterval] = []
    private var shows: [TimeInterval] = []
    private var contexts: [TimeInterval] = []
    private var refusals: [TimeInterval] = []

    /// True, and counted, when fewer than `limit` came in the last `window` seconds.
    private static func take(_ times: inout [TimeInterval], limit: Int, window: TimeInterval, now: TimeInterval) -> Bool {
        times.removeAll { now - $0 >= window }
        guard times.count < limit else { return false }
        times.append(now)
        return true
    }

    /// False past `maxLines` lines in any `lineWindow` seconds: 50 a second, with room for a burst.
    mutating func line(now: TimeInterval) -> Bool { Self.take(&lines, limit: StreamLimits.maxLines, window: StreamLimits.lineWindow, now: now) }
    mutating func show(now: TimeInterval) -> Bool { Self.take(&shows, limit: StreamLimits.showsPerSecond, window: 1, now: now) }
    mutating func context(now: TimeInterval) -> Bool { Self.take(&contexts, limit: StreamLimits.contextsPerSecond, window: 1, now: now) }
    /// False past `maxRefusals` in `refusalWindow` seconds.
    mutating func refusal(now: TimeInterval) -> Bool { Self.take(&refusals, limit: StreamLimits.maxRefusals, window: StreamLimits.refusalWindow, now: now) }
}
