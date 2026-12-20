import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

fileprivate extension JSONValue {
    subscript(index: Int) -> JSONValue? { arrayValue.flatMap { index < $0.count ? $0[index] : nil } }
}

/// `watch_device` and `stop_watching` on the app's side (docs/history/DESIGN-mcp.md 3.10, 3.11): the assistant only asks, the user
/// starts the session, the assistant gets only the changes of that one device. Clocks are the tests' own.
struct WatchDeskTests {
    static func desk(_ clock: Shared<Double>, open: Bool = true) -> WatchDesk {
        let counter = Shared<UInt64>(0)
        let desk = WatchDesk(clock: { clock.value }, random: { counter.change { $0 += 1 }; return counter.value })
        if open { desk.open() }
        return desk
    }

    static let six = WatchedDevice(vendorID: 0x1209, productID: 1, usagePage: 0xFF00, usage: 1, name: "Six\u{202E} Keys")

    static func ask(_ desk: WatchDesk, _ args: JSONObject = ["reason": "To learn your pad's six keys."], client: String = "claude-code",
                    wait: Int = 0) async -> Result<JSONValue, BridgeError> {
        await desk.poll(args, client: client, hint: nil, waitMs: wait)
    }

    static func code(_ result: Result<JSONValue, BridgeError>) -> String? { if case .failure(let error) = result { error.code } else { nil } }
    static func value(_ result: Result<JSONValue, BridgeError>) -> JSONValue? { if case .success(let value) = result { value } else { nil } }

    @Test func theAssistantOnlyAsksAndTheUserStartsIt() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock)
        #expect(Self.code(await Self.ask(desk, [:])) == "badArguments")                      // a reason is needed
        #expect(Self.code(await Self.ask(desk, ["reason": .string(String(repeating: "x", count: 201))])) == "badArguments")
        let first = try #require(Self.value(await Self.ask(desk, ["reason": "To learn\u{200B} your pad's six keys."], client: "claude\u{202E}-code")))
        #expect(first["state"] == "waitingForUser")
        let id = try #require(first["watchId"]?.stringValue)
        #expect(id == "w-0000000000000001")
        let request = try #require(desk.waiting)
        #expect(request.client == "claude-code" && request.reason == "To learn your pad's six keys.")   // cleaned, shown quoted
        #expect(desk.state == "requested")
        // One at a time, for the whole app.
        #expect(Self.code(await Self.ask(desk, client: "other")) == "sessionBusy")
        clock.value += 1
        #expect(Self.value(await desk.poll(["watchId": .string(id)], client: "claude-code", hint: nil, waitMs: 0))?["state"] == "waitingForUser")
        // Nothing the device sends counts before Allow.
        desk.report([2, 0], ms: 0)
        #expect(desk.began(id, device: Self.six, secondsLeft: 600))
        #expect(desk.waiting == nil && desk.watching?.device == Self.six && desk.state == "watching")
        #expect(!desk.began(id, device: Self.six, secondsLeft: 600))                         // only once
        desk.report([2, 0x00], ms: 10)                                                         // the first of an id: its baseline
        desk.report([2, 0x01], ms: 400)
        desk.report([2, 0x00], ms: 500)
        clock.value += 1
        let watching = try #require(Self.value(await desk.poll(["watchId": .string(id)], client: "claude-code", hint: nil, waitMs: 0)))
        #expect(watching["state"] == "watching" && watching["endsInSeconds"] == 600 && watching["cursor"] == 2)
        #expect(watching["device"]?["name"]?["untrusted"] == "Six Keys" && watching["device"]?["name"]?["altered"] == true)
        #expect(watching["device"]?["vendorId"] == "0x1209" && watching["device"]?["deviceRef"] == nil)
        #expect(watching["baseline"] == [["reportId": 2, "length": 2, "bytes": "02 00"]])
        #expect(watching["events"]?[0] == ["seq": 1, "ms": 400, "reportId": 2,
                                           "changes": [["byte": 1, "from": "0x00", "to": "0x01", "bits": [["bit": 0, "value": 1]]]]])
        #expect(watching["events"]?[1]?["changes"]?[0]?["bits"] == [["bit": 0, "value": 0]])
        clock.value += 1
        let later = try #require(Self.value(await desk.poll(["watchId": .string(id), "after": 2], client: "claude-code", hint: nil, waitMs: 0)))
        #expect(later["events"] == [] && later["baseline"] == [] && later["cursor"] == 2)    // the baseline is sent once
        // Polls at least 0.25 s apart.
        #expect(Self.code(await desk.poll(["watchId": .string(id)], client: "claude-code", hint: nil, waitMs: 0)) == "rateLimited")
        // stop_watching ends it in the app too, and is idempotent.
        let stopped = Shared<[WatchDesk.EndReason]>([])
        desk.onStop { reason in stopped.change { $0.append(reason) } }
        #expect(Self.value(desk.stop(id)) == ["state": "ended", "endedBecause": "stopped"])
        #expect(stopped.value == [.stopped] && desk.watching == nil && desk.state == "none")
        #expect(Self.value(desk.stop(id)) == ["state": "ended", "endedBecause": "stopped"] && stopped.value == [.stopped])
        clock.value += 1
        #expect(Self.value(await desk.poll(["watchId": .string(id)], client: "claude-code", hint: nil, waitMs: 0))?["endedBecause"] == "stopped")
        #expect(Self.code(desk.stop("w-00000000000000ff")) == "unknownWatch")
        // Ended is final: a report after the end reaches nobody.
        desk.report([2, 1], ms: 900)
        #expect(desk.lastChanges().isEmpty)
    }

    @Test func aDeclineKeepsTheAssistantAwayForTenMinutes() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock)
        let id = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        desk.declined(id)
        clock.value += 1
        #expect(Self.value(await desk.poll(["watchId": .string(id)], client: "claude-code", hint: nil, waitMs: 0)) == ["state": "ended", "watchId": .string(id), "endedBecause": "declined"])
        let again = await Self.ask(desk)
        #expect(Self.code(again) == "notAskedAgain")
        if case .failure(let error) = again { #expect(error.detail["seconds"] == 599) }
        clock.value += 600
        #expect(Self.value(await Self.ask(desk))?["state"] == "waitingForUser")
    }

    @Test func theSwitchALessonAndTimeEndOrRefuseIt() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock, open: false)
        #expect(Self.code(await Self.ask(desk)) == "assistantsOff")
        desk.open()
        desk.lessonRuns(true)
        #expect(Self.code(await Self.ask(desk)) == "addingDevice")
        desk.lessonRuns(false)
        // A request nobody answers goes after 10 minutes.
        let old = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        clock.value += 600
        #expect(desk.waiting == nil)
        #expect(Self.value(desk.peek(old))?["endedBecause"] == "expired")
        // A session nobody polls for a minute ends.
        let id = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        desk.began(id, device: Self.six, secondsLeft: 600)
        clock.value += 59
        #expect(!desk.endIfAssistantGone())
        clock.value += 1
        #expect(desk.endIfAssistantGone() && desk.watching == nil && Self.value(desk.peek(id))?["endedBecause"] == "assistantGone")
        // The switch goes off: the session ends and the app is told to stop it.
        let next = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        desk.began(next, device: Self.six, secondsLeft: 600)
        let stopped = Shared<[WatchDesk.EndReason]>([])
        desk.onStop { reason in stopped.change { $0.append(reason) } }
        desk.close()
        #expect(stopped.value == [.assistantsOff] && Self.value(desk.peek(next))?["endedBecause"] == "assistantsOff")
        // The app's own end: the first reason counts.
        desk.open()
        let last = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        desk.began(last, device: Self.six, secondsLeft: 600)
        desk.ended(.unplugged)
        desk.ended(.stopped)
        #expect(Self.value(desk.peek(last))?["endedBecause"] == "unplugged")
    }

    @Test func aCapIsSummedUpAsMotionAndAKeyInTheSameReportStillShows() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock)
        let id = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        desk.began(id, device: Self.six, secondsLeft: 600)
        desk.report([1, 0, 0, 0, 0, 0], ms: 0)
        // 40 reports in one second: bytes 1 and 2 are a signed little-endian axis.
        for step in 1...40 {
            let value = Int16(step * 10 - 200)
            desk.report([1, UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8), 0, 0, 0], ms: step * 20)
        }
        // A key bit in byte 4 while the cap moves.
        desk.report([1, 0x2C, 0x01, 0, 0x04, 0], ms: 820)
        let answer = try #require(Self.value(desk.peek(id)))
        let events = try #require(answer["events"]?.arrayValue)
        // The first twenty changes are listed before the rate shows it is motion; then only the key.
        #expect(events.count == 21)
        #expect(events.last?["changes"] == [["byte": 4, "from": "0x00", "to": "0x04", "bits": [["bit": 2, "value": 1]]]])
        clock.value += 1
        let polled = try #require(Self.value(await desk.poll(["watchId": .string(id), "after": 21,
                                                              "decode": [["reportId": 1, "byte": 1, "size": 2, "signed": true, "order": "little"]]],
                                                             client: "claude-code", hint: nil, waitMs: 0)))
        #expect(polled["motion"] == [["reportId": 1, "samples": 21, "changingBytes": [1, 2]]])
        #expect(polled["decoded"]?[0]?["min"] == -190 && polled["decoded"]?[0]?["max"] == 300 && polled["decoded"]?[0]?["last"] == 300)
        clock.value += 1
        // The summary is per poll.
        #expect(Self.value(await desk.poll(["watchId": .string(id), "after": 21], client: "claude-code", hint: nil, waitMs: 0))?["motion"] == [])
    }

    @Test func atMost200PerAnswerAnd2000KeptTheRestCounted() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock)
        let id = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        desk.began(id, device: Self.six, secondsLeft: 600)
        desk.report([2, 0], ms: 0)
        // Slow presses (one change a second): never motion.
        for step in 1...2100 { desk.report([2, UInt8(step % 2)], ms: step * 1000) }
        let answer = try #require(Self.value(desk.peek(id)))
        #expect(answer["dropped"] == 100 && answer["events"]?.arrayValue?.count == 200)
        #expect(answer["events"]?[0]?["seq"] == 101 && answer["cursor"] == 300)
        #expect(desk.lastChanges().count == 20)
    }

    @Test func aWaitingCallHearsAllowAtOnce() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock)
        let id = try #require(Self.value(await Self.ask(desk))?["watchId"]?.stringValue)
        clock.value += 1
        let call = Task { await desk.poll(["watchId": .string(id)], client: "claude-code", hint: nil, waitMs: 25_000) }
        while desk.waiterCount == 0 { await Task.yield() }
        desk.began(id, device: Self.six, secondsLeft: 600)
        #expect(Self.value(await call.value)?["state"] == "watching")
        #expect(desk.waiterCount == 0)
    }
}

/// The window's model on the same `LearningSession` as "Add a Device…", with a fake way into macOS.
@MainActor
struct AssistantWatchModelTests {
    @MainActor final class Env {
        let access = FakeLearningAccess()
        let clock = Shared<Double>(1000)
        let desk: WatchDesk
        let model: AssistantWatchModel
        init() {
            access.present = [LearnFixture.axes(), LearnFixture.keyboard(5)]
            let clock = clock
            desk = WatchDeskTests.desk(clock)
            model = AssistantWatchModel(desk: desk, access: access, known: { _, _ in nil }, now: { clock.value })
        }
        func ask() async -> String? { WatchDeskTests.value(await WatchDeskTests.ask(desk))?["watchId"]?.stringValue }
    }

    @Test func allowWorksOnlyAfterAMomentAndOnlyForAWatchableDevice() async throws {
        let env = Env(), model = env.model
        let id = try #require(await env.ask())
        model.load()
        #expect(model.request?.id == id && model.available.count == 1 && model.unavailable.count == 1)   // the keyboard is never offered
        #expect(model.chosenID == model.available.first?.id && !model.canAllow)
        model.allow()
        #expect(env.access.listeners.isEmpty)                                                   // no click counts before the moment
        model.becameKey()
        env.clock.value += 0.5
        model.tick()
        #expect(!model.canAllow)
        env.clock.value += 0.5
        model.tick()
        #expect(model.canAllow)
        model.resignedKey()                                                                     // behind another window: the wait starts over
        #expect(!model.canAllow)
        model.becameKey(); env.clock.value += 1; model.tick()
        model.allow()
        #expect(model.phase == .watching && env.access.open.count == 1 && env.desk.watching?.device.name == "Six Keys")
        // Reports reach the assistant with byte 0 the report id, as a recipe counts.
        env.access.report([3, 0, 0]); env.clock.value += 0.1
        env.access.report([3, 1, 0])
        let answer = try #require(WatchDeskTests.value(env.desk.peek(id)))
        #expect(answer["events"]?[0]?["reportId"] == 3 && answer["events"]?[0]?["ms"] == 100)
        model.tick()
        #expect(model.changes.count == 1 && model.secondsLeft == 600)
        // Stop: the device is let go and the assistant hears it.
        model.stop()
        #expect(env.access.open.isEmpty && model.phase == .ended(.stopped) && WatchDeskTests.value(env.desk.peek(id))?["endedBecause"] == "stopped")
    }

    @Test func declineStopWatchingAndTheEndsOfASession() async throws {
        let env = Env(), model = env.model
        var id = try #require(await env.ask())
        model.load(); model.decline()
        #expect(model.phase == .ended(.declined) && env.access.listeners.isEmpty && WatchDeskTests.value(env.desk.peek(id))?["endedBecause"] == "declined")
        env.clock.value += 600
        id = try #require(await env.ask())
        model.load(); model.becameKey(); env.clock.value += 1; model.tick(); model.allow()
        #expect(model.isWatching)
        // stop_watching: the app's session ends at its next tick (or at once by `onStop`).
        _ = env.desk.stop(id)
        model.tick()
        #expect(env.access.open.isEmpty && !model.isWatching)
        // Time up and unplugging each end it, and the assistant hears why. (Sleep, lock and quit go through
        // `LearningSession.endAll`, which other tests' sessions share: not called here.)
        for (end, reason) in [("time", "timeUp"), ("unplug", "unplugged")] {
            env.clock.value += 1
            let next = try #require(await env.ask())
            model.load(); model.becameKey(); env.clock.value += 1; model.tick(); model.allow()
            #expect(model.isWatching, "\(end)")
            switch end {
            case "time": env.clock.value += 600; model.tick()
            default: env.access.set([LearnFixture.keyboard(5)])
            }
            #expect(env.access.open.isEmpty && WatchDeskTests.value(env.desk.peek(next))?["endedBecause"] == .string(reason), "\(end)")
            env.access.present = [LearnFixture.axes(), LearnFixture.keyboard(5)]
        }
    }

    /// Review: after an answer, the window stayed on "Watching has ended" for every later request. And a request shown while the
    /// window is already in front (no new "in front" from macOS) still waits its moment before Allow.
    @Test func aLaterRequestIsAskedAgainAndWaitsItsOwnMoment() async throws {
        let env = Env(), model = env.model
        _ = try #require(await env.ask())
        model.load(); model.becameKey(); env.clock.value += 5; model.tick()
        #expect(model.canAllow)
        model.decline()
        #expect(model.phase == .ended(.declined))
        env.clock.value += 600
        let next = try #require(await env.ask())
        model.load()                                                                            // the menu line, the window still in front
        #expect(model.phase == .asking && model.request?.id == next && !model.canAllow)
        env.clock.value += 0.9; model.tick()
        #expect(!model.canAllow)
        env.clock.value += 0.1; model.tick()
        #expect(model.canAllow)
        model.load()                                                                            // the same request again: no new wait
        #expect(model.canAllow)
        model.allow()
        #expect(model.isWatching)
        model.stop()
    }

    @Test func neverDuringALessonNorTheOtherWayRound() async throws {
        let env = Env(), model = env.model
        _ = try #require(await env.ask())
        let lesson = AddDeviceModel(access: env.access, known: { _, _ in nil }, taken: { [] }, now: { env.clock.value }, review: { _, _ in false })
        lesson.refreshDevices(); lesson.goOn(); lesson.start()
        #expect(lesson.listening == .on)
        model.load(); model.becameKey(); env.clock.value += 1; model.tick(); model.allow()
        #expect(model.phase == .refused("busy") && env.access.open.count == 1 && env.desk.watching == nil)
        lesson.close()
        model.allow()
        #expect(model.phase == .watching)
        let other = AddDeviceModel(access: env.access, known: { _, _ in nil }, taken: { [] }, now: { env.clock.value }, review: { _, _ in false })
        other.refreshDevices(); other.goOn(); other.start()
        #expect(other.before == .refused("busy") && env.access.open.count == 1)
        model.close()
        #expect(env.access.open.isEmpty)
    }
}
