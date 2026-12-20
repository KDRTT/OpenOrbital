import AppKit
import Foundation
import Testing
@testable import OpenOrbitalKit

@MainActor
struct SessionTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    func json(id: String = "local_a", title: String? = "Chat", activity: Double, edge: Double?, archived: Bool = false,
              status: String? = nil, focused: Double? = nil) -> Data {
        var d: [String: Any] = ["sessionId": id, "lastActivityAt": activity * 1000, "isArchived": archived, "extra": ["x": 1]]
        if let title { d["title"] = title }
        if let edge { d["lastTurnEdgeAt"] = edge * 1000 }
        if let focused { d["lastFocusedAt"] = focused * 1000 }
        if let status { d["postTurnSummary"] = ["status_category": status] }
        return try! JSONSerialization.data(withJSONObject: d)
    }

    @Test func parsesTitleAndTimes() {
        let s = DesktopSessionSource.parse(json(activity: Self.now.timeIntervalSince1970 - 500, edge: Self.now.timeIntervalSince1970 - 400), now: Self.now)
        #expect(s?.title == "Chat")
        #expect(s?.id == "local_a")
        #expect(s?.working == false)
    }

    @Test func workingMeansActivityAfterTheLastTurnAndRecent() {
        let t = Self.now.timeIntervalSince1970
        #expect(DesktopSessionSource.parse(json(activity: t - 5, edge: t - 60), now: Self.now)?.working == true)
        #expect(DesktopSessionSource.parse(json(activity: t - 5, edge: t - 1), now: Self.now)?.working == false)
        #expect(DesktopSessionSource.parse(json(activity: t - 900, edge: t - 1000), now: Self.now)?.working == false)   // stale
    }

    @Test func blockedMeansNeedsYouUnlessWorking() {
        let t = Self.now.timeIntervalSince1970
        #expect(DesktopSessionSource.parse(json(activity: t - 50, edge: t - 50, status: "blocked"), now: Self.now)?.needsYou == true)
        #expect(DesktopSessionSource.parse(json(activity: t - 50, edge: t - 50, status: "completed"), now: Self.now)?.needsYou == false)
    }

    @Test func archivedAndBrokenFilesAreSkipped() {
        let t = Self.now.timeIntervalSince1970
        #expect(DesktopSessionSource.parse(json(activity: t, edge: t, archived: true), now: Self.now) == nil)
        #expect(DesktopSessionSource.parse(Data("not json".utf8), now: Self.now) == nil)
        #expect(DesktopSessionSource.parse(json(id: "cse_x", activity: t, edge: t), now: Self.now) == nil)
        #expect(DesktopSessionSource.parse(json(title: nil, activity: t, edge: t), now: Self.now)?.title == "Untitled")
    }

    @Test func readsFilesFromAFolderNewestFirst() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("csm-sessions-\(UUID().uuidString)/acct/org", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent()) }
        let t = Self.now.timeIntervalSince1970
        for (i, name) in ["A", "B", "C", "D"].enumerated() {
            try json(id: "local_\(name)", title: name, activity: t - Double(i) * 1000, edge: t).write(to: dir.appendingPathComponent("local_\(name).json"))
        }
        try Data("{}".utf8).write(to: dir.appendingPathComponent("scheduled-tasks.json"))
        let fixed = Self.now
        let source = DesktopSessionSource(root: dir.deletingLastPathComponent().deletingLastPathComponent(), now: { fixed })
        #expect(source.latest(3).isEmpty)                    // nothing walked yet: the walk runs off the main thread
        #expect(source.walkNow().prefix(3).map(\.title) == ["A", "B", "C"])
        #expect(source.latest(3).map(\.title) == ["A", "B", "C"])
    }

    // MARK: controller

    func session(_ id: String, _ title: String, age: Double, working: Bool = false) -> ClaudeSession {
        let d = Self.now - age
        return ClaudeSession(id: id, title: title, lastActivity: d, lastFocused: d, working: working, needsYou: false)
    }

    final class Opened { var ids: [String] = [] }

    final class Env { var time = 0.0; var voice: Bool? = false; var voiceFails = false; var waiting: Set<String> = [] }

    func make(_ source: FakeSessionSource, opened: Opened, show: Bool = true, env: Env = Env()) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(
            send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { env.time }), claude: .init(
            openSession: { opened.ids.append($0); return true },
            toggleVoice: { done in if env.voiceFails { done(nil); return }; env.voice = !(env.voice ?? false); done(env.voice) },
            voiceState: { env.voice },
            waitingSessions: { env.waiting }),
            sessions: source, showSessions: show, settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
    }

    @Test func sixKeysShowTheNewestSix() {
        let source = FakeSessionSource((1...8).map { session("local_\($0)", "C\($0)", age: Double($0)) })
        let c = make(source, opened: Opened())
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.title) == ["C1", "C2", "C3", "C4", "C5", "C6"])
    }

    @Test func chatKeysAreOneToThreeAndSevenToNine() {
        let source = FakeSessionSource((1...6).map { session("local_\($0)", "C\($0)", age: Double($0)) })
        let opened = Opened(), c = make(source, opened: opened)
        c.claude!.refreshSessions()
        for code in [13, 14, 15, 19, 20, 21] { c.handle(.key(code: code, down: true)); c.handle(.key(code: code, down: false)) }
        #expect(opened.ids == ["local_1", "local_2", "local_3", "local_4", "local_5", "local_6"])
        c.handle(.key(code: 16, down: true))                                 // key 4 is New chat, not a chat
        #expect(opened.ids.count == 6)
    }

    @Test func layoutKeepsFourFiveSixTwelveAndFreesTheRest() {
        func command(_ key: Int, _ chats: Bool) -> Action? { ClaudeScreen.layout(showSessions: chats).block(covering: key)?.action(for: key) }
        #expect(command(4, true) == .command("claude.newchat"))
        #expect(command(5, true) == .command("claude.accept"))
        #expect(command(12, true) == .command("claude.send"))
        #expect(command(1, true) == .builtIn)                                       // a chat
        #expect(command(1, false) == .command("claude.sidebar"))
        #expect(command(3, false) == .command("claude.stop"))
        let commandKeys = (1...12).filter { if case .command? = command($0, true) { true } else { false } }
        #expect(commandKeys == [4, 5, 12])
    }

    @Test func pressingAKeyOpensThatChat() {
        let source = FakeSessionSource([session("local_1", "One", age: 1), session("local_2", "Two", age: 2)])
        let opened = Opened(), c = make(source, opened: opened)
        c.claude!.refreshSessions()
        c.handle(.key(code: 15, down: true))        // KEY 3: no third chat, nothing happens
        c.handle(.key(code: 14, down: true))        // KEY 2 = code 14
        #expect(opened.ids == ["local_2"])
        #expect(c.screenState.note == "Opening chat")
    }

    @Test func aChatKeepsItsKeyWhenAnotherBecomesActive() {
        let source = FakeSessionSource([session("local_1", "One", age: 1), session("local_2", "Two", age: 2), session("local_3", "Three", age: 3)])
        let c = make(source, opened: Opened())
        c.claude!.refreshSessions()
        source.sessions = [session("local_3", "Three", age: 0, working: true), session("local_1", "One", age: 1), session("local_2", "Two", age: 2)]
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.title) == ["One", "Two", "Three"])
        // A fourth chat takes the key of the one that dropped out, the others stay.
        source.sessions = [session("local_4", "Four", age: 0), session("local_3", "Three", age: 1), session("local_1", "One", age: 2)]
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.title) == ["One", "Four", "Three"])
    }

    @Test func switchedOffKeepsOldBehaviour() {
        let opened = Opened()
        let c = make(FakeSessionSource([session("local_1", "One", age: 1)]), opened: opened, show: false)
        c.claude!.refreshSessions()
        c.handle(.key(code: 13, down: true))
        #expect(c.screenState.sessions.isEmpty && opened.ids.isEmpty)
        c.claude!.setShowSessions(true)
        #expect(c.screenState.sessions.count == 1)
    }

    @Test func rendererDrawsTheSessionLayout() {
        var state = ScreenState()
        let plain = ScreenRenderer.render(state.onClaudeScreen())
        state.showSessions = true
        state.sessions = [SessionTile(title: "A long chat title that must wrap", working: true, current: true), SessionTile(title: "Two", needsYou: true)]
        let frame = ScreenRenderer.render(state.onClaudeScreen())
        #expect(frame.count == ScreenLayout.width * ScreenLayout.height && !frame.contains(0))
        #expect(frame != plain)
    }

    @Test func onlyTheOpenChatIsCurrentAndAPickCountsAtOnce() {
        let d = Self.now
        func s(_ id: String, focused: Double) -> ClaudeSession {
            ClaudeSession(id: id, title: id, lastActivity: d, lastFocused: d + focused, working: false, needsYou: false)
        }
        let source = FakeSessionSource([s("local_1", focused: 3), s("local_2", focused: 2), s("local_3", focused: 1)])
        let env = Env(), c = make(source, opened: Opened(), env: env)
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.current) == [true, false, false])
        c.handle(.key(code: 14, down: true)); c.handle(.key(code: 14, down: false))     // pick key 2 before the app writes its focus
        #expect(c.screenState.sessions.map(\.current) == [false, true, false])
        env.time = 10                                                                       // the pick expires; focus data rules again
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.current) == [true, false, false])
    }

    @Test func aWaitingChatBlinksAndOthersDoNot() {
        let d = Self.now
        let waiting = ClaudeSession(id: "local_1", cliID: "cli-1", title: "A", lastActivity: d, lastFocused: d, working: true, needsYou: false)
        let quiet = ClaudeSession(id: "local_2", cliID: "cli-2", title: "B", lastActivity: d, lastFocused: d, working: false, needsYou: false)
        let env = Env(); env.waiting = ["cli-1"]
        let c = make(FakeSessionSource([waiting, quiet]), opened: Opened(), env: env)
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.needsYou) == [true, false])
        #expect(c.screenState.sessions[0].working == false)                  // needing you wins over working
        var phases = Set<Bool>()
        for t in stride(from: 0.0, to: 2.0, by: 0.1) { env.time = t; c.redrawIfNeeded(); phases.insert(c.screenState.blink) }
        #expect(phases == [true, false])
        env.waiting = []; c.claude!.refreshSessions(); c.redrawIfNeeded()
        #expect(c.screenState.blink == false)
    }

    @Test func lookingAtAWaitingChatAcknowledgesIt() {
        let d = Self.now
        func chat(_ n: Int, focused: Double) -> ClaudeSession {
            ClaudeSession(id: "local_\(n)", cliID: "cli-\(n)", title: "C\(n)", lastActivity: d, lastFocused: d + focused, working: false, needsYou: false)
        }
        let source = FakeSessionSource([chat(1, focused: 5), chat(2, focused: 1), chat(3, focused: 0)])
        let env = Env(); env.waiting = ["cli-1", "cli-2", "cli-3"]
        var acknowledged: [String] = []
        let c = StandaloneController(device: FakeDevice(), hooks: .init(
            send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { env.time }), claude: .init(
            openSession: { _ in true }, waitingSessions: { env.waiting },
            acknowledgeSession: { acknowledged.append($0); env.waiting.remove($0) }),
            sessions: source, showSessions: true, settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
        // Claude is not in front: the open chat (1) is not being looked at, so all three show the border.
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.needsYou) == [true, true, true] && acknowledged.isEmpty)
        // Claude comes to the front: chat 1 is on screen.
        c.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42)
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.needsYou) == [false, true, true] && acknowledged == ["cli-1"])
        // Pressing key 2 opens chat 2.
        c.handle(.key(code: 14, down: true))
        #expect(acknowledged == ["cli-1", "cli-2"])
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.needsYou) == [false, false, true])
        // Clicking chat 3 in the Claude app: its focus time becomes the newest.
        env.time = 10
        source.sessions = [chat(1, focused: 5), chat(2, focused: 1), chat(3, focused: 20)]
        c.claude!.refreshSessions()
        #expect(acknowledged == ["cli-1", "cli-2", "cli-3"] && c.screenState.sessions.map(\.needsYou) == [false, false, false])
    }

    @Test func aReleaseReportClearsThePressedKey() {
        let c = make(FakeSessionSource(), opened: Opened())
        c.handle(.key(code: 16, down: true))                 // KEY 4 down
        #expect(c.screenState.pressed == [4])
        c.handle(.key(code: 0, down: false))                 // the device sends code 0 on release
        #expect(c.screenState.pressed.isEmpty)
        c.handle(.key(code: 16, down: true)); c.handle(.key(code: 17, down: true))     // rolled from key 4 to key 5, no release between
        #expect(c.screenState.pressed == [5])
        c.handle(.key(code: 0, down: false))
        #expect(c.screenState.pressed.isEmpty)
    }

    @Test func aChatThatDidNotOpenIsAskedForAgainOnce() {
        let d = Self.now
        func chat(_ n: Int, focused: Double) -> ClaudeSession {
            ClaudeSession(id: "local_\(n)", cliID: nil, title: "C\(n)", lastActivity: d, lastFocused: d + focused, working: false, needsYou: false)
        }
        let source = FakeSessionSource([chat(1, focused: -50), chat(2, focused: -10)])      // chat 2 is open
        let env = Env(); let opened = Opened()
        var wall = d + 100
        let c = StandaloneController(device: FakeDevice(), hooks: .init(
            send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { env.time }), claude: .init(
            openSession: { opened.ids.append($0); return true }, wallClock: { wall }),
            sessions: source, showSessions: true, settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
        c.claude!.refreshSessions()
        c.handle(.key(code: 13, down: true)); c.handle(.key(code: 0, down: false))        // press key 1: chat 1
        #expect(opened.ids == ["local_1"])
        env.time = 0.7; c.claude!.refreshSessions()
        #expect(opened.ids == ["local_1"])                                                // too early to worry
        env.time = 1.4; c.claude!.refreshSessions()
        #expect(opened.ids == ["local_1", "local_1"])                                     // nothing happened: ask again
        env.time = 2.8; c.claude!.refreshSessions()
        #expect(opened.ids.count == 2)                                                    // only once
        // Same again, but this time the app reacts (chat 1's focus time moves past the press).
        wall = d + 200
        c.handle(.key(code: 13, down: true)); c.handle(.key(code: 0, down: false))
        let before = opened.ids.count
        source.sessions = [chat(1, focused: 201), chat(2, focused: -10)]
        env.time = 5.0; c.claude!.refreshSessions(); env.time = 7.0; c.claude!.refreshSessions()
        #expect(opened.ids.count <= before + 1)                                           // the press itself, no retry
    }

    @Test func keySixTogglesVoiceAndShowsIt() {
        let env = Env(), c = make(FakeSessionSource(), opened: Opened(), env: env)
        c.handle(.key(code: 18, down: true))
        #expect(c.screenState.recording && c.screenState.note == "Listening…")
        c.handle(.key(code: 18, down: true))
        #expect(!c.screenState.recording && c.screenState.note == "Voice stopped")
        env.voiceFails = true
        c.handle(.key(code: 18, down: true))
        #expect(c.screenState.note.hasPrefix("Open a Claude chat"))
    }

    /// Code review 1: the real toggle answers later, from its own queue; the key press itself never waits for Claude.
    @Test func aVoiceToggleThatAnswersLaterStillShows() {
        var pending: [@MainActor @Sendable (Bool?) -> Void] = []
        let c = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                                     claude: .init(toggleVoice: { pending.append($0) }),
                                     sessions: FakeSessionSource(), showSessions: true, settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
        c.handle(.key(code: 18, down: true))
        #expect(!c.screenState.recording && pending.count == 1)
        pending[0](true)
        #expect(c.screenState.recording && c.screenState.note == "Listening…")
    }

    /// Code review 6: the chat's id can't change the link that opens it.
    @Test func theChatLinkEncodesTheID() {
        #expect(ClaudeParts.sessionURL("local_1a2b")?.absoluteString == "claude://code/continue?session=local_1a2b&source=spacemouse")
        let odd = ClaudeParts.sessionURL("local_x&source=evil#frag /é+=")
        #expect(odd?.absoluteString == "claude://code/continue?session=local_x%26source%3Devil%23frag%20%2F%C3%A9%2B%3D&source=spacemouse")
        let items = URLComponents(url: odd!, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first { $0.name == "session" }?.value == "local_x&source=evil#frag /é+=" && items?.count == 2)
    }

    /// Code review 2 and 3: two files of one chat (same sessionId) give one chat, the newest; the folder is read off the
    /// main thread and `latest` hands out what the last walk found.
    @Test func twoFilesOfOneSessionCountOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID().uuidString)/acct/org", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent()) }
        let t = Self.now.timeIntervalSince1970
        func file(_ name: String, title: String, activity: Double) throws {
            let text = #"{"sessionId":"local_same","title":"\#(title)","lastActivityAt":\#(activity * 1000),"lastTurnEdgeAt":\#(activity * 1000)}"#
            try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try file("local_a.json", title: "Old", activity: t - 100)
        try file("local_b.json", title: "New", activity: t - 10)
        let fixed = Self.now
        let source = DesktopSessionSource(root: root.deletingLastPathComponent().deletingLastPathComponent(), now: { fixed })
        let walked = source.walkNow()
        #expect(walked.map(\.title) == ["New"])
        #expect(source.latest(6).map(\.title) == ["New"])
        // A source that still lists one id twice: one key, the newest, and no crash.
        let twice = [session("local_x", "Old", age: 100), session("local_y", "Y", age: 50), session("local_x", "New", age: 1)]
        #expect(ClaudeModule.oncePerID(twice).map(\.title) == ["New", "Y"])
        let c = make(FakeSessionSource(twice), opened: Opened())
        c.claude!.refreshSessions()
        #expect(c.screenState.sessions.map(\.title) == ["New", "Y"])
    }

    @Test func voiceStateFollowsChangesMadeInTheApp() {
        let env = Env(), c = make(FakeSessionSource([session("local_1", "One", age: 1)]), opened: Opened(), env: env)
        env.voice = true; c.claude!.refreshSessions()
        #expect(c.screenState.recording)
        env.voice = false; c.claude!.refreshSessions()
        #expect(!c.screenState.recording)
    }

    @Test func attentionIsTrackedPerSession() {
        var a = SessionAttention()
        a.apply(AttentionRecord(event: .notification, session: "s1"), at: 0)
        a.apply(AttentionRecord(event: .notification, session: "s2"), at: 1)
        a.apply(AttentionRecord(event: .notification, session: nil), at: 1)       // unknown session: ignored
        #expect(a.waiting(at: 2) == ["s1", "s2"])
        a.apply(AttentionRecord(event: .userPromptSubmit, session: "s1"), at: 3)
        #expect(a.waiting(at: 4) == ["s2"])
        a.apply(AttentionRecord(event: .preToolUse, session: "s2"), at: 5)         // answered: a tool runs
        #expect(a.waiting(at: 6).isEmpty)
        a.apply(AttentionRecord(event: .stop, session: "s4"), at: 6)               // finished a response: waits for a look
        #expect(a.waiting(at: 6) == ["s4"])
        a.apply(AttentionRecord(event: .userPromptSubmit, session: "s4"), at: 6.5)
        a.apply(AttentionRecord(event: .notification, session: "s5"), at: 7)
        a.acknowledge("s5")
        #expect(a.waiting(at: 8).isEmpty)
        a.apply(AttentionRecord(event: .notification, session: "s5"), at: 9)          // a new notification shows it again
        #expect(a.waiting(at: 9) == ["s5"])
        a.apply(AttentionRecord(event: .preToolUse, session: "s5"), at: 9.5)
        a.apply(AttentionRecord(event: .notification, session: "s3"), at: 10)
        #expect(a.waiting(at: 10 + 16 * 60).isEmpty)                              // nobody answered for 15 minutes
    }

    @Test func attentionFileReadsTheSessionField() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("att-\(UUID().uuidString).log")
        try Data("".utf8).write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        let file = AttentionFile(url: url)
        _ = file.pollRecords()
        let h = try FileHandle(forWritingTo: url); try h.seekToEnd()
        try h.write(contentsOf: Data("{\"event\":\"notification\",\"time\":1,\"session\":\"abc\"}\n{\"event\":\"stop\",\"time\":2}\n".utf8)); try h.close()
        #expect(file.pollRecords() == [AttentionRecord(event: .notification, session: "abc"), AttentionRecord(event: .stop, session: nil)])
    }
}

struct ClaudeAppUsageTests {
    @Test func parsesTheButtonDescription() {
        #expect(ClaudeAppUsageSource.parse("Usage: 45% of session limit, Resets in 3 hr 49 min") == 45)
        #expect(ClaudeAppUsageSource.parse("Usage: 5% of session limit, Resets in 59 min") == 5)
        #expect(ClaudeAppUsageSource.parse("Usage: 100% of session limit, Resets in 1 min") == 100)
        // The wording since about December 2026 (seen 2026-12-12).
        #expect(ClaudeAppUsageSource.parse("Usage: 37% of 5-hour limit, Resets Sun 1:20 AM") == 37)
        #expect(ClaudeAppUsageSource.parse("Usage: 45% of weekly limit") == nil)
        #expect(ClaudeAppUsageSource.parse("Model: Sonnet 5.5 Medium") == nil)
        #expect(ClaudeAppUsageSource.parse("Usage: lots") == nil)
    }

    @Test func readsEitherLimit() {
        #expect(ClaudeAppUsageSource.parseReading("Usage: 37% of 5-hour limit, Resets Sun 1:20 AM")! == (UsageWindow.fiveHour, 37))
        #expect(ClaudeAppUsageSource.parseReading("Usage: 12% of weekly limit, Resets Mon 9:00 AM")! == (UsageWindow.weekly, 12))
        #expect(ClaudeAppUsageSource.parseReading("Usage: 8% of 7-day limit")! == (UsageWindow.weekly, 8))
        #expect(ClaudeAppUsageSource.parseReading("Usage: 50% of something") == nil)
        #expect(ClaudeAppUsageSource.parseReading("Model: Sonnet 5.5 Medium") == nil)
    }

    @Test func ultraShowsTheWeeklyLimit() {
        #expect(UsageWindow.shown(chosen: .fiveHour, plan: "Ultra") == .weekly)
        #expect(UsageWindow.shown(chosen: .weekly, plan: "Ultra") == .weekly)
        #expect(UsageWindow.shown(chosen: .fiveHour, plan: "Max") == .fiveHour)
        #expect(UsageWindow.shown(chosen: .fiveHour, plan: nil) == .fiveHour)
    }

    @Test func tileNamesTheWeeklyLimit() {
        var state = ScreenState()
        state.planName = "Ultra"; state.usageWindow = .weekly
        #expect(ScreenRenderer.usageCaption(state) == "Claude Ultra weekly")
        state.planName = "Max"; state.usageWindow = .fiveHour
        #expect(ScreenRenderer.usageCaption(state) == "Claude Max usage")
    }
}

struct ClaudeAppPlanTests {
    @Test func readsThePlanFromTheAccountButton() {
        #expect(ClaudeAppUsageSource.parsePlan("Jane Doe Pro") == "Pro")
        #expect(ClaudeAppUsageSource.parsePlan("Jane Doe Max") == "Max")
        #expect(ClaudeAppUsageSource.parsePlan("Jane Doe Ultra") == "Ultra")
        #expect(ClaudeAppUsageSource.parsePlan("Max") == nil)                   // a lone word is not an account label
        #expect(ClaudeAppUsageSource.parsePlan("Add context") == nil)
        #expect(ClaudeAppUsageSource.parsePlan("Model: Sonnet 5.5 Medium") == nil)
    }
}

struct TitleFitterTests {
    let width: CGFloat = 90, height: CGFloat = 42

    @Test func shortTitleGetsTheBigFont() {
        let r = TitleFitter.fit("Blueprints", width: width, height: height)
        #expect(r.lines == ["Blueprints"] && r.fontSize == 17 && !r.truncated)
    }

    @Test func longTitleWrapsAtWordsAndNothingIsCut() {
        let r = TitleFitter.fit("Lighthouse day-to-day notes", width: width, height: height)
        #expect(!r.truncated && r.lines.count >= 2)
        #expect(r.lines.joined(separator: " ").replacingOccurrences(of: "- ", with: "-") == "Lighthouse day-to-day notes"
                || r.lines.joined(separator: " ").contains("Lighthouse"))
        #expect(CGFloat(r.lines.count) * r.lineHeight <= height)
    }

    @Test func linesAreBalanced() {
        let r = TitleFitter.fit("Garden planner dashboard", width: width, height: height)
        let m = r.lines.map { ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: r.fontSize, weight: .semibold)]).width }
        #expect(r.lines.count == 2 && abs(m[0] - m[1]) < 40)
    }

    @Test func aLongWordIsBrokenAtSlashesNotMidWord() {
        let r = TitleFitter.fit("Printer Lab A1 API/Claude integration", width: width, height: height)
        #expect(!r.truncated)
        #expect(r.lines.joined().replacingOccurrences(of: " ", with: "") == "PrinterLabA1API/Claudeintegration")
    }

    @Test func aHugeTitleShrinksAndEndsWithAnEllipsis() {
        let r = TitleFitter.fit(String(repeating: "wordy ", count: 30), width: width, height: height)
        #expect(r.truncated && r.lines.last!.hasSuffix("…") && r.fontSize == 11)
        #expect(CGFloat(r.lines.count) * r.lineHeight <= height)
    }

    @Test func aSingleHugeWordIsBrokenByLetters() {
        let r = TitleFitter.fit("Supercalifragilisticexpialidocious", width: width, height: height)
        #expect(r.lines.count >= 2)
    }
}

struct SingleLineFitTests {
    func width(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width
    }

    @Test func shortTextKeepsItsSize() {
        let r = TitleFitter.singleLine("Voice stopped", width: 104)
        #expect(r.text == "Voice stopped" && r.size == 13)
    }

    @Test func longTextAlwaysFitsTheWidth() {
        for text in ["Opening Garden-Planner 2026 custom dashboard/integrations", "Locked: Claude Desktop Beta", "Open a Claude chat · allow Accessibility"] {
            let r = TitleFitter.singleLine(text, width: 104)
            #expect(width(r.text, r.size) <= 104)
        }
        #expect(TitleFitter.singleLine("Opening Garden-Planner 2026 custom dashboard/integrations", width: 104).text.hasSuffix("…"))
    }
}
