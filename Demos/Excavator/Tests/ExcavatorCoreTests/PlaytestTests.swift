import Foundation
import Testing
@testable import ExcavatorCore

@Suite struct PlaytestTests {
    private func script(_ name: String) throws -> PlayScript {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../playtest/\(name)").standardized
        return try PlayScript.parse(try Data(contentsOf: url))
    }

    private func refused(_ text: String) -> String? {
        do { _ = try PlayScript.parse(Data(text.utf8)); return nil } catch { return (error as? PlayScript.Problem)?.description }
    }

    /// The example script takes a pod out of the rack and loads it: proof that the task can be done.
    @Test func onePodScriptLoadsAPod() throws {
        var play = Playtest(devices: 2)
        var pictures: [String] = []
        play.play(try script("one-pod.json")) { pictures.append($0.name) }
        #expect(play.site.task.loaded == 1)
        #expect(pictures == ["start", "in-reach", "over-the-pad", "loaded-toast", "on-the-pad"])
        #expect(play.toasts == ["Gripped", "Loaded 1 / 3"])
        #expect(play.events.contains(.podLeftRack(pod: 0)))
        #expect(play.summary.hasPrefix("played 26.6 s · pods loaded 1 / 3 · limits hit: none"))
        #expect(abs((play.log.last?["time"] as? Double ?? 0) - play.time) < Playtest.logInterval + 1e-9)
        #expect(play.log.count == Int((play.time / Playtest.logInterval).rounded(.down)) + 1)
    }

    /// All three: the ground pod over the rock, then both rack pods; the lander lifts off and the clock stops.
    @Test func threePodScriptLiftsOff() throws {
        var play = Playtest(devices: 2)
        var finish: [Double] = []
        play.play(try script("three-pods.json")) { if $0.name.hasPrefix("finish") { finish.append($0.site.task.landerHeight) } }
        #expect(play.site.task.loaded == 3 && play.site.task.finished)
        #expect(play.toasts == ["Gripped", "Loaded 1 / 3", "Gripped", "Loaded 2 / 3", "Gripped", "Loaded 3 / 3"])
        #expect(play.events.filter { if case .podLeftRack = $0 { return true }; return false }.count == 2)
        #expect(finish.count == 2 && finish[0] < 0.5 && finish[1] > finish[0] + 1) // waits, loads, then rises
        #expect(play.summary.contains("3 pods in 1:42"))
    }

    /// The mistakes a newcomer makes at a pod on the ground, each answered.
    @Test func mistakesScriptIsAnsweredEachTime() throws {
        var play = Playtest(devices: 2)
        var shots: [String: Site] = [:]
        play.play(try script("mistakes.json")) { shots[$0.name] = $0.site }
        #expect(play.toasts == ["Nothing in reach", "Gripped", "Dropped beside the pad"])
        #expect(shots["pod-in-the-way"]?.limitWord(.arm) == "Pod in the way")
        #expect(shots["full-reach"]?.limitWord(.arm) == "Full reach")
        #expect(shots["stopped"]?.machine.state.stopped == true && shots["stopped"]?.task.holding == true)
        #expect(shots["home-carrying"]?.task.holding == true && shots["home-carrying"]?.machine.homing == nil)
        #expect(play.site.task.loaded == 0 && play.site.task.pods[2].state == .ground && !play.site.task.holding)
    }

    /// The mistakes at the rack: grip with the grapple pointing down (the hint says to tilt it level), lift before the
    /// pod is out ("Rack in the way"); then done right.
    @Test func rackScriptIsAnsweredEachTime() throws {
        var play = Playtest(devices: 2)
        var shots: [String: Site] = [:]
        play.play(try script("rack.json")) { shots[$0.name] = $0.site }
        #expect(shots["not-level"]?.hint(grip: "g", release: "r") == "Tilt the grapple level to reach into the rack")
        #expect(shots["in-reach"]?.hint(grip: "g", release: "r") == "In reach: press Grip (g)")
        #expect(shots["lift-too-soon"]?.limitWord(.arm) == "Rack in the way" && shots["lift-too-soon"]?.task.heldInSlot == true)
        #expect(shots["lift-too-soon"]?.hint(grip: "g", release: "r") == "Pull it straight out")
        #expect(shots["out"]?.task.heldInSlot == false && shots["out"]?.task.holding == true)
        #expect(play.toasts == ["Nothing in reach", "Gripped", "Loaded 1 / 3"])
    }

    /// The side tilt lines the grapple up with a slot the cab is 20° off: the pod comes out and is loaded.
    @Test func sideTiltScriptTakesARackPodOffSquare() throws {
        var play = Playtest(devices: 2)
        var shots: [String: Site] = [:]
        play.play(try script("side-tilt.json")) { shots[$0.name] = $0.site }
        let lined = try #require(shots["lined-up"])
        #expect(lined.machine.state.swing > 0.3 && lined.machine.state.side > 0.3)          // cab ~20° left, grapple ~20° right
        #expect(CargoTask.angle(lined.machine.pose.axis, Rack.out * -1) < 5 * Double.pi / 180)
        #expect(lined.podInReach == 0)
        #expect(play.toasts == ["Gripped", "Loaded 1 / 3"] && play.site.task.loaded == 1)
    }

    /// Deterministic: the same script gives the same log.
    @Test func sameScriptSameRun() throws {
        var a = Playtest(devices: 2), b = Playtest(devices: 2)
        let s = try script("one-pod.json")
        a.play(s); b.play(s)
        #expect(a.logJSON == b.logJSON)
        var c = Playtest(devices: 2), d = Playtest(devices: 2)
        let t = try script("side-tilt.json")
        c.play(t); d.play(t)
        #expect(c.logJSON == d.logJSON && c.events == d.events)
    }

    /// Keys take the keyboard's path and ramp; a held cap is never cut by the 250 ms rule.
    @Test func keysRampAndCapsHold() throws {
        var keys = Playtest(devices: 0)
        keys.play(try PlayScript.parse(Data(#"[{"for": 0.15, "keys": ["drive.forward"]}]"#.utf8)))
        #expect(abs(keys.site.machine.state.z + 2.5 * 0.15 * 0.15 / 2) < 0.005)    // the tracks' inertia (2.5 m/s²) is the slower ramp here
        var cap = Playtest(devices: 2)
        cap.play(try PlayScript.parse(Data(#"[{"for": 2, "drive": {"y": 1}}]"#.utf8)))
        #expect(abs(cap.site.machine.state.z + (4 - 0.8)) < 0.03)                   // 2 m/s for 2 s with its ramp, never cut
        var dead = Playtest(devices: 2)
        dead.play(try PlayScript.parse(Data(#"[{"for": 1, "arm": {"y": 0.1, "rz": 0.15}}]"#.utf8)))
        #expect(dead.site.machine.state == Site().machine.state)                    // inside the dead zones
    }

    @Test func commandsAndView() throws {
        var play = Playtest(devices: 1)
        play.play(try PlayScript.parse(Data(#"{"devices": 1, "steps": [{"for": 1, "commands": ["grip", "view"], "keys": ["drive.left"]}, {"for": 0.5, "commands": ["stop"], "keys": ["drive.left"]}]}"#.utf8)))
        #expect(play.rig.mode == .cab && play.site.machine.state.opening == 0 && play.site.machine.state.stopped)
        // Stopped: Grip and Release do nothing until Home, so both are reported; the screen's mode says so.
        #expect(play.log.last?["mode"] as? String == "empty" && (play.log.last?["unavailable"] as? [String]) == ["grip", "release"])
        #expect(play.log.last?["screen"] as? String == "stopped" && (play.log.last?["contexts"] as? [String]) == ["stopped"])
        let blocks = try #require(play.log.last?["blocks"] as? [String: String])
        #expect(blocks.keys.sorted() == DeviceBlocks.kinds.sorted())
        #expect(blocks[DeviceBlocks.target] == #"{"icon":"excavator.stop","kind":"excavator.target","line":"Press Home","t":"show","title":"Machine stopped","tone":"alert"}"#)
    }

    @Test func badScriptsAreRefusedNamingTheStep() {
        #expect(refused("[]") == "the script has no steps")
        #expect(refused(#"[{"for": 1}, {"for": 1, "keys": ["arm.sideways"]}]"#)?.hasPrefix("step 2: unknown key \"arm.sideways\"") == true)
        #expect(refused(#"[{"for": 1, "arm": {"y": 1.5}}]"#) == "step 1: arm.y must be a number from -1 to 1")
        #expect(refused(#"[{"for": 1, "arm": {"w": 1}}]"#)?.hasPrefix("step 1: \"arm\" has an unknown axis") == true)
        #expect(refused(#"[{"for": "x"}]"#)?.hasPrefix("step 1: \"for\"") == true)
        #expect(refused(#"[{"for": 1, "commands": ["travel"]}]"#)?.hasPrefix("step 1: unknown command \"travel\"") == true)
        #expect(refused(#"[{"for": 1, "hold": 1}]"#) == "step 1: unknown field \"hold\"")
        #expect(refused(#"{"devices": 1, "steps": [{"for": 1, "drive": {"y": 1}}]}"#)?.hasPrefix("step 1: \"drive\" needs a device") == true)
        #expect(refused(#"[{"for": 1, "snapshot": "../x"}]"#)?.hasPrefix("step 1: \"snapshot\"") == true)
        #expect(refused("nope") == "the script is not JSON")
    }
}
