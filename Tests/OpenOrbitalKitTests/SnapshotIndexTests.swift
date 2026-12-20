import Testing
import AppKit
import SwiftUI
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Stage C, step 11 (docs/history/DESIGN-languages.md, section 6): the snapshot commands record which text keys a screen shows. The
/// recording, the index file, the choice of language and the status values, without running the app.
@MainActor
struct SnapshotIndexTests {
    static func table(_ texts: [String: String] = [:]) -> LanguageTable { LanguageTable(id: "lang.nl.core", language: "nl", languageName: "Nederlands", texts: texts) }

    // MARK: Recording

    @Test func everyLookupIsNotedWhileRecordingAndNoneElse() {
        let strings = Strings(systemLanguages: ["en"])
        Strings.$override.withValue(strings) {
            _ = tr("test.a.before", "Before")
            #expect(strings.stopRecordingKeys().isEmpty, "nothing is noted before the start")
            strings.startRecordingKeys()
            _ = tr("test.a.text", "Text")
            _ = trPlural("test.a.plural", count: 2, one: "{count} text", other: "{count} texts")
            _ = strings.translation("recipe:openorbital.claude:name")
            _ = StageBText.pieces("review.diff.textCount")
            #expect(strings.stopRecordingKeys() == ["test.a.text", "test.a.plural", "recipe:openorbital.claude:name", "review.diff.textCount"])
            _ = tr("test.a.after", "After")
            strings.startRecordingKeys()
            #expect(strings.stopRecordingKeys().isEmpty, "every picture starts empty")
        }
    }

    /// Recording changes no text and tells no listener (a screen must not redraw because it is recorded).
    @Test func recordingChangesNothingElse() {
        let strings = Strings(systemLanguages: ["nl"])
        strings.install(Self.table(["test.a.text": "Tekst"]))
        let revision = strings.revision
        strings.startRecordingKeys()
        #expect(strings.text("test.a.text", english: "Text") == "Tekst" && strings.text("test.b", english: "B") == "B")
        #expect(strings.stopRecordingKeys() == ["test.a.text", "test.b"] && strings.revision == revision)
    }

    private struct Sample: View {
        var open: Bool
        var body: some View {
            VStack {
                Text(tr("test.view.title", "Title"))
                if open { Text(tr("test.view.open", "Open")) }
            }
        }
    }

    /// A hosted view, drawn as the snapshot command draws it: the keys of what it shows, not of what it leaves out.
    @Test func aDrawnViewGivesTheKeysItShows() throws {
        let strings = Strings(systemLanguages: ["en"])
        func keys(open: Bool) throws -> Set<String> {
            try Strings.$override.withValue(strings) {
                strings.startRecordingKeys()
                let hosting = NSHostingView(rootView: Sample(open: open).frame(width: 200, height: 80))
                hosting.frame = NSRect(x: 0, y: 0, width: 200, height: 80)
                hosting.layoutSubtreeIfNeeded()
                let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                return strings.stopRecordingKeys()
            }
        }
        #expect(try keys(open: false) == ["test.view.title"])
        #expect(try keys(open: true) == ["test.view.title", "test.view.open"])
    }

    /// The device's sample states together show every text the renderer has.
    @Test func theScreenSamplesShowEveryTextOfTheRenderer() throws {
        let strings = Strings(systemLanguages: ["en"])
        var seen = Set<String>()
        Strings.$override.withValue(strings) {
            for (_, state) in ScreenSamples.all {
                strings.startRecordingKeys()
                _ = ScreenPicture.bitmap(state: state)
                seen.formUnion(strings.stopRecordingKeys())
            }
        }
        let source = try String(contentsOf: Shipped.root.appendingPathComponent("Sources/OpenOrbitalKit/ScreenRenderer.swift"), encoding: .utf8)
        let calls = try NSRegularExpression(pattern: #"\btr\("([^"]+)""#)
        let keys = Set(calls.matches(in: source, range: NSRange(source.startIndex..., in: source)).map { String(source[Range($0.range(at: 1), in: source)!]) })
        #expect(keys.count > 30 && keys.subtracting(seen).isEmpty, "no sample shows \(keys.subtracting(seen).sorted())")
        #expect(Set(ScreenSamples.all.map(\.name)).count == ScreenSamples.all.count)
    }

    // MARK: The index

    @Test func theIndexGathersPicturesAndTurnsThemRound() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-index-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func record(_ name: String, _ keys: Set<String>) throws {
            try SnapshotIndex.record(.init(language: "en", arguments: ["enterprise", "Cap"], environment: ["SNAP_SAMPLE": "1", "HOME": "/Users/someone"],
                                           keys: keys), of: folder.appendingPathComponent(name))
        }
        func read() throws -> SnapshotIndex {
            try JSONDecoder().decode(SnapshotIndex.self, from: Data(contentsOf: folder.appendingPathComponent(SnapshotIndex.fileName)))
        }
        try record("b.png", ["menu.quit", "settings.tabs.cap"])
        try record("a.png", ["settings.tabs.cap"])
        var index = try read()
        #expect(index.keys == ["menu.quit": ["b.png"], "settings.tabs.cap": ["a.png", "b.png"]])
        #expect(index.pictures["b.png"]?.keys == ["menu.quit", "settings.tabs.cap"])
        #expect(index.pictures["a.png"]?.environment == ["SNAP_SAMPLE": "1"], "only the command's own variables, nothing of the user")
        #expect(index.missing(from: ["menu.quit", "common.no", "a.b"]) == ["a.b", "common.no"])
        // The same picture again takes the place of the old one: a key it no longer shows goes.
        try record("b.png", ["settings.tabs.cap"])
        index = try read()
        #expect(index.keys == ["settings.tabs.cap": ["a.png", "b.png"]])
        // A damaged index is reported, never silently replaced.
        try Data("{".utf8).write(to: folder.appendingPathComponent(SnapshotIndex.fileName))
        #expect(throws: (any Error).self) { try record("c.png", []) }
    }

    // MARK: Language and status

    @Test func thePicturesDoNotFollowTheMacsLanguage() throws {
        let strings = Strings(systemLanguages: ["nl"])
        strings.install(Self.table(["menu.quit": "Stop"]))
        #expect(strings.language == "nl")
        #expect(try SnapshotLanguage.choose(nil, in: strings, english: nil) == "en" && strings.language == "en")
        #expect(try SnapshotLanguage.choose("nl", in: strings, english: nil) == "nl" && strings.text("menu.quit", english: "Quit") == "Stop")
        #expect(throws: SnapshotLanguage.Problem.notInstalled("fr")) { try SnapshotLanguage.choose("fr", in: strings, english: nil) }
    }

    @Test func thePseudoLanguageShowsTheKeys() throws {
        let strings = Strings(systemLanguages: ["en"])
        let english: [String: LanguageRecipe.Entry] = ["menu.quit": .text("Quit"), "settings.iconPicker.count": .plural([.one: "{count} icon", .other: "{count} icons"])]
        #expect(throws: SnapshotLanguage.Problem.noEnglishTable) { try SnapshotLanguage.choose("keys", in: strings, english: nil) }
        _ = try SnapshotLanguage.choose("keys", in: strings, english: english)
        #expect(strings.text("menu.quit", english: "Quit") == "menu.quit")
        for count in [1, 2] { #expect(strings.plural("settings.iconPicker.count", count: PluralOperands(count), one: "a", other: "b") == "settings.iconPicker.count") }
    }

    @Test func onlyStatusValuesCanBeSet() throws {
        let status = try SnapshotStatus.read(#"{"status.appRunning": false, "status.cadMouseBattery": 12, "status.connectedDevices": ["spaceMouseEnterprise"], "status.transports": {"spaceMouseEnterprise": "USB"}}"#)
        #expect(status.count == 4 && status["status.cadMouseBattery"] as? Int == 12)
        #expect(throws: SnapshotStatus.Problem(key: "general.language")) { try SnapshotStatus.read(#"{"general.language": "nl"}"#) }
        #expect(throws: SnapshotStatus.Problem(key: "status.lastError")) { try SnapshotStatus.read(#"{"status.lastError": null}"#) }
        #expect(throws: SnapshotStatus.Problem(key: "SNAP_STATUS")) { try SnapshotStatus.read("[]") }
    }

    /// The list of screens `scripts/dev/snapshot-all.py` draws: every tab of every device, each picture once, nothing but
    /// the command's own variables and status values.
    @Test func theListOfScreensNamesEveryTab() throws {
        struct Screen: Decodable { var file: String; var arguments: [String]; var environment: [String: String]? }
        struct List: Decodable { var screens: [Screen] }
        let data = try Data(contentsOf: Shipped.root.appendingPathComponent("Languages/snapshots.json"))
        let screens = try JSONDecoder().decode(List.self, from: data).screens
        #expect(Set(screens.map(\.file)).count == screens.count)
        for screen in screens {
            #expect(screen.file.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil, "\(screen.file)")
            #expect(screen.environment?.keys.allSatisfy { $0.hasPrefix("SNAP_") } ?? true, "\(screen.file)")
        }
        let drawn = Set(screens.map { $0.arguments.prefix(2).joined(separator: " ") })
        let tabs = [("enterprise", BuiltInDevices.enterprise), ("cadMouse", BuiltInDevices.cadMouse), ("wireless", BuiltInDevices.wireless)]
            .flatMap { name, recipe in DevicePage(recipe: recipe).tabs.map { name + " " + $0.rawValue } }
        #expect(Set(tabs).subtracting(drawn).isEmpty, "\(Set(tabs).subtracting(drawn).sorted())")
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        for case let screen as [String: Any] in object?["screens"] as? [Any] ?? [] {
            guard let status = screen["status"] else { continue }
            _ = try SnapshotStatus.read(String(decoding: JSONSerialization.data(withJSONObject: status), as: UTF8.self))
        }
    }

    /// The sandbox the pictures are made in (its own tests: scripts/dev/tests/test_snapshot_all.py).
    @Test func thePicturesSandboxRefusesDevicesProgramsAndTheUsersSettings() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [Shipped.root.appendingPathComponent("scripts/dev/tests/test_snapshot_all.py").path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
