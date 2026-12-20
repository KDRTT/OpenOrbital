import Testing
import Foundation
@testable import OpenOrbitalKit

struct CapBridgeMapperTests {
    @Test func restAndTheFirstReportSendNothing() {
        var mapper = CapBridgeMapper()
        #expect(mapper.lines(x: 300, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0).isEmpty)   // no time step yet
        #expect(mapper.lines(x: 10, y: -15, z: 5, pitch: 0, roll: 0, yaw: 19, now: 0.01).isEmpty)   // inside the dead zone
    }

    @Test func slidingPansInPanModeAndGoesBackToOrbit() {
        var mapper = CapBridgeMapper()
        _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
        let lines = mapper.lines(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0.01)
        #expect(lines.first == #"{"t":"mode","mode":"pan","on":true}"#)
        #expect(lines.last == #"{"t":"mode","mode":"pan","on":false}"#)
        #expect(lines[1] == #"{"t":"axis","x":4.800,"y":0.000}"#)   // full deflection: 480 pt/s × 10 ms, as SolidCraft pans
    }

    @Test func twistAndTiltOrbitAndPushingAwayZoomsOut() {
        var mapper = CapBridgeMapper()
        _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
        // Twist counter-clockwise (yaw −), tilt towards you (pitch +), push away (y −): the model follows the cap.
        let lines = mapper.lines(x: 0, y: -350, z: 0, pitch: 350, roll: 0, yaw: -350, now: 0.01)
        #expect(lines == [#"{"t":"axis","x":2.500,"y":2.500}"#, #"{"t":"zoom","d":-0.1875}"#])
    }

    /// SolidCraft 0.60+ turns `axis`, `zoom` and `roll` back into a cap reading (its `drag_travel`, docs/3d-mouse.md
    /// "Device apps"): tx = pan x, ty = zoom, tz = pan y, rx = orbit y, ry = −roll, rz = −orbit x. That reading then
    /// goes through SolidCraft's own 3D mouse settings, as a cap it reads itself. So the default axes are right for
    /// SolidCraft when every cap axis comes back with its own sign: the view moves as SolidCraft's own SpaceMouse
    /// support moves it, and SolidCraft's Motion model and Invert settings decide the rest. Found 2026-12-12: tilt
    /// looked reversed because SolidCraft's Motion model was set to Target camera, which reverses every axis.
    @Test func eachCapAxisReachesSolidCraftWithItsOwnSign() {
        func travel(_ lines: [String]) -> [Double] {
            var t = [Double](repeating: 0, count: 6), panning = false
            for line in lines {
                let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
                let n = { (k: String) in (o[k] as? NSNumber)?.doubleValue ?? 0 }
                switch o["t"] as? String {
                case "mode": panning = (o["on"] as? Bool) == true
                case "axis": if panning { t[0] += n("x"); t[2] += n("y") } else { t[3] += n("y"); t[5] -= n("x") }
                case "zoom": t[1] += n("d")
                case "roll": t[4] -= n("d")
                default: break
                }
            }
            return t
        }
        for axis in 0..<6 {
            for sign in [1, -1] {
                var mapper = CapBridgeMapper()
                var report = [0, 0, 0, 0, 0, 0]
                report[axis] = 300 * sign
                _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
                let t = travel(mapper.lines(x: report[0], y: report[1], z: report[2], pitch: report[3], roll: report[4],
                                            yaw: report[5], now: 0.01))
                for other in 0..<6 {
                    if other == axis { #expect(t[other].sign == (sign > 0 ? .plus : .minus) && t[other] != 0, "axis \(axis)") }
                    else { #expect(t[other] == 0, "axis \(axis) leaks into \(other)") }
                }
            }
        }
    }

    @Test func theRotationLockKeepsPanAndZoom() {
        var mapper = CapBridgeMapper()
        mapper.rotationLocked = true
        _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
        let lines = mapper.lines(x: 350, y: -350, z: 0, pitch: 350, roll: 0, yaw: 350, now: 0.01)
        #expect(!lines.contains { $0.contains(#""t":"axis","x":0.000"#) })
        #expect(lines.count == 4)   // pan (mode on, axis, mode off) and zoom; no orbit
        #expect(lines.last == #"{"t":"zoom","d":-0.1875}"#)
    }

    @Test func deflectionIsLinearPastTheDeadZone() {
        var mapper = CapBridgeMapper()
        #expect(abs(mapper.normalized(185) - 0.5) < 0.001)   // linear past the dead zone, as SolidCraft reads the cap
        #expect(mapper.normalized(-350) == -1)
    }

    @Test func theAxisSettingsChooseSourceDirectionAndSpeed() {
        var mapper = CapBridgeMapper()
        mapper.axes.settings[.zoom] = BridgeAxisSetting(source: .z, invert: false, speed: 2)
        let report = [0, 350, 350, 0, 0, 0]   // y and z at full deflection
        #expect(mapper.amount(.zoom, report: report) == 2)          // z drives zoom now, twice as fast
        mapper.axes.settings[.zoom]?.invert = true
        #expect(mapper.amount(.zoom, report: report) == -2)
        #expect(BridgeAxes.defaults.setting(for: .orbitX).source == .yaw)
    }

    @Test func axisSettingsAreStoredPerDevice() {
        let name = "test.bridge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        var axes = BridgeAxes.defaults
        axes.settings[.panY] = BridgeAxisSetting(source: .y, invert: true, speed: 1.5)
        axes.save(to: defaults)
        #expect(defaults.data(forKey: "device.spaceMouseEnterprise.bridgeAxes") != nil)
        #expect(BridgeAxes.load(from: defaults) == axes)
    }

    @Test func axisSettingsAreStoredPerAppAndFallBackToTheDevice() {
        let name = "test.bridge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let app = BridgeAxes.solidCraft
        #expect(BridgeAxes.load(from: defaults, app: app) == .defaults)
        var device = BridgeAxes.defaults
        device.settings[.zoom] = BridgeAxisSetting(source: .y, invert: true)
        device.save(to: defaults)                                         // saved before tables were per app
        #expect(BridgeAxes.load(from: defaults, app: app) == device)     // the app starts from it
        var own = BridgeAxes.defaults
        own.settings[.orbitX] = BridgeAxisSetting(source: .yaw)
        own.save(to: defaults, app: app)
        #expect(defaults.data(forKey: "device.spaceMouseEnterprise.app.io.tangencylabs.solidcraft.bridgeAxes") != nil)
        #expect(BridgeAxes.load(from: defaults, app: app) == own)
        #expect(BridgeAxes.load(from: defaults, app: "com.example.other") == device)
        #expect(BridgeAxes.load(from: defaults) == device)                // the device's own table is untouched
    }

    @Test func viewKeysAskForStandardViews() {
        #expect(CapBridgeMapper.view(for: .topBottom) == "top")
        #expect(CapBridgeMapper.view(for: .topBottom, long: true) == "bottom")   // a long press: the opposite view
        #expect(CapBridgeMapper.view(for: .frontBack, long: true) == "back")
        #expect(CapBridgeMapper.hasLongPress(.rightLeft) && !CapBridgeMapper.hasLongPress(.fit))
        #expect(CapBridgeMapper.view(for: .fit) == "fit")
        #expect(CapBridgeMapper.view(for: .esc) == nil)
        #expect(CapBridgeMapper.viewLine("iso") == #"{"t":"view","name":"iso"}"#)
    }

    @Test func helloNamesTheDeviceSoSolidCraftLeavesIt() throws {
        let json = try JSONSerialization.jsonObject(with: Data(NavBridgeServer.hello.utf8)) as? [String: String]
        #expect(json?["t"] == "hello")
        #expect(json?["device"] == "SpaceMouse Enterprise")
    }
}

struct MacLockedScreenTests {
    @Test func theLockedScreenShowsNothingElse() {
        var state = ScreenState()
        state.macLocked = true
        let locked = ScreenRenderer.render(state.onClaudeScreen())
        state.note = "Some chat title"
        state.claudeInFront = true
        #expect(ScreenRenderer.render(state.onClaudeScreen()) == locked)   // chat titles, notes and media never show on a locked Mac
        state.macLocked = false
        #expect(ScreenRenderer.render(state.onClaudeScreen()) != locked)
    }
}
