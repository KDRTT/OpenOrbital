import Testing
import Foundation
@testable import OpenOrbitalCore

/// The B10 review's findings, each from the exact input the reviewer used. Scratch defaults only.
struct BackupReviewFixTests {
    typealias T = BackupTests

    static func read(_ settings: [String: Any]) throws -> Backup.Checked { try Backup.read(T.file(settings)) }

    /// Imports `checked` into fresh scratch settings and returns them.
    static func applied(_ checked: Backup.Checked, current: [String: Any] = [:], mode: BackupPlan.Mode = .importBackup) throws -> [String: Any] {
        let (defaults, name) = T.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.setPersistentDomain(current, forName: name)
        try BackupPlan(checked, current: T.domain(name), mode: mode).apply(to: defaults, domain: name)
        return T.domain(name)
    }

    // MARK: F1: a null in a value never reaches the settings

    @Test func aNullInATombstoneIsDroppedAndTheImportWorks() throws {
        let checked = try Self.read(["recipes.removed": ["com.x.y": ["name": "N", "kind": "app", "date": "2026-01-01T00:00:00Z",
                                                                     "module": "xy", "extra": NSNull()]]])
        #expect(checked.counts == [.unknownField: 1])
        #expect(checked.leftOut[0].path == "settings.recipes.removed.com.x.y.extra")
        let after = try Self.applied(checked)
        let entry = (after["recipes.removed"] as? [String: Any])?["com.x.y"] as? [String: Any]
        #expect(entry?.keys.sorted() == ["date", "kind", "module", "name"] && entry?["date"] is Date)
        // The reviewer's input without a module: the tombstone of an app needs one (`RemovedRecipeRecord`).
        let noModule = try Self.read(["recipes.removed": ["com.x.y": ["name": "N", "kind": "app", "date": "2026-01-01T00:00:00Z", "extra": NSNull()]]])
        #expect(noModule.backup.settings.isEmpty && noModule.counts == [.badValue: 1])
    }

    @Test func aNullAtDepthIsDroppedEverywhere() throws {
        let built: [String: Any] = ["id": "b-x", "name": "X", "icon": ["source": "none", "deep": ["x": [NSNull()]]], "junk": NSNull()]
        let layout = T.layout("any", blocks: [["kind": "built", "keys": [1], "built": built, "extra": NSNull()]])
        let checked = try Self.read(["layout.spaceMouseEnterprise.any": layout, "blocks.built": [built],
                                     "layout.spaceMouseEnterprise._screenKeys": ["V1": "claude"],
                                     "device.spaceMouseEnterprise.bridgeAxes": ["settings": ["panX", ["source": "x", "invert": false, "speed": 1, "n": NSNull()]], "x": NSNull()]])
        #expect(checked.backup.settings.count == 4)
        #expect(checked.counts[.unknownField] == 7)
        let after = try Self.applied(checked)
        for (key, value) in after { #expect(BackupPlan.isPropertyList(value), "\(key)") }
        for case let data as Data in after.values { #expect(!String(decoding: data, as: UTF8.self).contains("null")) }
    }

    @Test func applyRefusesANullAtAnyDepth() {
        #expect(!BackupPlan.isPropertyList(["a": [["b": NSNull()]]] as [String: Any]))
        #expect(!BackupPlan.isPropertyList([1, [NSNull()]] as [Any]))
        #expect(BackupPlan.isPropertyList(["a": [["b": Date(), "c": Data(), "d": 1, "e": "x"]]] as [String: Any]))
    }

    // MARK: F2: only checked fields are written, within limits

    @Test func anUnknownFieldInALayoutIsDroppedAndCounted() throws {
        var layout = T.layout("any", blocks: [["kind": "action", "keys": [1], "actions": ["1": "media:next"]]])
        layout["gestures"] = ["tap": "key:cmd+v@com.apple.Terminal"]
        let checked = try Self.read(["layout.spaceMouseEnterprise.any": layout,
                                     "layout.spaceMouseEnterprise._pinned": [["kind": "action", "keys": [12], "actions": ["12": "media:mute"], "swipe": "x"]]])
        #expect(checked.backup.settings.count == 2)
        #expect(checked.leftOut.map(\.path).sorted() == ["settings.layout.spaceMouseEnterprise._pinned.[0].swipe",
                                                         "settings.layout.spaceMouseEnterprise.any.gestures"])
        let after = try Self.applied(checked)
        for key in ["layout.spaceMouseEnterprise.any", "layout.spaceMouseEnterprise._pinned"] {
            let text = String(decoding: after[key] as! Data, as: UTF8.self)
            #expect(!text.contains("gestures") && !text.contains("swipe") && !text.contains("Terminal"), "\(text)")
        }
    }

    @Test func aValueOverItsSizeLimitIsLeftOut() throws {
        // One pool: the large values go when the test ends its work (see the fuzz test).
        try autoreleasepool {
            var layout = T.layout("any")
            // The reviewer's input had 20 MB of junk; 512 KB is over the limit too, and keeps the test run's memory low (a test
            // in RecipeApprovalReviewTests measures the whole process's footprint while it runs).
            layout["junk"] = String(repeating: "j", count: 512 * 1024)
            let checked = try Self.read(["layout.spaceMouseEnterprise.any": layout, "mode": "own"])
            #expect(Array(checked.backup.settings.keys) == ["mode"] && checked.leftOut.map(\.code) == ["too-big"])
            // Every JSON pattern has its limit.
            for entry in StoredKeys.all where [.json, .dictionary].contains(entry.type) && entry.groupKind != .recipes
                && !StoredKeys.neverInBackup.contains(entry.pattern) {
                #expect(BackupSettingCheck.sizeLimits[entry.pattern] != nil, "\(entry.pattern)")
            }
        }
    }

    @Test func whatAnImportWritesIsTheCheckedValueNotTheFilesText() throws {
        // The file writes the layout with spaces and its keys in another order; the settings get the app's own encoding.
        let text = String(decoding: T.file(["mode": "own"]), as: UTF8.self).replacingOccurrences(of: "\"mode\":\"own\"", with:
            "\"layout.spaceMouseEnterprise.any\" : { \"name\" : \"Any\", \"id\" : \"any\", \"device\" : \"spaceMouseEnterprise\" }")
        let checked = try Backup.read(Data(text.utf8))
        guard case .json(let data)? = checked.backup.settings["layout.spaceMouseEnterprise.any"] else { Issue.record("not read"); return }
        #expect(String(decoding: data, as: UTF8.self) == #"{"blocks":[],"device":"spaceMouseEnterprise","id":"any","name":"Any","version":1}"#)
    }

    // MARK: F3: matching keys is linear, and an import takes a bounded number of keys of one form

    @Test func everyPlaceholderStopsBeforeTheTextAfterIt() {
        // The matcher cuts a placeholder at the first byte of the fixed text after it; this holds only when the placeholder
        // can never hold that byte.
        for entry in StoredKeys.all {
            for (index, part) in entry.parts.enumerated() where index + 2 < entry.parts.count {
                guard case .placeholder(let name) = part, case .text(let next) = entry.parts[index + 1] else { continue }
                let accepts = StoredKeys.placeholders[name]!
                #expect(!accepts("a" + String(next.first!) + "b"), "\(entry.pattern): <\(name)> may hold \(next.first!)")
            }
        }
        #expect(StoredKeys.maxKeyLength < 400 && StoredKeys.maxKeyLength >= "focus..app..behaviour".count + 40 + 155)
    }

    @Test func theMatcherKeepsItsAnswers() {
        let yes = ["layout.spaceMouseEnterprise.com.example.my-app_2.Beta", "layout.spaceMouseEnterprise.com.example@sketch",
                   "focus.3dconnexion-c6ab.app.a.b.c.behaviour", "focus.spaceMouseEnterprise.app.x.behaviour.behaviour",
                   "device.spaceMouseWireless.app.io.tangencylabs.solidcraft.bridgeAxes", "special.spaceMouseEnterprise.pair.ctrl.esc",
                   "layout.spaceMouseEnterprise._pinned", "device.cadMouseProWireless.button.middle"]
        let no = ["layout.spaceMouseEnterprise.com@example@sketch", "layout.spaceMouseEnterprise.x@Sketch", "focus.a.b.app.x.behaviour",
                  "special.spaceMouseEnterprise.pair.ctrl.esc.x", "layout.spaceMouseEnterprise.", "device..bridgeAxes",
                  "focus.spaceMouseEnterprise.app." + String(repeating: "a", count: 156) + ".behaviour"]
        for key in yes { #expect(StoredKeys.setting(for: key) != nil, "\(key)") }
        for key in no { #expect(StoredKeys.setting(for: key) == nil, "\(key)") }
    }

    @Test func fiveThousandWorstCaseKeysReadInBoundedTime() throws {
        // One pool: the large values go when the test ends its work (see the fuzz test).
        try autoreleasepool {
            // Keys at the longest stored length, with many dots, that match nothing or match deep in the table.
            let bundle = Array(repeating: "a", count: 77).joined(separator: ".")                     // 153 characters, 76 dots
            var settings: [String: Any] = [:]
            for n in 0..<5_000 {
                let device = "d" + String(repeating: "x", count: 34) + String(format: "%04d", n)          // 39 characters
                settings[n % 2 == 0 ? "focus.\(device).app.\(bundle).behaviour" : "focus.\(device).app.\(bundle).nope"] = "request"
            }
            let start = Date()
            let checked = try Self.read(settings)
            let seconds = Date().timeIntervalSince(start)
            // Stated bound: 30 seconds in a debug build on any Mac this runs on (about 1 s on the maintainer's); the old
            // matcher took minutes.
            #expect(seconds < 30, "\(seconds) s")
            #expect(checked.backup.settings.count == 2_500 && checked.counts[.unknownSetting] == 2_500)
        }
    }

    @Test func anImportTakesAtMost256KeysOfOneFormPerDevice() throws {
        var settings: [String: Any] = [:]
        for n in 0..<300 { settings["layout.spaceMouseEnterprise.app\(String(format: "%03d", n))"] = T.layout("app\(String(format: "%03d", n))") }
        settings["layout.cadMouseProWireless.any"] = T.layout("any", device: "cadMouseProWireless")
        let checked = try Self.read(settings)
        #expect(checked.backup.settings.count == 257 && checked.leftOut.count == 44 && checked.leftOut.allSatisfy { $0.code == "too-many" })
    }

    // MARK: F4: the scanner accounts for every byte

    @Test func aByteOrderMarkOrTrailingContentIsRefused() {
        let data = T.file(["mode": "own"])
        #expect(T.refusal(Data([0xEF, 0xBB, 0xBF]) + data) == .byteOrderMark)
        #expect(T.refusal(data + Data(" x".utf8)) != nil)
        #expect(T.refusal(data + Data("{}".utf8)) != nil)
        #expect(T.refusal(data + Data(" \n\t".utf8)) == nil)
        // A duplicate key the parser alone would have taken, after leading white space.
        let twice = "  " + String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"mode\":\"own\"", with: "\"mode\":\"own\",\"mode\":\"official\"")
        #expect(T.refusal(Data(twice.utf8)) == .duplicateKey("“settings.mode”"))
    }

    // MARK: F5: every backup make writes, read takes whole

    @Test func aStoredValueWithAByteOrderMarkOrInUTF16IsExportedCleanly() throws {
        let layout = try JSONEncoder().encode(Layout(id: "any", name: "Any", device: "spaceMouseEnterprise"))
        let utf16 = String(decoding: layout, as: UTF8.self).data(using: .utf16)!
        var unknown = try JSONSerialization.jsonObject(with: layout) as! [String: Any]
        unknown["future"] = ["x": 1]
        let values: [String: Any] = [
            "layout.spaceMouseEnterprise.any": Data([0xEF, 0xBB, 0xBF]) + layout,
            "layout.cadMouseProWireless.any": utf16.isEmpty ? layout : try JSONSerialization.data(withJSONObject:
                try JSONSerialization.jsonObject(with: utf16)),
            "layout.spaceMouseWireless.any": T.json(unknown.merging(["device": "spaceMouseWireless"]) { $1 }),
            "mode": "own",
        ]
        let made = Backup.export(from: values, recipes: [], appVersion: "1", appBuild: "1")
        #expect(made.backup.settings.count == 3 + 1 - (made.leftOut.filter { $0.reason == .badValue }.count))
        #expect(made.leftOut.contains { $0.reason == .unknownField && $0.path.hasSuffix(".future") })
        let checked = try Backup.read(made.backup.encoded())
        #expect(checked.leftOut.isEmpty && checked.backup == made.backup)
    }

    @Test func everyBackupMakeWritesIsReadWhole() throws {
        let (defaults, name) = T.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        T.everySetting(in: defaults)
        defaults.set(Data([0xEF, 0xBB, 0xBF]) + (defaults.data(forKey: "layout.spaceMouseEnterprise.any") ?? Data()), forKey: "layout.spaceMouseEnterprise.any")
        LayoutStore.save(Layout(id: "com.apple.Safari@reader", name: "Reader", device: "spaceMouseEnterprise", app: "com.apple.Safari",
                                context: "reader", keys: ["esc": .media(.mute)]), to: defaults)
        let made = Backup.export(from: T.domain(name), recipes: [], files: ["shortcuts.json": "{\"claude.send\": \"cmd+return\"}"],
                                 appVersion: "1", appBuild: "1")
        #expect(made.leftOut.isEmpty, "\(made.leftOut)")
        let checked = try Backup.read(made.backup.encoded())
        #expect(checked.leftOut.isEmpty && checked.backup == made.backup)
    }

    // MARK: F6: every action has a review row

    @Test func sideKeysAndButtonsGiveAPoint() throws {
        let checked = try Self.read(["device.spaceMouseEnterprise.key.esc": "cmd+opt+shift+delete",
                                     "device.cadMouseProWireless.button.middle": "ctrl+cmd+q",
                                     "device.spaceMouseWireless.button.left": "cmd+w"])
        let lines = checked.sensitivePoints.map(\.description)
        #expect(lines.contains { $0.contains("side key esc") && $0.contains("the app in front") }, "\(lines)")
        #expect(lines.contains { $0.contains("button middle") } && lines.contains { $0.contains("button left") })
        #expect(Set(checked.sensitivePoints.map(\.subject)) == [.device("spaceMouseEnterprise"), .device("cadMouseProWireless"),
                                                                 .device("spaceMouseWireless")])
    }

    @Test func pasteInAnyAndReturnOnAPinnedBlockGiveTheNote() throws {
        let checked = try Self.read([
            "layout.spaceMouseEnterprise.any": T.layout("any", blocks: [["kind": "action", "keys": [1], "actions": ["1": "key:cmd+v@front"]]]),
            "layout.spaceMouseEnterprise._pinned": [["kind": "action", "keys": [12], "actions": ["12": "key:return@front"]]],
        ])
        guard case .pasteAndRunInFront(let steps)? = checked.sensitivePoints.last?.point else { Issue.record("\(checked.sensitivePoints)"); return }
        #expect(Set(steps.map(\.command)) == ["any key 1", "pinned key 12"])
        // A side key that pastes and one that presses Return: the same note, through the same collector.
        let keys = try Self.read(["device.spaceMouseEnterprise.key.esc": "cmd+v", "device.spaceMouseEnterprise.key.enter": "return"])
        #expect(keys.sensitivePoints.contains { if case .pasteAndRunInFront = $0.point { true } else { false } })
    }

    @Test func aRiskyAppsLayoutSendsFrontKeysToThatApp() throws {
        let checked = try Self.read(["layout.spaceMouseEnterprise.com.apple.Terminal": T.layout("com.apple.Terminal", app: "com.apple.Terminal",
            blocks: [["kind": "action", "keys": [1], "actions": ["1": "key:cmd+v@front"]], ["kind": "action", "keys": [2], "actions": ["2": "key:return@front"]]])])
        guard case .canPasteAndRun(let target, _)? = checked.risky.first?.point else { Issue.record("\(checked.sensitivePoints)"); return }
        #expect(target == "com.apple.Terminal")
    }

    @Test func aClaudeShortcutChangeIsAPoint() throws {
        let checked = try Backup.read(T.file([:]) { $0["files"] = ["shortcuts.json": "{\"claude.send\": \"cmd+return\", \"claude.newchat\": \"cmd+n\"}"] })
        #expect(checked.sensitivePoints.map(\.subject) == [.claudeShortcut("claude.newchat"), .claudeShortcut("claude.send")])
        #expect(checked.sensitivePoints[1].description == "Changes what Claude's “claude.send” key sends: ⌘↩.")
    }

    @Test func everyActionReachesTheCollector() throws {
        // A sample value per pattern, holding one action. A pattern whose value can hold an action must give a point; the
        // others are listed here, so a new pattern fails until it is in one list or the other.
        let terminal = "key:cmd+k@com.apple.Terminal"
        let block: [String: Any] = ["kind": "action", "keys": [1], "actions": ["1": terminal]]
        let samples: [String: (key: String, value: Any)] = [
            "device.cadMouseProWireless.button.<cadButton>": ("device.cadMouseProWireless.button.middle", "cmd+k"),
            "device.spaceMouseEnterprise.key.<sideKey>": ("device.spaceMouseEnterprise.key.esc", "cmd+k"),
            "device.spaceMouseWireless.button.<wirelessButton>": ("device.spaceMouseWireless.button.left", "cmd+k"),
            "special.<device>.pair.<first>.<second>": ("special.spaceMouseEnterprise.pair.ctrl.esc", terminal),
            "layout.<device>.<layout>": ("layout.spaceMouseEnterprise.any", T.layout("any", keys: ["esc": terminal])),
            "layout.<device>.<layout>@<context>": ("layout.spaceMouseEnterprise.com.x@sketch",
                                                    ["device": "spaceMouseEnterprise", "app": "com.x", "context": "sketch", "blocks": [block]]),
            "layout.<device>._pinned": ("layout.spaceMouseEnterprise._pinned", [block]),
            "blocks.built": ("blocks.built", [["id": "b-x", "name": "X", "behaviour": ["action": terminal]]]),
            "device.<addedDevice>.pair.<heldKey>.<pressedKey>": ("device.exampleSixKeys.pair.key1.key2", terminal),
            // An app's own bar (2026-12-20): an app's own pair, on the Enterprise and on an added device.
            "special.<device>.pair.<first>.<second>.app.<bundle>": ("special.spaceMouseEnterprise.pair.ctrl.esc.app.com.apple.dt.Xcode", terminal),
            "device.<addedDevice>.pair.<heldKey>.<pressedKey>.app.<bundle>": ("device.exampleSixKeys.pair.key1.key2.app.com.apple.dt.Xcode", terminal),
        ]
        let noAction: Set<String> = [
            "mode", "scrollInverted", "usageWindow", "ledAttention", "showSessions", "navBridge", "bridgeSpeed", "general.language", "recipes.off",
            "recipes.removed", "layout.migrated", "settings.formatVersion", "recipes.approved", "backups.own", "assistants.enabled",
            "navBridgePort", "stream.approved", "stream.app.<bundle>.background",
            "device.cadMouseProWireless.smoothScrolling", "device.cadMouseProWireless.style", "device.cadMouseProWireless.smoothness",
            "device.cadMouseProWireless.speed", "device.cadMouseProWireless.glide", "device.cadMouseProWireless.momentumLength",
            "device.cadMouseProWireless.acceleration", "device.cadMouseProWireless.reverse", "device.cadMouseProWireless.excludedApps",
            "device.spaceMouseWireless.bridgeSpeed", "device.<device>.bridgeAxes", "device.<device>.app.<bundle>.bridgeAxes",
            "device.<device>.app.<bundle>.streamAxes", "layout.<device>._screenKeys", "focus.<device>.app.<bundle>.behaviour", "focus.<device>.app.<bundle>.snap",
            "focus.<device>.part.<part>", "focus.<device>.lock",
            "device.<addedDevice>.bridgeSpeed", "device.<addedDevice>.scrollInverted",
            "device.<device>.app.<bundle>.capSpeed", "device.<device>.app.<bundle>.scrollInverted",
        ]
        #expect(Set(samples.keys) == BackupSettingCheck.actionPatterns)
        for entry in StoredKeys.all {
            guard let sample = samples[entry.pattern] else {
                #expect(noAction.contains(entry.pattern), "\(entry.pattern) is in neither list"); continue
            }
            #expect(entry.matches(sample.key), "\(sample.key)")
            let checked = try Self.read([sample.key: sample.value])
            #expect(checked.backup.settings.count == 1, "\(entry.pattern): \(checked.leftOut)")
            #expect(!checked.sensitivePoints.isEmpty, "\(entry.pattern) gives no point")
        }
    }

    // MARK: F7: an import keeps what the backup lacks

    @Test func anImportOfOnlyModeKeepsEverythingElse() throws {
        let current: [String: Any] = ["mode": "official", "recipes.off": ["openorbital.music"], "navBridge": false]
        let after = try Self.applied(try Self.read(["mode": "own"]), current: current)
        #expect(after["mode"] as? String == "own" && after["recipes.off"] as? [String] == ["openorbital.music"] && after["navBridge"] as? Bool == false)
    }

    @Test func recipesOffNeverChangesFromOutside() throws {
        let checked = try Self.read(["recipes.off": ["openorbital.claude"], "mode": "own"])
        let current: [String: Any] = ["recipes.off": ["openorbital.music"]]
        let plan = BackupPlan(checked, current: current)
        #expect(plan.groups[0].keys.first { $0.key == "recipes.off" }?.action == .keptFromOutside && plan.writes["recipes.off"] == nil)
        #expect(try Self.applied(checked, current: current)["recipes.off"] as? [String] == ["openorbital.music"])
        #expect(try Self.applied(checked)["recipes.off"] == nil)
        // The app's own automatic backup restores it, and keeps what it lacks (B11 review, rule 1).
        let restored = try Self.applied(checked, current: ["recipes.off": ["openorbital.music"], "navBridge": false], mode: .restoreAutomaticBackup)
        #expect(restored["recipes.off"] as? [String] == ["openorbital.claude"] && restored["navBridge"] as? Bool == false)
    }

    // MARK: F8: context layouts

    @Test func aContextLayoutRoundTrips() throws {
        let (defaults, name) = T.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let layout = Layout(id: "com.example.cad@sketch", name: "Sketch", device: "spaceMouseEnterprise", app: "com.example.cad",
                            context: "sketch", blocks: [.action(.media(.next), key: 1)], keys: ["esc": .media(.mute)])
        LayoutStore.save(layout, to: defaults)
        let first = T.make(T.domain(name))
        #expect(first.settings["layout.spaceMouseEnterprise.com.example.cad@sketch"] != nil)
        let checked = try Backup.read(first.encoded())
        #expect(checked.leftOut.isEmpty)
        let (target, targetName) = T.scratch()
        defer { target.removePersistentDomain(forName: targetName) }
        try BackupPlan(checked, current: [:]).apply(to: target, domain: targetName)
        #expect(LayoutStore.contextLayouts(in: target, device: "spaceMouseEnterprise") == [layout])
        #expect(T.make(T.domain(targetName)) == first)
        // Stored without an id, as the app stores it.
        guard case .json(let data)? = first.settings["layout.spaceMouseEnterprise.com.example.cad@sketch"] else { return }
        #expect(!String(decoding: data, as: UTF8.self).contains("\"id\""))
    }

    // MARK: Shown text

    @Test func aHostIsCutFromTheLeft() {
        let point = SensitivePoint.opensLink(command: "key 1", link: "https://appleid.apple.com.signin.verify.attacker.example/x",
                                             host: "appleid.apple.com.signin.verify.attacker.example", encrypted: true)
        #expect(point.description.contains("attacker.example") && point.description.contains("…"))
        let mail = SensitivePoint.startsEmail(command: "key 1", address: "support-team-of-apple@apple.com.long-domain.attacker.example")
        #expect(mail.description.contains("attacker.example"))
    }

    @Test func rightToLeftTextCannotReorderASentence() throws {
        let hebrew = "\u{05D0}\u{05D1}\u{05D2}"
        #expect(RecipeText.quote(hebrew) == "“\u{2068}\(hebrew)\u{2069}”")
        #expect(RecipeText.quote("abc") == "“abc”")
        let checked = try Self.read(["mode": hebrew, "x\(hebrew).y": true])
        for leftOut in checked.leftOut {
            #expect(!leftOut.path.unicodeScalars.contains(where: RecipeText.isRightToLeft), "\(leftOut.path)")
            #expect(!RecipeText.sentenceBreaksRule(leftOut.sentence))
            let inside = leftOut.sentence.unicodeScalars.filter(RecipeText.isRightToLeft)
            if !inside.isEmpty { #expect(leftOut.sentence.unicodeScalars.contains(RecipeText.isolates.open)) }
        }
    }
}
