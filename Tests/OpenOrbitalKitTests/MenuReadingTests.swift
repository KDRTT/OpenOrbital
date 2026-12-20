import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// `read_app_menus` (docs/history/DESIGN-mcp.md 3.6): what is left of a menu bar is decided by structure and shortcuts, never by
/// English titles; consent is per app and per request; the assistant gets exactly the list the user saw. Accessibility is
/// faked: these menu bars are written here, in German, Japanese and English.
struct MenuFilterTests {
    // AX modifier bits.
    static let shift = 1, option = 2, control = 4, noCommand = 8

    /// A Keynote-like menu bar in German, with every part that must be left out.
    static let bar: [MenuNode] = [
        MenuNode("Apple", children: [MenuNode("Über diesen Mac"), MenuNode("Systemeinstellungen …", char: ",")]),
        MenuNode("Keynote", children: [
            MenuNode("Einstellungen …", char: ","),
            MenuNode("Dienste", children: [MenuNode("Notiz erstellen", char: "y", modifiers: shift)]),     // Services, with a shortcut
            MenuNode("Keynote ausblenden", char: "H"),
            MenuNode("Keynote beenden", char: "Q"),
        ]),
        MenuNode("Ablage", children: [
            MenuNode("Neu", char: "N"),
            MenuNode("Zuletzt benutzte Dokumente öffnen", children: [MenuNode("Bericht 2026.key"), MenuNode("Geheim.key"), MenuNode("Menü löschen")]),
            MenuNode("„Bericht 2026“ schließen", char: "W"),
            MenuNode("Exportieren", children: [MenuNode("PDF …", char: "p", modifiers: option | shift)]),
        ]),
        MenuNode("Folie", children: [
            MenuNode("Neue Folie", char: "N", modifiers: shift),
            MenuNode("Folie überspringen"),
            MenuNode("Nach links", key: 123, modifiers: option),
        ]),
        MenuNode("Verlauf", children: [                                                                    // history: titles of the user
            MenuNode("Alle anzeigen", char: "Y"),
            MenuNode("Meine Bank", char: "1", modifiers: option), MenuNode("Mein Arzt", char: "2", modifiers: option),
            MenuNode("Mein Club", char: "3", modifiers: option),
            MenuNode("Gestern besucht"),
        ]),
        MenuNode("Fenster", children: [MenuNode("Im Dock ablegen", char: "M"), MenuNode("Bericht 2026.key"), MenuNode("Geheim.key", char: "1", modifiers: control)]),
        MenuNode("Hilfe", children: [MenuNode("", search: true), MenuNode("Keynote-Hilfe", char: "?")]),
    ]

    @Test func onlyItemsWithAShortcutRemainAndEveryPrivatePartIsLeftOutByStructure() {
        let list = MenuFilter.filter(Self.bar)
        let all = list.menus.flatMap(\.items)
        #expect(list.menus.map(\.title) == ["Keynote", "Ablage", "Folie", "Verlauf"])
        #expect(all.map { ($0.path + [$0.title]).joined(separator: " › ") } == [
            "Keynote › Einstellungen …", "Keynote › Keynote ausblenden", "Keynote › Keynote beenden",
            "Ablage › Neu", "Ablage › … schließen", "Ablage › Exportieren › PDF …",
            "Folie › Neue Folie", "Folie › Nach links", "Verlauf › Alle anzeigen",
        ])
        #expect(all.map(\.shortcut) == ["cmd+,", "cmd+h", "cmd+q", "cmd+n", "cmd+w", "opt+shift+cmd+p", "shift+cmd+n", "opt+cmd+left", "cmd+y"])
        // Nothing of the documents, the history, the windows or Services.
        let text = all.map { ($0.path + [$0.title]).joined() }.joined()
        for secret in ["Bericht", "Geheim", "Bank", "Arzt", "Club", "Gestern", "Notiz", "Über", "Hilfe", "Fenster", "Dock"] {
            #expect(!text.contains(secret), "\(secret)")
        }
        #expect(list.skipped == ["appleMenu", "helpMenu", "windowMenu", "appSubmenus", "numberedList", "withoutShortcut"])
        #expect(list.count == 9)
    }

    @Test func theWindowAndHelpMenusAreFoundWithoutTheirTitlesInAnyLanguage() {
        // Japanese titles, Help not last; Window found by the menu before Help's search field, and by ⌘M.
        let bar = [
            MenuNode("Apple"), MenuNode("アプリ", children: [MenuNode("終了", char: "Q")]),
            MenuNode("ウインドウ", children: [MenuNode("しまう", char: "M"), MenuNode("書類A")]),
            MenuNode("その他", children: [MenuNode("書類B", char: "B")]),
            MenuNode("ヘルプ", children: [MenuNode("", search: true)]),
            MenuNode("拡張", children: [MenuNode("実行", char: "R")]),
        ]
        let list = MenuFilter.filter(bar)
        // "その他" sits before the search field: left out as the Window menu; the last menu is always left out.
        #expect(list.menus.map(\.title) == ["アプリ"])
        #expect(list.skipped.contains("windowMenu") && list.skipped.contains("helpMenu"))
    }

    @Test func shortcutsBecomeTheStoredFormAndOtherKeysStayOneCharacter() {
        #expect(MenuFilter.shortcut(MenuNode("x", char: "Ö", modifiers: Self.control | Self.noCommand))! == (nil, "ctrl+ö"))
        #expect(MenuFilter.shortcut(MenuNode("x", char: "+", modifiers: 0))! == ("cmd++", nil))
        #expect(MenuFilter.shortcut(MenuNode("x", key: 36, modifiers: Self.shift))! == ("shift+cmd+return", nil))
        #expect(MenuFilter.shortcut(MenuNode("x", char: "ab")) == nil)                         // never text
        #expect(MenuFilter.shortcut(MenuNode("x", char: "\u{202E}")) == nil)
        #expect(MenuFilter.shortcut(MenuNode("x")) == nil)
    }

    @Test func titlesLoseWhatIsQuotedAndAtMost500ItemsGo() {
        #expect(MenuFilter.shown("Close “Report.key”") == "Close …")
        #expect(MenuFilter.shown("Fermer « Rapport »") == "Fermer …")
        #expect(MenuFilter.shown("「報告」を閉じる") == "…を閉じる")
        #expect(MenuFilter.shown("Don't Save") == "Don't Save" && MenuFilter.shown("Don’t Save") == "Don’t Save")
        let many = [MenuNode("Apple"), MenuNode("App", children: (0..<600).map { MenuNode("Item \($0)", char: "k") }), MenuNode("Help")]
        let list = MenuFilter.filter(many)
        #expect(list.count == MenuFilter.maxItems && list.skipped.contains("tooMany"))
        // Every text the assistant gets is wrapped as data.
        let answer = MenuFilter.answer(list, app: "com.example.app", name: "App\u{202E}")
        #expect(answer["name"] == ["untrusted": "App", "altered": true] && answer["items"] == 500)
        #expect(answer["menus"]?.arrayValue?.first?["items"]?.arrayValue?.first == ["title": ["untrusted": "Item 0"], "path": [["untrusted": "App"]], "shortcut": "cmd+k"])
    }

    /// The reader only reads: no action, no attribute set, no event.
    @Test func theReaderReadsAndNeverActs() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenOrbitalKit/MenuReader.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        for word in ["PerformAction", "SetAttributeValue", "kAXPress", "AXShowMenu", "CGEvent", "NSWorkspace.shared.open", "activate("] {
            #expect(!text.contains(word), "\(word)")
        }
        #expect(text.contains("DispatchQueue.global"))
        // Every message goes through the one place that checks the deadline and sets that element's time-out.
        #expect(text.components(separatedBy: "AXUIElementCopyAttributeValue(").count == 2)
        #expect(text.contains("guard Date() < deadline else { return nil }\n        AXUIElementSetMessagingTimeout(element, messageTimeout)"))
    }
}

struct MenuDeskTests {
    static func desk(_ clock: Shared<Double>) -> MenuDesk {
        let counter = Shared<UInt64>(0)
        let desk = MenuDesk(clock: { clock.value }, random: { counter.change { $0 += 1 }; return counter.value })
        desk.open()
        return desk
    }

    static func code(_ result: Result<JSONValue, BridgeError>) -> String? { if case .failure(let error) = result { error.code } else { nil } }
    static func value(_ result: Result<JSONValue, BridgeError>) -> JSONValue? { if case .success(let value) = result { value } else { nil } }
    static let keynote = "com.apple.iWork.Keynote"

    @Test func eachRequestIsAskedAndOnlyTheListTheUserSawIsSent() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock)
        #expect(Self.code(await desk.poll(["app": .string(Self.keynote)], client: "claude", running: false, waitMs: 0)) == "appNotRunningTarget")
        let asked = try #require(Self.value(await desk.poll(["app": .string(Self.keynote)], client: "claude\u{202E}", running: true, waitMs: 0)))
        #expect(asked == ["state": "waitingForUser", "requestId": "m-0000000000000001"])
        #expect(desk.waiting?.client == "claude" && desk.waiting?.bundleID == Self.keynote)
        // The same question gets the same request; another app waits its turn.
        #expect(Self.value(await desk.poll(["app": .string(Self.keynote)], client: "claude", running: true, waitMs: 0))?["requestId"] == "m-0000000000000001")
        #expect(Self.code(await desk.poll(["app": "com.example.other"], client: "claude", running: true, waitMs: 0)) == "requestOpen")
        #expect(Self.code(await desk.poll(["app": "com.example.other", "requestId": "m-0000000000000001"], client: "claude", running: true, waitMs: 0)) == "unknownRequest")
        // Review: another assistant asking about the same app does not share this one's answer: the window names one.
        #expect(Self.code(await desk.poll(["app": .string(Self.keynote)], client: "other", running: true, waitMs: 0)) == "requestOpen")
        // A waiting call hears Send at once.
        let call = Task { await desk.poll(["app": .string(Self.keynote), "requestId": "m-0000000000000001"], client: "claude", running: true, waitMs: 25_000) }
        while desk.waiterCount == 0 { await Task.yield() }
        let list = MenuFilter.filter(MenuFilterTests.bar)
        #expect(desk.send("m-0000000000000001", list: list, appName: "Keynote"))
        let sent = try #require(Self.value(await call.value))
        #expect(sent == MenuFilter.answer(list, app: Self.keynote, name: "Keynote") && sent["state"] == "done" && sent["items"] == 9)
        #expect(!desk.send("m-0000000000000001", list: list, appName: "Keynote"))           // once
        // Consent is per request: the next one is asked again.
        #expect(Self.value(await desk.poll(["app": .string(Self.keynote)], client: "claude", running: true, waitMs: 0))?["state"] == "waitingForUser")
        // Ten minutes later the answer is gone.
        clock.value += 600
        #expect(Self.code(await desk.poll(["app": .string(Self.keynote), "requestId": "m-0000000000000001"], client: "claude", running: true, waitMs: 0)) == "requestExpired")
    }

    @Test func aDeclineKeepsThatAppAwayForTenMinutesAndTheSwitchDropsWhatWaits() async throws {
        let clock = Shared<Double>(100), desk = Self.desk(clock)
        let id = try #require(Self.value(await desk.poll(["app": .string(Self.keynote)], client: "claude", running: true, waitMs: 0))?["requestId"]?.stringValue)
        desk.declined(id)
        #expect(Self.code(await desk.poll(["app": .string(Self.keynote), "requestId": .string(id)], client: "claude", running: true, waitMs: 0)) == "declined")
        #expect(Self.code(await desk.poll(["app": .string(Self.keynote)], client: "claude", running: true, waitMs: 0)) == "notAskedAgain")
        // Another app may still be asked.
        let other = try #require(Self.value(await desk.poll(["app": "com.example.other"], client: "claude", running: true, waitMs: 0))?["requestId"]?.stringValue)
        desk.close()
        #expect(desk.waiting == nil)
        #expect(Self.code(await desk.poll(["app": "com.example.other", "requestId": .string(other)], client: "claude", running: true, waitMs: 0)) == "requestExpired")
        #expect(Self.code(await desk.poll(["app": "com.example.third"], client: "claude", running: true, waitMs: 0)) == "assistantsOff")
        desk.open()
        clock.value += 600
        #expect(Self.value(await desk.poll(["app": .string(Self.keynote)], client: "claude", running: true, waitMs: 0))?["state"] == "waitingForUser")
    }
}

@MainActor
struct AssistantMenusModelTests {
    @Test func theUserSeesTheExactListAndSendsItAfterAMoment() async throws {
        let clock = Shared<Double>(100), desk = MenuDeskTests.desk(clock)
        let reads = Shared<[String]>([])
        let model = AssistantMenusModel(desk: desk, reader: { app in reads.change { $0.append(app) }; return .read(MenuFilterTests.bar) },
                                        appName: { $0 == MenuDeskTests.keynote ? "Keynote" : nil }, now: { clock.value })
        await model.load()
        #expect(model.phase == .idle && reads.value.isEmpty)                                    // nothing asked, nothing read
        _ = await desk.poll(["app": .string(MenuDeskTests.keynote)], client: "claude", running: true, waitMs: 0)
        await model.load()
        #expect(reads.value == [MenuDeskTests.keynote] && model.name == "Keynote")
        #expect(model.phase == .ready(MenuFilter.filter(MenuFilterTests.bar)) && !model.canSend)
        model.send()
        #expect(desk.waiting != nil)                                                            // no click counts before the moment
        model.becameKey(); clock.value += 1; model.refresh()
        #expect(model.canSend)
        model.send()
        #expect(model.phase == .sent && desk.waiting == nil)
        let sent = await desk.poll(["app": .string(MenuDeskTests.keynote), "requestId": "m-0000000000000001"], client: "claude", running: true, waitMs: 0)
        #expect(MenuDeskTests.value(sent)?["items"] == 9)
    }

    /// Review: a new request in a window that is already in front waits its own moment before Send.
    @Test func aLaterRequestWaitsItsOwnMoment() async throws {
        let clock = Shared<Double>(100), desk = MenuDeskTests.desk(clock)
        let model = AssistantMenusModel(desk: desk, reader: { _ in .read(MenuFilterTests.bar) }, appName: { _ in nil }, now: { clock.value })
        for _ in 0..<2 {
            _ = await desk.poll(["app": .string(MenuDeskTests.keynote)], client: "claude", running: true, waitMs: 0)
            await model.load()
            if model.sendEnabled { Issue.record("Send worked at once") }
            model.refresh()
            if clock.value == 100 { model.becameKey() }
            clock.value += 1; model.refresh()
            #expect(model.canSend)
            model.send()
            #expect(model.phase == .sent)
            clock.value += 5; model.refresh()
        }
    }

    @Test func withoutAccessibilityNothingCanBeSent() async throws {
        let clock = Shared<Double>(100), desk = MenuDeskTests.desk(clock)
        let model = AssistantMenusModel(desk: desk, reader: { _ in .notTrusted }, appName: { _ in nil }, now: { clock.value })
        _ = await desk.poll(["app": "com.example.app"], client: "claude", running: true, waitMs: 0)
        await model.load()
        model.becameKey(); clock.value += 1; model.refresh()
        #expect(model.phase == .notTrusted && !model.canSend && model.name == "com.example.app")
        model.decline()
        #expect(model.phase == .declined && desk.waiting == nil)
    }
}
