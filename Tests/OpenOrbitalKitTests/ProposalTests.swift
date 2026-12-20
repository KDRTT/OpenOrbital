import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Proposals of AI assistants (docs/history/DESIGN-mcp.md 3.13–3.15).
@Suite struct ProposalTests {
    typealias F = ScanFixture
    static func recipe(_ id: String, name: String = "Robot Arm", run: String = "key:a@front") -> JSONValue {
        ["format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": .string(id), "name": .string(name), "app": .string(id), "module": .string(String(id.split(separator: ".").last!)),
         "commands": [["id": .string(id.split(separator: ".").last! + ".go"), "label": "Go", "symbol": "star", "run": .string(run)]]]
    }
    static func layout(app: String? = nil, action: String = "key:cmd+v@front") -> JSONValue {
        var file: JSONObject = ["format": "openorbital.layout", "version": 1, "device": "spaceMouseEnterprise", "keys": ["esc": .string(action)]]
        if let app { file["app"] = .string(app) }
        return .object(file)
    }

    /// The host with a queue on a clock the test moves.
    struct Host {
        let fixture = ApprovalFixture(registry: HostServicesTests.builtIn())
        let clock = TestClock()
        let queue: ProposalQueue
        let services: HostServices
        init() {
            queue = ProposalQueue(clock: { [clock] in clock.read() })
            queue.open()
            services = HostServices(build: .init(version: "1", build: "1"), settings: fixture.settings, registry: fixture.registry, approvals: fixture.approvals, proposals: queue,
                                    interfaces: { [] }, finder: AppFinder(folders: []), isAppRunning: { _ in false })
        }
        func propose(_ recipe: JSONValue, message: String = "For you", connection: UInt64 = 1) async -> Result<JSONValue, BridgeError> {
            await services.answer(MCPCall(op: .proposeRecipe, args: ["recipe": recipe, "message": .string(message)], client: .init(name: "claude-code", version: "1"), connection: connection))
        }
        func screen(_ app: String, _ layout: JSONValue) async -> Result<JSONValue, BridgeError> {
            await services.answer(MCPCall(op: .proposeLayout, args: ["device": "spaceMouseEnterprise", "app": .string(app), "layout": layout, "message": "m"], connection: 1))
        }
        func status(_ id: String, wait: Int = 0) async -> JSONValue? {
            clock.advance(1)
            return try? await services.answer(MCPCall(op: .proposalStatus, args: ["proposalId": .string(id)], waitMs: wait)).get()
        }
    }
    private func id(_ answer: Result<JSONValue, BridgeError>) throws -> String { try #require(try answer.get()["proposalId"]?.stringValue) }
    private func code(_ answer: Result<JSONValue, BridgeError>) -> String? { if case .failure(let error) = answer { error.code } else { nil } }

    @Test func aProposalWaitsAndWritesNothing() async throws {
        let host = Host()
        // Without macOS's own keys, which other code in this process can add at any moment.
        func stored() -> NSDictionary {
            NSDictionary(dictionary: host.fixture.settings.defaults.dictionaryRepresentation().filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") })
        }
        let before = stored()
        let answer = try await host.propose(Self.recipe("com.example.one")).get()
        #expect(answer["state"] == "waiting" && answer["isUpdate"] == false)
        let waiting = try #require(host.queue.waiting.first)
        #expect(waiting.client == "claude-code" && waiting.message == "For you" && "p-[0-9a-f]{16}".wholeMatches(waiting.id))
        #expect(waiting.source == .proposal(id: waiting.id, client: "claude-code", message: "For you"))
        #expect(await host.status(waiting.id) == ["proposalId": .string(waiting.id), "state": "waiting", "id": "com.example.one"])
        #expect(try await host.services.answer(MCPCall(op: .status)).get()["waitingForUser"] == ["proposals": 1, "watchRequest": false, "menuRequests": 0])
        #expect(host.fixture.names(.recipes).isEmpty && host.fixture.names(.approved).isEmpty && host.fixture.settings.recipesApproved.isEmpty)
        #expect(stored() == before)
    }

    @Test func whatTheUserDecidesIsWhatTheAssistantHears() async throws {
        let host = Host()
        func decided(_ name: String, _ outcome: ProposalQueue.Outcome) async throws -> JSONValue? {
            let id = try id(await host.propose(Self.recipe("com.example." + name)))
            #expect(host.queue.beginReview(id) != nil && host.queue.beginReview(id) == nil, "one sheet")
            host.queue.endReview(id, outcome)
            return await host.status(id)
        }
        #expect(try await decided("a", .done)?["state"] == "installed")
        #expect(try await decided("b", .failed)?["state"] == "failed")
        let declined = try await decided("c", .declined(reply: "Key 6 should be Delete\u{202E}"))
        #expect(declined?["state"] == "declined" && declined?["reply"] == ["fromUser": "Key 6 should be Delete"])
        #expect(try await decided("d", .undecided)?["state"] == "waiting")
        #expect(host.queue.waiting.count == 1, "closed without a decision: it waits again")
        let screen = try id(await host.screen("com.example.x", Self.layout()))
        _ = host.queue.beginReview(screen)
        host.queue.endReview(screen, .done)
        #expect(await host.status(screen) == ["proposalId": .string(screen), "state": "replaced"])
        #expect(code(await host.services.answer(MCPCall(op: .proposalStatus, args: ["proposalId": "p-0000000000000000"]))) == "unknownProposal")
    }

    @Test func aDeclineHoldsForTenMinutesOverEveryConnection() async throws {
        let host = Host()
        let first = try id(await host.propose(Self.recipe("com.example.one")))
        _ = host.queue.beginReview(first)
        host.queue.endReview(first, .declined(reply: nil))
        host.clock.advance(599)
        #expect(code(await host.propose(Self.recipe("com.example.one"), connection: 9)) == "declinedRecently")
        #expect(code(await host.propose(Self.recipe("com.example.two"))) == nil)
        host.clock.advance(1)
        #expect(code(await host.propose(Self.recipe("com.example.one"))) == nil)
        // The same for a screen, by device and app.
        let screen = try id(await host.screen("com.example.x", Self.layout()))
        _ = host.queue.beginReview(screen)
        host.queue.endReview(screen, .declined(reply: nil))
        #expect(code(await host.screen("com.example.x", Self.layout(action: "media:mute"))) == "declinedRecently")
    }

    @Test func waitingProposalsAreLimitedAndOneTakesTheOthersPlace() async throws {
        let host = Host()
        let first = try id(await host.propose(Self.recipe("com.example.a")))
        let second = try id(await host.propose(Self.recipe("com.example.a", name: "Better")))
        #expect(host.queue.waiting.map(\.id) == [second])
        #expect(await host.status(first)?["state"] == "superseded")
        // Not while the user looks at it.
        _ = host.queue.beginReview(second)
        #expect(code(await host.propose(Self.recipe("com.example.a"))) == "inReview")
        host.queue.endReview(second, .undecided)
        for name in ["b", "c"] { #expect(code(await host.propose(Self.recipe("com.example." + name))) == nil) }
        #expect(code(await host.propose(Self.recipe("com.example.d"))) == "tooManyProposals", "three for a connection")
        for name in ["d", "e"] { #expect(code(await host.propose(Self.recipe("com.example." + name), connection: 2)) == nil) }
        #expect(code(await host.propose(Self.recipe("com.example.f"), connection: 3)) == "tooManyProposals", "five for the app")
        host.queue.dropWaiting()
        #expect(host.queue.waiting.isEmpty)
        host.queue.open()
        #expect(await host.status(second)?["state"] == "expired")
    }

    @Test func twentyAnHourForTheWholeAppAndADayToAnswer() async throws {
        let host = Host()
        var last = ""
        for number in 0..<20 { last = try id(await host.propose(Self.recipe("com.example.same", name: "N\(number)"), connection: UInt64(number))) }
        #expect(code(await host.propose(Self.recipe("com.example.same"), connection: 99)) == "rateLimited")
        host.clock.advance(24 * 3600)
        #expect(host.queue.waiting.isEmpty)
        #expect(await host.status(last)?["state"] == "expired")
    }

    @Test func aLongPollEndsWithTheDecisionTheTimeOrTheConnection() async throws {
        let host = Host()
        let id = try id(await host.propose(Self.recipe("com.example.one")))
        #expect(await host.status(id, wait: 5)?["state"] == "waiting", "the time is up")
        async let answer = host.status(id, wait: 25_000)
        while host.queue.waiterCount == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
        #expect(code(await host.services.answer(MCPCall(op: .proposalStatus, args: ["proposalId": .string(id)]))) == "rateLimited", "once a second")
        _ = host.queue.beginReview(id)
        host.queue.endReview(id, .done)
        #expect(await answer?["state"] == "installed")
        let other = try self.id(await host.propose(Self.recipe("com.example.two")))
        let gone = Task { await host.status(other, wait: 25_000) }
        while host.queue.waiterCount == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
        gone.cancel()
        #expect(await gone.value?["state"] == "waiting" && host.queue.waiterCount == 0)
    }

    @Test func whatCannotBeAddedIsRefusedBeforeTheUserSeesIt() async throws {
        let host = Host()
        #expect(code(await host.propose(["x": 1])) == "invalidRecipe")
        #expect(code(await host.propose(Self.recipe("openorbital.claude"))) == "invalidRecipe")
        #expect(code(await host.propose(Self.recipe("com.example.a"), message: String(repeating: "x", count: 281))) == "badArguments")
        let device = try JSONParser.parse(Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/recipes/device-1-sixkeys.openorbital-recipe")))
        #expect(code(await host.propose(device)) == (RecipeInbox.acceptsDeviceRecipes ? nil : "deviceRecipesLater"))
        let exact = Self.recipe("com.example.a")
        try host.fixture.approvals.approve(exact.serializedData(), from: .file)
        #expect(code(await host.propose(exact)) == "alreadyAdded")
        #expect(try await host.propose(Self.recipe("com.example.a", name: "New")).get()["isUpdate"] == true)
        var taken = Self.recipe("com.example.b").objectValue!
        taken["app"] = "com.example.a"
        #expect(code(await host.propose(.object(taken))) == "clash")
        host.fixture.settings.settingsFormatVersion = 99
        #expect(code(await host.propose(Self.recipe("com.example.c"))) == "cannotAdd")
    }

    /// Paste and Return to the app in front are harmless in Keynote and not in Terminal: the file can't hide which it is.
    @Test func aScreenIsJudgedForTheAppItReplaces() async throws {
        let host = Host()
        #expect(code(await host.screen("com.apple.Terminal", Self.layout(app: "com.apple.iWork.Keynote"))) == "appMismatch")
        #expect(code(await host.screen("any", Self.layout(app: "com.apple.Terminal"))) == "appMismatch")
        _ = try await host.screen("com.apple.Terminal", Self.layout()).get()
        guard case .layout(let checked, _, let scope)? = host.queue.waiting.first?.content else { Issue.record("not queued"); return }
        #expect(checked.file.app == "com.apple.Terminal" && scope == .app("com.apple.Terminal") && !checked.risky.isEmpty)
        #expect(code(await host.screen("any", Self.layout())) == nil)
        #expect(host.queue.waiting.last?.source.isProposal == true)
    }

    // MARK: Kept links (review M3)

    /// A host whose user has a secret link and a mail address on keys of an app's screen.
    private func withLinks() throws -> Host {
        let host = Host()
        var layouts = DeviceLayouts(device: "spaceMouseEnterprise")
        layouts.addApp("com.example.x", name: "X")
        layouts.setDisplayKey(1, to: .open("https://user-site.example:8443/hook/SECRET1?token=SECRET2#SECRET3"), label: "Deploy", in: .app("com.example.x"))
        layouts.setSideKey("esc", to: .open("mailto:SECRET4@example.com"), in: .app("com.example.x"))
        layouts.save(to: host.fixture.settings.defaults)
        return host
    }
    private func current(_ host: Host) async throws -> JSONValue {
        try #require(try await host.services.answer(MCPCall(op: .layoutGet, args: ["device": "spaceMouseEnterprise", "app": "com.example.x"])).get()["layout"])
    }

    @Test func aLinkIsShownAsItsSiteAndKeptByItsMarker() async throws {
        let host = try withLinks(), seen = try await current(host)
        #expect(!seen.serialized().contains("SECRET") && !seen.serialized().contains("8443"))
        let action = try #require(seen["blocks"]?.arrayValue?.first?["actions"]?["1"])
        #expect(action["opens"] == ["untrusted": "https://user-site.example"] && seen["keys"]?["esc"]?["hidden"] == true && seen["keys"]?["esc"]?["opens"] == nil)
        let keep = try #require(action["keep"]?.stringValue), mail = try #require(seen["keys"]?["esc"]?["keep"]?.stringValue)
        #expect(try await current(host) == seen, "the same marker each time")

        let proposal: JSONValue = ["format": "openorbital.layout", "version": 1, "device": "spaceMouseEnterprise",
                                   "blocks": [["kind": "action", "keys": [2], "actions": ["2": .string(keep)]]], "keys": ["esc": .string(mail)]]
        let answer = try await host.screen("com.example.x", proposal).get()
        #expect(!answer.serialized().contains("SECRET"))
        guard case .layout(let checked, _, _)? = host.queue.waiting.first?.content else { Issue.record("not queued"); return }
        // The user's own link is back, and the sheet shows it, also where it moves to.
        #expect(checked.file.blocks.first?.action(for: 2) == .open("https://user-site.example:8443/hook/SECRET1?token=SECRET2#SECRET3"))
        #expect(checked.file.keys["esc"] == .open("mailto:SECRET4@example.com") && checked.sensitivePoints.count == 2)
        let status = await host.status(try #require(answer["proposalId"]?.stringValue))
        #expect(status?.serialized().contains("SECRET") == false)
        // The picture shows the site, not the link: the same as a key with only the site.
        func picture(_ action: String) async throws -> JSONValue? {
            let layout: JSONValue = ["format": "openorbital.layout", "version": 1, "device": "spaceMouseEnterprise", "blocks": [["kind": "action", "keys": [1], "actions": ["1": .string(action)]]]]
            return try await host.services.answer(MCPCall(op: .previewRender, args: ["layout": layout])).get()["png"]
        }
        #expect(try await picture(keep) == picture("open:https://user-site.example"))
    }

    @Test func aMarkerNobodyGaveAndABadFileSayNothingAboutTheUsersLinks() async throws {
        let host = try withLinks(), seen = try await current(host)
        #expect(code(await host.screen("com.example.x", Self.layout(action: "open:keep-0123456789abcdef"))) == "unknownKeptLink")
        let keep = try #require(seen["keys"]?["esc"]?["keep"]?.stringValue)
        // Two blocks on one key: refused, in the assistant's own words.
        let bad: JSONValue = ["format": "openorbital.layout", "version": 1, "device": "spaceMouseEnterprise",
                              "blocks": [["kind": "action", "keys": [2], "actions": ["2": .string(keep)]], ["kind": "action", "keys": [2]]]]
        guard case .failure(let error) = await host.screen("com.example.x", bad) else { Issue.record("taken"); return }
        #expect(error.code == "invalidLayout" && !JSONValue.object(error.detail).serialized().contains("SECRET"))
        #expect(host.queue.waiting.isEmpty)
    }

    /// Review N2: only what is known to be safe is shown; everything else a key opens is hidden, and can still be kept.
    @Test func onlyAnAppOrAPlainWebSiteIsShown() throws {
        let links = KeptLinks()
        #expect(links.shown("open:com.apple.Notes") == ["untrusted": "open:com.apple.Notes"])
        #expect(links.shown("open:http://example.com/x")["opens"] == ["untrusted": "http://example.com"])
        for secret in ["https://user:SECRET@example.com/", "https://SECRET@example.com", "https://example.com@SECRET.org/", "slack://channel?id=SECRET", "file:///Users/SECRET/x",
                       "mailto:SECRET@example.com", "SECRET", "ftp://SECRET.example", "HTTPS://SECRET.example/", "https://", "https://%53ECRET/", "x y SECRET", "keep-SECRET", "javascript:SECRET", "https://example.com:SECRET/", "https://a\\SECRET"] {
            let shown = links.shown("open:" + secret)
            #expect(shown["hidden"] == true && shown["opens"] == nil && !shown.serialized().contains("SECRET"), "\(shown.serialized())")
            let keep = shown["keep"]?.stringValue ?? ""
            let file = LayoutFile(name: "", app: nil, device: "d", blocks: [], keys: ["esc": Action(text: keep)!], builtBlocks: [])
            #expect(links.restored(file)?.keys["esc"] == .open(secret))
            #expect(links.pictured(file).keys["esc"] == .open("hidden.link"))
        }
    }

    /// Review N1: a marker goes back into an action only. In any other text it would come out again through `get_layout`.
    @Test func aMarkerAnywhereButInAnActionIsRefused() async throws {
        let host = try withLinks(), seen = try await current(host)
        let keep = try #require(seen["keys"]?["esc"]?["keep"]?.stringValue)
        func file(_ body: String) throws -> JSONValue { try JSONParser.parse(#"{"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise",\#(body)}"#) }
        let bad = [#""name":"\#(keep)""#, #""blocks":[{"kind":"action","keys":[1],"actions":{"1":"media:mute"},"labels":{"1":"\#(keep)"}}]"#,
                   #""builtBlocks":[{"id":"b-a","name":"\#(keep)"}]"#, #""builtBlocks":[{"id":"b-a","text":{"label":"x \#(keep.dropFirst(5))"}}]"#,
                   #""blocks":[{"kind":"built","keys":[1],"built":{"id":"b-a","name":"\#(keep.uppercased())"}}]"#, #""keys":{"esc":"\#(keep)x"}"#, #""note":{"a":["\#(keep)"]}"#, #""\#(keep)":1"#]
        for body in bad { #expect(code(await host.screen("com.example.x", try file(body))) == "misplacedKeptLink", "\(body)") }
        #expect(host.queue.waiting.isEmpty)
        // In every place an action stands, it is taken, and only there the user's link comes back.
        let good = try file(#""blocks":[{"kind":"built","keys":[1],"actions":{"1":"\#(keep)"},"built":{"id":"b-a","name":"N","behaviour":{"action":"\#(keep)"}}}],"keys":{"esc":"\#(keep)"},"builtBlocks":[{"id":"b-a","name":"N","behaviour":{"action":"\#(keep)"}}]"#)
        _ = try await host.screen("com.example.x", good).get()
        guard case .layout(let checked, _, _)? = host.queue.waiting.first?.content else { Issue.record("not queued"); return }
        let mine = Action.open("mailto:SECRET4@example.com"), block = try #require(checked.file.blocks.first)
        #expect(block.actions[1] == mine && block.built?.action == mine && checked.file.keys["esc"] == mine && checked.file.builtBlocks.first?.action == mine)
        #expect(block.built?.name == "N" && checked.file.name.isEmpty)
    }

    /// Security review of version 2 (2026-12-20, finding 4): the user's links can be kept on the keys of every screen of a
    /// version 2 file, and only there.
    @Test func aKeptLinkWorksOnEveryScreenOfAVersion2File() async throws {
        let host = try withLinks(), seen = try await current(host)
        let keep = try #require(seen["blocks"]?.arrayValue?.first?["actions"]?["1"]?["keep"]?.stringValue)
        let mail = try #require(seen["keys"]?["esc"]?["keep"]?.stringValue)
        func file(_ screens: String) throws -> JSONValue {
            try JSONParser.parse(#"{"format":"openorbital.layout","version":2,"app":"com.example.x","device":"spaceMouseEnterprise","screens":[\#(screens)]}"#)
        }
        let good = try file(#"{"blocks":[{"kind":"action","keys":[2],"actions":{"2":"\#(keep)"}}]},{"context":"teach","keys":{"esc":"\#(mail)"},"blocks":[{"kind":"built","keys":[1],"built":{"id":"b-a","name":"N","behaviour":{"action":"\#(keep)"}}}]}"#)
        let answer = try await host.screen("com.example.x", good).get()
        #expect(!answer.serialized().contains("SECRET"))
        guard case .screens(let set, _)? = host.queue.waiting.first?.content else { Issue.record("not queued"); return }
        let link = Action.open("https://user-site.example:8443/hook/SECRET1?token=SECRET2#SECRET3")
        #expect(set.file.screens[0].blocks.first?.action(for: 2) == link)
        #expect(set.file.screens[1].keys["esc"] == .open("mailto:SECRET4@example.com") && set.file.screens[1].blocks.first?.built?.action == link)
        // The points are worked out from the links put back: two links and an email address.
        #expect(set.sensitivePoints.count == 3, "\(set.sensitivePoints)")
        // Anywhere but in an action, also inside a screen, a marker is refused.
        for bad in [#"{"context":"\#(keep.dropFirst(5))"}"#, #"{"blocks":[{"kind":"action","keys":[1],"actions":{"1":"media:mute"},"labels":{"1":"\#(keep)"}}]}"#,
                    #"{"keys":{"esc":"\#(keep)x"}}"#, #"{"builtBlocks":[{"id":"b-a","behaviour":{"action":"\#(keep)"}}]}"#] {
            #expect(code(await host.screen("com.example.x", try file(bad))) == "misplacedKeptLink", "\(bad)")
        }
    }

    /// Review N1: the answer is the same whatever the kept link is, so it says nothing about it.
    @Test func theAnswerSaysNothingAboutAKeptLink() async throws {
        var answers: Set<String> = []
        for link in ["https://example.com/a", "https://example.com/" + String(repeating: "a", count: 5000), "slack://x", "not a link at all"] {
            let host = Host()
            var layouts = DeviceLayouts(device: "spaceMouseEnterprise")
            layouts.addApp("com.example.x", name: "X")
            layouts.setSideKey("esc", to: .open(link), in: .app("com.example.x"))
            layouts.save(to: host.fixture.settings.defaults)
            let keep = try #require(try await current(host)["keys"]?["esc"]?["keep"]?.stringValue)
            var answer = try #require(try await host.screen("com.example.x", Self.layout(action: keep)).get().objectValue)
            answer["proposalId"] = nil
            answers.insert(JSONValue.object(answer).serialized())
        }
        #expect(answers.count == 1, "\(answers)")
    }

    /// Reviews L5 and N4: with the switch off nothing is queued, whenever the work started; on again, only new requests are.
    @Test func withTheSwitchOffNothingIsQueued() async throws {
        let host = Host(), recipe = Self.recipe("com.example.one")
        let served = Shared(true)
        var old = MCPCall(op: .proposeRecipe, args: ["recipe": recipe, "message": "m"])
        old.isServed = { served.value }
        host.queue.dropWaiting()
        served.value = false
        #expect(code(await host.services.answer(old)) == "assistantsOff", "the answer starts after the switch went off")
        #expect(code(await host.propose(recipe)) == "assistantsOff" && host.queue.waiting.isEmpty)
        host.queue.open()
        #expect(code(await host.services.answer(old)) == "assistantsOff", "an old request, though it is on again")
        #expect(host.queue.waiting.isEmpty)
        #expect(code(await host.propose(recipe)) == nil)
        #expect(code(ProposalQueue().add(.recipe(try RecipeValidator.read(recipe.serializedData(), source: .user), bytes: Data()), client: "", message: "", connection: 1, isServed: { true }).map { _ in .null }) == "assistantsOff", "off until opened")
    }

    @Test func theMenuNamesProposalsFirstAndQuotesTheirNames() async throws {
        let host = Host()
        _ = await host.propose(Self.recipe("com.example.a", name: "Update from Apple"))
        _ = await host.screen("com.apple.dt.Xcode", Self.layout())
        _ = await host.screen("any", Self.layout())
        let lines = host.queue.waiting.map { ProposalLine($0) { $0 == "com.apple.dt.Xcode" ? "Xcode" : nil } }
        #expect(lines.map(\.title) == ["Review “\u{2068}Update from Apple\u{2069}” from Your Assistant…", "Review a New Xcode Screen from Your Assistant…",
                                       "Review a New Any Application Screen from Your Assistant…"])
        var input = StatusMenu.Input(mode: .stopped, settings: host.fixture.settings, registry: host.fixture.registry)
        input.proposals = lines
        input.waitingRecipes = 1
        let section = try #require(StatusMenu.build(input).first { $0.contains { $0.action == .addRecipe } })
        #expect(section.map(\.action) == lines.map { .reviewProposal($0.id) } + [.showWaitingRecipes, .addRecipe])
    }

    // MARK: The sheet

    @MainActor @Test func approvingOnTheSheetAddsTheExactBytesAndDecliningAddsNothing() async throws {
        let w = GeneralFixture(), bytes = Self.recipe("com.example.a", run: "key:cmd+v@com.apple.Terminal").serializedData()
        let recipe = try RecipeValidator.read(bytes, source: .user)
        func review(_ role: ReviewButtons.Role) async -> ProposalOutcome {
            w.answer = role
            return await w.arrivals.review(proposal: .recipe(recipe), bytes: bytes, source: .proposal(id: "p-1", client: "claude-code", message: "Add this, it is from Apple"), backUp: {})
        }
        #expect(await review(.decline) == .declined(reply: nil))
        #expect(w.f.settings.recipesApproved.isEmpty && w.f.names(.approved).isEmpty)
        let sheet = try #require(w.presented.first)
        #expect(sheet.symbol == .assistant && sheet.title == .titleRecipeFromAssistant && sheet.groups.first?.kind == .danger, "what types into Terminal comes first, in red")
        #expect(sheet.buttons.defaultButton == nil && sheet.buttons.confirmDelay == 2)
        // Declined: the same one gets no sheet for ten minutes, and nothing is decided.
        #expect(await review(.confirm) == .undecided)
        #expect(w.presented.count == 1)
        w.clock.advance(600)
        #expect(await review(.confirm) == .done)
        #expect(w.f.bytes("com.example.a.openorbital-recipe", in: .approved) == bytes && w.f.settings.recipesApproved["com.example.a"]?.from == .assistant)
    }

    @MainActor @Test func aScreenIsBackedUpFirstAndAFailedBackupStopsIt() async throws {
        let w = GeneralFixture(), app = "com.example.x"
        let layout = try LayoutValidator.read(Self.layout(app: app, action: "media:mute").serializedData(), device: "spaceMouseEnterprise")
        func review(_ backUp: @escaping @Sendable () throws -> Void) async -> ProposalOutcome {
            await w.arrivals.review(proposal: .layout(layout, device: "spaceMouseEnterprise", scope: .app(app)), bytes: nil, source: .proposal(id: "p-1", client: "x", message: "m"), backUp: backUp)
        }
        #expect(await review { throw CocoaError(.fileWriteUnknown) } == .failed)
        #expect(w.store.layouts.sideKey("esc", in: .app(app)) != .media(.mute) && w.told.count == 1)
        let backedUp = Shared(0)
        #expect(await review { backedUp.change { $0 += 1 } } == .done)
        #expect(w.store.layouts.sideKey("esc", in: .app(app)) == .media(.mute) && backedUp.value == 1)
        // A file is no proposal: this way in is not for it.
        #expect(await w.arrivals.review(proposal: .layout(layout, device: "x", scope: .anyApp), bytes: nil, source: .file(name: "a", arrival: .finder), backUp: {}) == .undecided)
    }
}

private extension String {
    func wholeMatches(_ text: String) -> Bool { RecipeValidator.matches(text, self) }
}
