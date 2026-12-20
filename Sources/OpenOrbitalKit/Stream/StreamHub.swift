import Foundation
import OpenOrbitalBridge
import OpenOrbitalCore

// The motion stream's server without its socket (docs/DESIGN-motion-stream.md, "The server"): who may connect, who receives
// now, what is sent when. It knows no device and no window: cap reports and the situation come in, lines go out. The clock
// comes in too, so a test needs no real time.

/// What a program that no recipe's team vouches for would get if the user allows it: the question says exactly this.
public struct StreamOffer: Hashable, Sendable {
    public var program: StreamProgram
    /// What it calls itself in its hello: its own word.
    public var name: String
    /// The app it claims to be by its signature's identifier, and that app's recipe, when one in use speaks the stream: it
    /// would get that recipe. Nil: a program without one, which gets the movement alone.
    public var claimedApp: String?
    public var recipeName: String?
    /// The cap's movement (also SolidCraft's navigation), and whether also while another app is in front.
    public var movement: Bool
    public var background: Bool
    /// The recipe's `stream` keys, live blocks and modes.
    public var keys: Int
    public var blocks: Int
    public var modes: Int

    public init(program: StreamProgram, name: String, claimedApp: String? = nil, recipeName: String? = nil, movement: Bool, background: Bool,
                keys: Int, blocks: Int, modes: Int) {
        self.program = program; self.name = name; self.claimedApp = claimedApp; self.recipeName = recipeName
        self.movement = movement; self.background = background; self.keys = keys; self.blocks = blocks; self.modes = modes
    }
}

/// What decides who receives the cap.
struct StreamSituation: Equatable {
    /// The cap's app (in front, locked into, or the cap kept on it), and its process when it is the active app.
    var app: String?
    var pid: pid_t?
    /// The device is locked into an app.
    var locked = false
    var macLocked = false
    /// A built-in part uses the cap now: Claude's tilt scrolling, or SolidCraft's navigation bridge.
    var taken = false
}

@MainActor
public final class StreamHub {
    /// After this long without a report a cap that was off rest counts as at rest: the device went away, and an app must not
    /// keep the last speed (the keep-alive would repeat it for ever).
    static let reportTimeout: TimeInterval = 0.25
    /// The most programs waiting for the user's answer.
    static let maxQuestions = 4
    /// The most connections of programs that are not let in yet and that no recipe or approval knows, one for each program:
    /// the rest of the socket's 8 stays free for the apps that are known.
    static let maxUnknown = 4
    /// An event goes out at once while fewer bytes than this wait for the client; otherwise it waits in order.
    static let eventRoom = 4096

    private let settings: AppSettings
    private let registry: RecipeRegistry
    private let now: () -> TimeInterval

    /// Asks the user about a program no recipe's team vouches for, with what it would get. `decide` is the answer.
    public var ask: ((StreamOffer) -> Void)?
    /// The question is void: the program left, or own mode stopped.
    public var withdrawQuestion: ((StreamProgram) -> Void)?
    /// The device's name for the hellos; the navigation profile's is the one SolidCraft leaves to us.
    var deviceName: () -> String = { DeviceKind.spaceMouseEnterprise.displayName }
    var claimedDevice: () -> String = { "SpaceMouse Enterprise" }
    /// The devices own mode reads a cap of (the Enterprise, the SpaceMouse Wireless while its receiver has it), and the added
    /// devices with a cap that are listening: version 2's `devices`. A change sends those clients a new hello.
    public var ownDevices: [DeviceKind] = [.spaceMouseEnterprise] { didSet { if ownDevices != oldValue { followDevices() } } }
    public var addedDevices: [DeviceKind] = [] { didSet { if addedDevices != oldValue { followDevices() } } }
    /// The modes an app says it is in (none: it left).
    var onContext: (([String], _ app: String) -> Void)?
    /// An app's own commands that can't start now; empty when it went.
    var onUnavailable: (([String], _ app: String) -> Void)?
    /// The values of the live blocks changed, by block kind.
    var onLive: (([String: StreamShow]) -> Void)?
    /// A client came or went.
    public var onChange: (() -> Void)?
    /// `tick` is wanted about every 10 ms, or not any more.
    var onTicking: ((Bool) -> Void)?
    public var log: ((String) -> Void)?

    public init(settings: AppSettings, registry: RecipeRegistry = .shared, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.settings = settings; self.registry = registry; self.now = now
    }

    // MARK: Clients

    /// One run of motion messages to a client, with its own count, clock, rate and rest: version 1's single one, or one
    /// device's in version 2 (`grant.devices`).
    private final class Channel {
        var writer: StreamMotionWriter
        /// The last motion message sent was rest (or none was sent).
        var resting = true
        /// A report came that was not sent yet.
        var fresh = false
        var lastSent: TimeInterval = 0
        var nextDue: TimeInterval = 0
        init(_ writer: StreamMotionWriter) { self.writer = writer }
        /// The device's id; nil for version 1's single stream.
        var device: String? { writer.device }
    }

    private final class Peer {
        let client: StreamClient
        var hello: StreamHello?
        /// Set once it is let in.
        var recipe: AppRecipe?
        var grant = StreamServerMessage.Grant(axes: [], keys: false, rate: StreamLimits.defaultRate, blocks: false)
        /// Version 1's stream, and version 2's without `devices`: the pushed device's cap.
        let single = Channel(StreamMotionWriter(axes: []))
        /// With `grant.devices`: one stream for each device that reported while this client received, in that order.
        var channels: [Channel] = []
        /// The devices the last hello listed (version 2 with `devices`).
        var sentDevices: [StreamServerMessage.Device]?
        var receiving = false
        var events: [String] = []
        var turnsLocked = false
        var saidContext = false
        var saidUnavailable = false
        /// A recipe or an approval knew the program when it connected.
        let known: Bool
        init(_ client: StreamClient, known: Bool) { self.client = client; self.known = known }

        var isIn: Bool { recipe != nil }
        var allChannels: [Channel] { [single] + channels }
        /// The stream of this device, made when it is first needed.
        func channel(_ device: String) -> Channel {
            if let channel = channels.first(where: { $0.device == device }) { return channel }
            let channel = Channel(StreamMotionWriter(axes: grant.axes, device: device))
            channels.append(channel)
            return channel
        }
        /// Something is still to be sent: a rest, or a report.
        var moving: Bool { allChannels.contains { !$0.resting || $0.fresh } }
        var navigates: Bool { isIn && hello?.profile == .navigation }
        var wantsMotion: Bool { isIn && hello?.profile == .axes && !grant.axes.isEmpty }
        /// One connection for each: an app, or a process of a program without a recipe.
        var place: String? { recipe.map { $0.id.isEmpty ? "pid \(client.program.pid)" : $0.app } }
    }

    /// In order of arrival.
    private var peers: [Peer] = []
    private var questions: [StreamProgram] = []
    /// Programs the user refused, until the app quits: they reconnect, and must not ask again and again.
    private var refused: Set<String> = []
    /// Approved while the settings may not be written (they are a newer app's): for this run only.
    private var approvedNow: Set<String> = []
    private var situation = StreamSituation()
    private typealias Report = (kind: DeviceKind, report: [Int], at: TimeInterval)
    /// The device whose cap is in use for the single stream, and its last report.
    private var source: Report?
    /// Each device's last report, by its id: version 2's streams.
    private var reports: [String: Report] = [:]
    /// Each device's axis table and overall speed for each app, read once until the settings change (`refresh`).
    private var axes: [String: (table: StreamAxes, speed: Double)] = [:]
    private var live: [String: (peer: ObjectIdentifier, show: StreamShow)] = [:]
    /// Keys held down, by the device's key: the command and who was told.
    private var held: [String: (command: String, peer: Peer)] = [:]
    /// Clients to close once the work at hand is done (`settle`).
    private var tooSlow: [Peer] = []
    private var ticking = false
    /// SolidCraft's rotation lock: its client gets no turns.
    var rotationLocked = false { didSet { if rotationLocked != oldValue { pump(); settle() } } }

    /// The bundle ids (or identifiers) of the apps that are in.
    public var connectedApps: [String] { peers.compactMap { $0.recipe?.app } }

    private func same(_ a: StreamProgram, _ b: StreamProgram) -> Bool { a.key == b.key }

    private enum Admission { case recipe(AppRecipe), no, ask }

    private func admission(_ program: StreamProgram) -> Admission {
        let recipe = registry.apps.first { $0.app == program.identifier }
        // Only the team the recipe names proves the app. Any team can sign with any identifier.
        if let recipe, proves(program, recipe) { return recipe.usesStream ? .recipe(recipe) : .no }
        // A signed app whose recipe gives it nothing over the stream: no question.
        if let recipe, !recipe.usesStream, program.isProven { return .no }
        if approved(program) {
            if let recipe, recipe.usesStream { return .recipe(recipe) }
            return .recipe(.approvedProgram(identifier: program.identifier, name: program.name))
        }
        return refused.contains(program.key) ? .no : .ask
    }

    /// Signed by the team the recipe names: the app itself.
    private func proves(_ program: StreamProgram, _ recipe: AppRecipe) -> Bool { recipe.team != nil && program.team == recipe.team }

    /// The user allowed this code at this path, or (proven by Apple's certificate) this team's program with this identifier.
    private func approved(_ program: StreamProgram) -> Bool {
        approvedNow.contains(program.key) || settings.streamApproved.contains { approval in
            if let team = approval.team { return program.team == team && program.identifier == approval.identifier }
            return approval.codeHash == program.codeHash && approval.path == program.path
        }
    }

    /// What the program would get once allowed.
    private func offer(_ program: StreamProgram, name: String) -> StreamOffer {
        let recipe = registry.apps.first { $0.app == program.identifier && $0.usesStream }
        guard let recipe else {
            return StreamOffer(program: program, name: name, movement: true, background: true, keys: 0, blocks: 0, modes: 0)
        }
        // SolidCraft's navigation profile gets the cap and the view keys.
        let navigation = recipe.provider == BuiltInProvider.solidcraft.rawValue
        let keys = recipe.commands.filter { command in
            if case .provider(let verb) = command.run { return navigation && verb?.hasPrefix("view.") == true }
            return command.run == .stream
        }
        return StreamOffer(program: program, name: name, claimedApp: recipe.app, recipeName: recipe.name,
                           movement: recipe.motion != nil || navigation, background: recipe.motion != nil && receivesInBackground(recipe),
                           keys: keys.count, blocks: recipe.blocks.filter(\.live).count, modes: recipe.contexts.count)
    }

    /// A program that no recipe or approval knows has one connection waiting at most, and all of them together leave room for
    /// the known apps: one program cannot take all the socket's connections behind its single question.
    func add(_ client: StreamClient) {
        let known: Bool
        if case .recipe = admission(client.program) { known = true } else { known = false }
        if !known {
            let waiting = peers.filter { !$0.isIn && !$0.known }
            if waiting.count >= Self.maxUnknown || waiting.contains(where: { same($0.client.program, client.program) }) {
                client.close(.bye(.limit))
                return
            }
        }
        peers.append(Peer(client, known: known))
    }

    /// The connection closed.
    func gone(_ id: UInt64) {
        guard let peer = peers.first(where: { $0.client.id == id }) else { return }
        remove(peer)
        follow(situation)
        settle()
    }

    private func remove(_ peer: Peer) {
        guard peers.contains(where: { $0 === peer }) else { return }
        peers.removeAll { $0 === peer }
        for (holder, item) in held where item.peer === peer { held[holder] = nil }
        dropLive(of: peer) { _ in true }
        if peer.saidContext, let app = peer.recipe?.app { onContext?([], app) }
        if peer.saidUnavailable, let app = peer.recipe?.app { onUnavailable?([], app) }
        if !peer.isIn, peer.hello != nil { dropQuestion(peer.client.program) }
        if peer.isIn { log?("\(peer.client.program.name) left"); onChange?() }
    }

    private func close(_ peer: Peer, _ last: StreamServerMessage?) {
        releaseKeys(of: peer)
        peer.client.close(last)
        remove(peer)
    }

    private func dropQuestion(_ program: StreamProgram) {
        guard let index = questions.firstIndex(where: { same($0, program) }),
              !peers.contains(where: { !$0.isIn && $0.hello != nil && same($0.client.program, program) }) else { return }
        withdrawQuestion?(questions.remove(at: index))
    }

    /// What a client's line asked for (from `StreamClient.receive`, or held back until now).
    func received(_ outcome: StreamSession.Outcome, from id: UInt64) {
        guard let peer = peers.first(where: { $0.client.id == id }) else { return }
        switch outcome {
        case .hello(let hello, _):
            peer.hello = hello
            consider(peer)
        case .show(let show):
            // Checked again: the recipe may have changed since the line was read.
            guard peer.grant.blocks, peer.recipe?.blocks.contains(where: { $0.live && $0.kind == show.kind }) == true else { break }
            live[show.kind] = (ObjectIdentifier(peer), show)
            publishLive()
        case .context(let ids):
            guard let recipe = peer.recipe, !recipe.contexts.isEmpty else { break }
            peer.saidContext = true
            onContext?(ids.filter { id in recipe.contexts.contains { $0.id == id } }, recipe.app)
        // Its last line after every event queued before it (`close` writes them first).
        case .close(let last): close(peer, last); follow(situation)
        case .unavailable(let commands, _):
            guard let recipe = peer.recipe else { break }
            peer.saidUnavailable = true
            onUnavailable?(commands, recipe.app)
        case .notices(let notices):
            // Events like any other: the same queue, the same back-pressure (`say`). Only to a client that is let in (the
            // session makes none before; this holds it twice), never kept for later.
            guard peer.isIn else { break }
            for notice in notices { say(peer, notice) }
        case .held, .ignored: break
        }
        settle()
    }

    private func consider(_ peer: Peer) {
        let program = peer.client.program
        switch admission(program) {
        case .recipe(let recipe): letIn(peer, recipe)
        case .no: close(peer, .bye(.removed))
        case .ask:
            if questions.contains(where: { same($0, program) }) { return }
            guard questions.count < Self.maxQuestions, let ask else { close(peer, .bye(.limit)); return }
            questions.append(program)
            ask(offer(program, name: peer.hello?.name ?? ""))
        }
    }

    /// The user's answer about a program. It holds for this code at this path, every time it runs; for a program proven by
    /// Apple's certificate, for its team and identifier, so an update does not ask again.
    public func decide(_ program: StreamProgram, allow: Bool) {
        guard let index = questions.firstIndex(where: { same($0, program) }) else { return }
        questions.remove(at: index)
        if !allow { refused.insert(program.key) }
        else if SettingsFormat.isReadOnly(settings) { approvedNow.insert(program.key) }
        else { settings.approveStream(.init(codeHash: program.codeHash, path: program.path, date: Date(), team: program.team, identifier: program.identifier)) }
        for peer in peers where !peer.isIn && peer.hello != nil && same(peer.client.program, program) { consider(peer) }
        settle()
    }

    private func letIn(_ peer: Peer, _ recipe: AppRecipe) {
        guard let hello = peer.hello else { return }
        // The navigation messages are made with SolidCraft's axis table and go out only while SolidCraft has the cap.
        if hello.profile == .navigation, recipe.provider != BuiltInProvider.solidcraft.rawValue {
            close(peer, .helloError(field: "profile"))
            return
        }
        // One connection for each app. The same program connecting again takes its own place. Another program never takes it,
        // with one exception: the app itself, proven by its recipe's team, takes it back from a program that only was allowed.
        let rivals = peers.filter { $0 !== peer && $0.isIn && $0.place == (recipe.id.isEmpty ? "pid \(peer.client.program.pid)" : recipe.app) }
        let isTheApp = proves(peer.client.program, recipe)
        if rivals.contains(where: { !same($0.client.program, peer.client.program) && !(isTheApp && !proves($0.client.program, recipe)) }) {
            close(peer, .bye(.limit))
            return
        }
        peer.recipe = recipe
        for other in rivals { close(other, .bye(.removed)) }
        log?("\(peer.client.program.name) connected")
        greet(peer, recipe)
        if peer.wantsMotion {
            // Said once at the start, also when it does not receive: the app then knows why nothing comes.
            peer.receiving = receivers(situation).contains { $0 === peer }
            say(peer, .active(on: peer.receiving, why: peer.receiving ? nil : reasonNotToReceive))
            follow(situation)                               // it may take the cap from the apps behind
        }
        onChange?()
    }

    /// The hello, with what the client gets under this recipe.
    private func greet(_ peer: Peer, _ recipe: AppRecipe) {
        guard let grant = peer.client.use(recipe), let hello = peer.hello else { return }
        if hello.profile == .navigation {
            // Today's hello, as SolidCraft reads it (`device` is a text there), and `state`: it may say its modes.
            say(peer, #"{"t":"hello","stream":\#(hello.version),"server":"Open Orbital","device":\#(StreamServerMessage.quoted(claimedDevice())),"state":1}"#)
            return
        }
        if peer.single.writer.axes != grant.axes || peer.grant.devices != grant.devices {
            // The order of `v` changes with the hello: a rest in the old order first, so no old speed is left. So too when
            // the streams change between one and one for each device.
            for channel in peer.allChannels where !channel.resting { sendMotion(peer, channel, nil, at: now()) }
            for channel in peer.allChannels { channel.writer.use(axes: grant.axes) }
            if peer.grant.devices != grant.devices { peer.channels = [] }
        }
        peer.grant = grant
        guard hello.version >= 2 else {
            say(peer, .hello(app: recipe.app, device: deviceName(), granted: grant))
            return
        }
        peer.sentDevices = grant.devices ? deviceList() : nil
        say(peer, .hello2(app: recipe.app, device: deviceName(), granted: grant, devices: peer.sentDevices))
    }

    // MARK: Devices (version 2)

    /// The devices whose cap a version 2 client can receive now: the Enterprise first, then the SpaceMouse Wireless, then the
    /// others by id. Their names come from recipes, which strangers may write: shown as where the user approves something
    /// (only a language file that came with the app translates it), then cleaned as every outside name is.
    private func deviceList() -> [StreamServerMessage.Device] {
        func rank(_ kind: DeviceKind) -> Int { kind == .spaceMouseEnterprise ? 0 : kind == .spaceMouseWireless ? 1 : 2 }
        var kinds: [DeviceKind] = []
        for kind in ownDevices + addedDevices where !kinds.contains(kind) { kinds.append(kind) }
        kinds.sort { (rank($0), $0.settingsKey) < (rank($1), $1.settingsKey) }
        return kinds.map { kind in
            let name = registry.device(settingsKey: kind.settingsKey)?.guardedName(registry: registry) ?? kind.displayName
            let cleaned = UntrustedText.clean(name, limit: UntrustedText.deviceNameLimit).text
            return .init(id: kind.settingsKey, name: cleaned.isEmpty ? kind.settingsKey : cleaned)
        }
    }

    /// The added devices whose cap reaches the stream (`addedDevices`): those that are listening and whose recipe has a cap.
    public static func addedDevicesWithCap(_ states: [String: AddedDeviceState], registry: RecipeRegistry) -> [DeviceKind] {
        states.filter { $0.value == .listening }.keys.sorted()
            .filter { registry.device(settingsKey: $0)?.has.cap != nil }.map { DeviceKind(settingsKey: $0) }
    }

    /// A device came or went: a device that went gets its rest at once, then each client that asked for `devices` hears the
    /// new list.
    private func followDevices() {
        let list = deviceList(), ids = Set(list.map(\.id))
        reports = reports.filter { ids.contains($0.key) }
        for peer in peers where peer.isIn && peer.grant.devices {
            let time = now()
            for channel in peer.channels where !ids.contains(channel.device ?? "") && !channel.resting { sendMotion(peer, channel, nil, at: time) }
            peer.channels.removeAll { !ids.contains($0.device ?? "") }
            if peer.sentDevices != list, let recipe = peer.recipe { greet(peer, recipe) }
        }
        settle()
    }

    /// The recipes, the approvals, an app's settings or the language changed: every client gets what they say now. A client
    /// whose recipe or approval is gone is closed (`removed`); one whose grant changed gets a new hello; one that asked for
    /// `devices` gets a new hello too when a device's name changed or a device lost its cap (no hello when the list is the same).
    public func refresh() {
        axes = [:]
        for peer in peers where peer.hello != nil && peers.contains(where: { $0 === peer }) {
            guard let old = peer.recipe else { consider(peer); continue }
            guard case .recipe(let recipe) = admission(peer.client.program), recipe.id == old.id, recipe.provider == old.provider else {
                close(peer, .bye(.removed)); continue
            }
            guard recipe != old, let hello = peer.hello else { continue }
            peer.recipe = recipe
            dropLive(of: peer) { kind in !recipe.blocks.contains { $0.live && $0.kind == kind } }
            if peer.saidContext, recipe.contexts != old.contexts { peer.saidContext = false; onContext?([], recipe.app) }
            if hello.profile == .axes, hello.grant(by: recipe) != peer.grant { releaseKeys(of: peer); greet(peer, recipe) } else { _ = peer.client.use(recipe) }
            if !peer.wantsMotion { peer.receiving = false }
        }
        follow(situation)
        followDevices()
        onChange?()
        settle()
    }

    /// Own mode stops: everybody hears why, and is closed. The caller then takes the socket away.
    func stop() {
        for peer in peers {
            releaseKeys(of: peer)
            if peer.wantsMotion {
                for channel in peer.allChannels where !channel.resting { sendMotion(peer, channel, nil, at: now()) }
                if peer.receiving { peer.events.append(StreamServerMessage.active(on: false, why: .mode).line) }
            }
            for line in peer.events { peer.client.pipe.send(Data(line.utf8)) }
            peer.events = []
            close(peer, .bye(.quit))
        }
        for program in questions { withdrawQuestion?(program) }
        questions = []; tooSlow = []
        source = nil; reports = [:]
        situation = StreamSituation()
        settle()
    }

    // MARK: Who receives

    private var reasonNotToReceive: StreamServerMessage.Inactive { situation.macLocked ? .mac : (situation.locked ? .lock : .app) }

    /// The cap's app when it is a client that asked for axes; otherwise the apps that receive in the background. While the
    /// device is locked into an app, that app alone: "Also in the background" does not override a lock.
    private func receivers(_ now: StreamSituation) -> [Peer] {
        guard !now.macLocked, !now.taken else { return [] }
        let ready = peers.filter(\.wantsMotion)
        // By process while that app is the active one; by its signature when the cap is kept on an app behind.
        if let active = ready.last(where: { now.pid != nil ? $0.client.program.pid == now.pid : now.app != nil && $0.recipe?.app == now.app }) { return [active] }
        if now.locked { return [] }
        return ready.filter { $0.recipe.map(receivesInBackground) ?? false }
    }

    private func receivesInBackground(_ recipe: AppRecipe) -> Bool {
        if recipe.id.isEmpty { return true }                // an approved program: the question said so
        return settings.streamBackground(app: recipe.app) ?? recipe.motion?.background ?? false
    }

    /// The app in front, the lock or a built-in part's hold on the cap may have changed.
    func update(_ new: StreamSituation) {
        guard new != situation else { return }
        follow(new)
        settle()
    }

    private func follow(_ new: StreamSituation) {
        situation = new
        let receiving = receivers(new)
        for peer in peers where peer.wantsMotion {
            let on = receiving.contains { $0 === peer }
            guard on != peer.receiving else { continue }
            peer.receiving = on
            if peer.grant.devices {
                for channel in peer.channels { channel.fresh = false }
                if on { for key in reports.keys.sorted() { peer.channel(key).fresh = true } }
            } else {
                peer.single.fresh = on
            }
            say(peer, .active(on: on, why: on ? nil : reasonNotToReceive))
        }
        pump()
    }

    // MARK: Motion

    /// One report of a device's cap: six raw axes in the device's frame.
    func motion(_ report: [Int], from kind: DeviceKind) {
        guard !peers.isEmpty else { source = nil; reports = [:]; return }
        let time = now()
        // Version 2 with `devices`: every device has a stream of its own.
        reports[kind.settingsKey] = (kind, report, time)
        let perDevice = peers.filter { $0.receiving && $0.grant.devices }
        for peer in perDevice { peer.channel(kind.settingsKey).fresh = true }
        if let source, source.kind != kind {
            // Two devices: for the single stream the one that is pushed has it, until it rests or goes quiet.
            let busy = !Self.rests(source.report) && time - source.at < Self.reportTimeout
            if busy || Self.rests(report) {
                guard !perDevice.isEmpty else { return }
                for peer in perDevice { pump(peer, at: time) }
                settle()
                return
            }
        }
        source = (kind, report, time)
        for peer in peers where peer.receiving && !peer.grant.devices { peer.single.fresh = true }
        pump()
        settle()
    }

    private static func rests(_ report: [Int]) -> Bool { report.allSatisfy { CapDeflection.value(Double($0)) == 0 } }

    /// What a device's cap says to this client on one of its streams now, with that device's axis table; nil: rest.
    private func deflections(_ peer: Peer, _ channel: Channel, _ source: Report?, at time: TimeInterval) -> [Double]? {
        guard peer.receiving, let source, time - source.at < Self.reportTimeout, let app = peer.recipe?.app else { return nil }
        let name = source.kind.settingsKey + " " + app
        let table = axes[name] ?? (StreamAxes.load(from: settings.defaults, kind: source.kind, app: app), settings.capSpeed(of: source.kind, app: app))
        axes[name] = table
        let values = table.table.deflections(report: source.report, rotationLocked: turnsLocked(peer), overall: table.speed)
        return channel.writer.isRest(values) ? nil : values
    }

    private func turnsLocked(_ peer: Peer) -> Bool { rotationLocked && peer.recipe?.provider == BuiltInProvider.solidcraft.rawValue }

    /// Sends what is due to every client.
    private func pump() {
        let time = now()
        for peer in peers where peer.isIn { pump(peer, at: time) }
    }

    private func pump(_ peer: Peer, at time: TimeInterval) {
        let unsent = peer.client.pipe.unsentBytes
        // Rest goes before the message that says why, and does not wait for the rate: one for each stream that moved.
        if !peer.receiving, unsent < Self.eventRoom {
            for channel in peer.allChannels where !channel.resting { sendMotion(peer, channel, nil, at: time) }
        }
        if peer.wantsMotion, peer.turnsLocked != turnsLocked(peer) {
            peer.turnsLocked.toggle()
            peer.events.append(StreamServerMessage.filter(rotation: !peer.turnsLocked).line)
        }
        if unsent < Self.eventRoom {
            for line in peer.events { peer.client.pipe.send(Data(line.utf8)) }
            peer.events = []
        }
        // Motion is a state: a client that still has something to read gets the newest one later. With a stream for each
        // device, each sends at most one message here, so two devices add one line each to what waits, never more.
        guard peer.wantsMotion, peer.receiving, unsent == 0 else { return }
        if peer.grant.devices {
            for channel in peer.channels { step(peer, channel, channel.device.flatMap { reports[$0] }, at: time) }
        } else {
            step(peer, peer.single, source, at: time)
        }
    }

    /// One stream's next message, if one is due: the newest push at the rate, the keep-alive, or the rest.
    private func step(_ peer: Peer, _ channel: Channel, _ source: Report?, at time: TimeInterval) {
        if let deflections = deflections(peer, channel, source, at: time) {
            if (channel.fresh && time >= channel.nextDue) || (!channel.resting && time - channel.lastSent >= StreamLimits.keepAlive) {
                sendMotion(peer, channel, deflections, at: time)
            }
        } else if channel.resting {
            channel.fresh = false
        } else if time >= channel.nextDue {
            sendMotion(peer, channel, nil, at: time)
        }
    }

    /// `deflections` nil: rest.
    private func sendMotion(_ peer: Peer, _ channel: Channel, _ deflections: [Double]?, at time: TimeInterval) {
        let message = deflections.map { channel.writer.message($0, now: time) } ?? channel.writer.rest(now: time)
        peer.client.pipe.send(Data(message.line.utf8))
        channel.resting = deflections == nil
        channel.fresh = false
        channel.lastSent = time
        // At most `rate` a second, also when the reports do not come at a multiple of it.
        let interval = 1 / Double(peer.grant.rate)
        // A keep-alive before the due time moves nothing further ahead: a rest must not wait behind it.
        channel.nextDue = (time - channel.nextDue < interval ? min(channel.nextDue, time) : time) + interval
    }

    // MARK: Events

    private func say(_ peer: Peer, _ message: StreamServerMessage) { say(peer, message.line) }

    private func say(_ peer: Peer, _ line: String) {
        peer.events.append(line)
        pump(peer, at: now())
        if peer.events.count > StreamLimits.maxWaitingEvents { tooSlow.append(peer) }
    }

    /// A key of one of the app's `stream` commands went down. `holder`: the device's key, whose release says it is up again;
    /// nil for a press without one (a pair of keys), which is down and up at once. False when the app is not connected.
    func press(_ command: String, app: String, holder: String?) -> Bool {
        if let holder { release(holder) }
        guard let peer = peers.last(where: { $0.recipe?.app == app && $0.grant.keys && $0.hello?.profile == .axes }) else { return false }
        say(peer, .key(id: command, down: true))
        if let holder { held[holder] = (command, peer) } else { say(peer, .key(id: command, down: false)) }
        settle()
        return true
    }

    func release(_ holder: String) {
        guard let item = held.removeValue(forKey: holder) else { return }
        say(item.peer, .key(id: item.command, down: false))
        settle()
    }

    /// The Mac locked: no key stays down at an app.
    func releaseAllKeys() { for holder in held.keys.sorted() { release(holder) } }

    private func releaseKeys(of peer: Peer) {
        for (holder, item) in held where item.peer === peer {
            held[holder] = nil
            peer.events.append(StreamServerMessage.key(id: item.command, down: false).line)
        }
        for line in peer.events { peer.client.pipe.send(Data(line.utf8)) }
        peer.events = []
    }

    // MARK: Live values

    private func dropLive(of peer: Peer, where gone: (String) -> Bool) {
        let before = live.count
        live = live.filter { $0.value.peer != ObjectIdentifier(peer) || !gone($0.key) }
        if live.count != before { publishLive() }
    }

    private func publishLive() { onLive?(live.mapValues(\.show)) }

    // MARK: The clock

    /// Called about every 10 ms while `onTicking` asked for it: keep-alive, rest after silence, what waits or was held back.
    func tick() {
        let time = now()
        for peer in peers where peer.client.hasHeld {
            for outcome in peer.client.due(now: time) { received(outcome, from: peer.client.id) }
        }
        pump()
        settle()
    }

    private func settle() {
        while !tooSlow.isEmpty {
            let peer = tooSlow.removeFirst()
            if peers.contains(where: { $0 === peer }) { close(peer, .bye(.slow)) }
        }
        let wanted = peers.contains { $0.moving || !$0.events.isEmpty || $0.client.hasHeld }
        if wanted != ticking { ticking = wanted; onTicking?(wanted) }
    }
}

// MARK: The navigation profile (step F4)

/// SolidCraft over the socket: today's lines, as `SolidCraftModule` and the SpaceMouse Wireless make them.
extension StreamHub: NavBridgeLink {
    var hasClient: Bool { peers.contains(where: \.navigates) }

    func send(_ lines: [String]) {
        for peer in peers where peer.navigates {
            if lines.count == 1, lines[0].hasPrefix(#"{"t":"view""#) { say(peer, lines[0]); continue }
            // Movement is an increment made for now: a client that does not read misses it, whole reports at a time.
            guard peer.events.isEmpty, peer.client.pipe.unsentBytes < Self.eventRoom else { continue }
            for line in lines { peer.client.pipe.send(Data(line.utf8)) }
        }
        settle()
    }
}

/// The two doors SolidCraft can come through: the socket, and the older port. A SolidCraft on the socket gets the lines alone,
/// so a view never moves twice.
@MainActor
final class NavBridgeLinks: NavBridgeLink {
    var socket: NavBridgeLink?
    var port: NavBridgeLink?
    var hasClient: Bool { socket?.hasClient == true || port?.hasClient == true }
    func send(_ lines: [String]) { (socket?.hasClient == true ? socket : port)?.send(lines) }
}
