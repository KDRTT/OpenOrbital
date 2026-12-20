import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// The settings of an app's axis table (docs/DESIGN-motion-stream.md, section 7): which apps and axes, storing, reset, effect
/// on a running stream, read-only mode.
@MainActor
struct StreamAxesSettingsTests {
    typealias S = StreamStage
    static let kind = DeviceKind.spaceMouseEnterprise, right = [350, 0, 0, 0, 0, 0]

    /// A stage whose store and hub share one set of settings; the robot asks for two axes, the plotter for all six.
    static func stage() -> (stage: S, store: SettingsStore) {
        let stage = S([S.recipe(S.robot, module: "robotarm", axes: ["x", "rz"]), S.recipe(S.other, module: "plotter")])
        return (stage, SettingsStore(defaults: stage.defaults, registry: stage.registry, linked: false, strings: Strings(systemLanguages: ["en"])))
    }

    @Test func onlyAppsWhoseRecipeAsksForMovementAppearWithTheirAxes() {
        let (_, store) = Self.stage()
        let apps = store.streamAxisApps
        #expect(Set(apps.map(\.app)) == [S.robot, S.other])
        #expect(apps.first { $0.app == S.robot }?.axes == [.x, .rz])
        #expect(apps.first { $0.app == S.other }?.axes == StreamAxis.allCases)
        // A recipe without motion (version 1) has none, and an app without a recipe is not listed.
        let plain = S([S.recipe(S.robot, module: "robotarm", version: 1)])
        let plainStore = SettingsStore(defaults: plain.defaults, registry: plain.registry, linked: false, strings: Strings(systemLanguages: ["en"]))
        #expect(plainStore.streamAxisApps.isEmpty)
        #expect(!store.streamAxisApps.contains { $0.app == "com.example.nothing" })
    }

    @Test func aTableIsStoredPerAppAndDeviceAndResetRemovesIt() {
        let (stage, store) = Self.stage()
        #expect(store.streamAxes(app: S.robot, of: Self.kind) == .defaults)
        var table = StreamAxes.defaults
        table.settings[.x] = StreamAxisSetting(source: .y, invert: true, speed: 2)
        store.setStreamAxes(table, app: S.robot, of: Self.kind)
        #expect(store.streamAxes(app: S.robot, of: Self.kind) == table)
        #expect(StreamAxes.load(from: stage.defaults, kind: Self.kind, app: S.robot) == table)
        #expect(store.streamAxes(app: S.other, of: Self.kind) == .defaults)                     // another app
        #expect(store.streamAxes(app: S.robot, of: .cadMouseProWireless) == .defaults)                  // another device
        store.setStreamAxes(.defaults, app: S.robot, of: Self.kind)                             // Restore Defaults
        #expect(store.streamAxes(app: S.robot, of: Self.kind) == .defaults)
        #expect(stage.defaults.object(forKey: "device.\(Self.kind.settingsKey).app.\(S.robot).streamAxes") == nil)
    }

    @Test func aChangeIsInARunningStreamAtOnce() {
        let (stage, store) = Self.stage()
        stage.front(S.robot, pid: 7)
        let pipe = stage.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"])).pipe
        _ = pipe.take()
        stage.cap(Self.right); stage.wait(0.1)
        #expect(pipe.take().contains { $0.contains(#""v":[1]"#) })
        var table = StreamAxes.defaults
        table.settings[.x] = StreamAxisSetting(source: .x, invert: true, speed: 1)
        store.setStreamAxes(table, app: S.robot, of: Self.kind)
        stage.hub.refresh()                                                                     // what the settings notice does
        _ = pipe.take()
        stage.cap(Self.right); stage.wait(0.1)
        #expect(pipe.take().contains { $0.contains(#""v":[-1]"#) })
        store.setStreamAxes(.defaults, app: S.robot, of: Self.kind)
        stage.hub.refresh(); _ = pipe.take()
        stage.cap(Self.right); stage.wait(0.1)
        #expect(pipe.take().contains { $0.contains(#""v":[1]"#) })
    }

    @Test func readOnlySettingsStoreNothing() {
        let (stage, store) = Self.stage()
        stage.defaults.set(SettingsFormat.current + 1, forKey: AppSettings.formatVersionKey)
        #expect(store.isReadOnly)
        var table = StreamAxes.defaults
        table.settings[.x] = StreamAxisSetting(source: .z, invert: true, speed: 3)
        store.setStreamAxes(table, app: S.robot, of: Self.kind)
        #expect(store.streamAxes(app: S.robot, of: Self.kind) == .defaults)
    }

    @Test func anAppWithoutARecipeHasNoTableToSet() {
        let (stage, store) = Self.stage()
        var table = StreamAxes.defaults
        table.settings[.x] = StreamAxisSetting(source: .z)
        store.setStreamAxes(table, app: "com.example.nothing", of: Self.kind)
        #expect(stage.defaults.object(forKey: "device.\(Self.kind.settingsKey).app.com.example.nothing.streamAxes") == nil)
    }

    @Test func theAxisNamesAreSolidCraftsWords() {
        #expect(StreamAxis.allCases.map(\.label) == CapAxis.allCases.map(\.label))
    }
}
