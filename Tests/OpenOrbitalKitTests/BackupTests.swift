import Testing
import Foundation
@testable import OpenOrbitalCore

/// The backup file, format version 1 (docs/history/PLAN-open-platform.md, "The backup file, format version 1", rulings 10 to 16).
/// Every test works in a scratch defaults suite of its own; the real preferences are never read or written.
struct BackupTests {
    // MARK: Helpers

    /// An empty scratch suite and its name (the domain `apply` replaces).
    static func scratch() -> (UserDefaults, String) {
        let name = "test.backup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    static func domain(_ name: String) -> [String: Any] { UserDefaults(suiteName: name)!.persistentDomain(forName: name) ?? [:] }

    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
    static var example: Data { try! Data(contentsOf: fixtures.appendingPathComponent("recipes/backup-1-example.openorbital-backup")) }
    static var robotArmText: String {
        try! String(contentsOf: fixtures.appendingPathComponent("recipes/app-1-robotarm.openorbital-recipe"), encoding: .utf8)
    }

    static let robotID = "com.example.robotarm-recipe"
    static let when = Date(timeIntervalSince1970: 1_797_170_722)                      // 2026-12-13T14:05:22Z

    static func make(_ values: [String: Any], recipes: [Backup.AddedRecipe] = [], files: [String: String] = [:]) -> Backup {
        Backup.make(from: values, recipes: recipes, files: files, appVersion: "0.2.0", appBuild: "3", created: when)
    }

    /// A backup file as JSON, with these settings and recipes; `edit` changes the top level last.
    static func file(_ settings: [String: Any], recipes: [[String: Any]] = [], edit: (inout [String: Any]) -> Void = { _ in }) -> Data {
        var root: [String: Any] = [
            "format": "openorbital.backup", "formatVersion": 1, "created": "2026-12-13T14:05:22Z", "reason": "export",
            "app": ["version": "0.2.0", "build": "3"], "formats": ["backup": 1, "recipe": 1, "layout": 1, "settings": 1],
            "settings": settings, "recipes": recipes,
        ]
        edit(&root)
        return try! JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    /// The example file, changed.
    static func example(_ edit: (inout [String: Any]) -> Void) -> Data {
        var root = try! JSONSerialization.jsonObject(with: example) as! [String: Any]
        edit(&root)
        return try! JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    static func recipeEntry(_ text: String, id: String) -> [String: Any] {
        ["id": id, "text": text, "sha256": Backup.sha256(Data(text.utf8)), "approved": "2026-12-13T10:00:00Z"]
    }

    static func refusal(_ data: Data) -> BackupError? {
        do { _ = try Backup.read(data); return nil } catch let error as BackupError { return error } catch { return nil }
    }

    static func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }

    /// A layout as stored, for `layout.<device>.<id>`.
    static func layout(_ id: String, device: String = "spaceMouseEnterprise", app: String? = nil, blocks: [[String: Any]] = [],
                       keys: [String: String] = [:]) -> [String: Any] {
        var out: [String: Any] = ["version": 1, "id": id, "name": id, "device": device, "blocks": blocks]
        if let app { out["app"] = app }
        if !keys.isEmpty { out["keys"] = keys }
        return out
    }

    /// Settings written by the app's own code paths, plus keys that must never go into a backup.
    static func everySetting(in defaults: UserDefaults) {
        StoredKeysTests.writeEverySetting(to: defaults)
        // The tombstone as ruling 9 has it (the B2 accessor writes only name and module).
        defaults.set(["robot.arm": ["name": "Robot Arm", "kind": "app", "module": "robotarm", "date": when]], forKey: AppSettings.recipesRemovedKey)
        LayoutStore.save(Layout(id: "com.apple.Safari", name: "Safari", device: "spaceMouseEnterprise", app: "com.apple.Safari",
                                blocks: [.action(.open("https://example.com/a"), key: 1)], keys: ["esc": .keystroke("cmd+w", .frontApp)]),
                         to: defaults)
        defaults.set(["spaceMouseEnterprise"], forKey: "status.connectedDevices")
        defaults.set("keys", forKey: "ui.enterpriseTab")
        defaults.set("{0, 0, 100, 100}", forKey: "NSWindow Frame Settings")
        defaults.set(true, forKey: "debugKeys")
        defaults.set(true, forKey: "someOtherApp.setting")
    }

    // MARK: Round trip

    @Test func aRoundTripGivesTheSameBackup() throws {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        Self.everySetting(in: defaults)
        let recipe = Backup.AddedRecipe(id: Self.robotID, text: Self.robotArmText, approved: Self.when)
        let shortcuts = "{\n  \"claude.newchat\": \"cmd+shift+o\"\n}\n"
        let first = Self.make(Self.domain(name), recipes: [recipe], files: ["shortcuts.json": shortcuts, "other.txt": "x"])

        let checked = try Backup.read(first.encoded())
        #expect(checked.leftOut.isEmpty, "\(checked.leftOut)")
        #expect(checked.backup == first)
        #expect(checked.validatedRecipes.map(\.id) == [Self.robotID])

        let (target, targetName) = Self.scratch()
        defer { target.removePersistentDomain(forName: targetName) }
        // The app's own backup restored exactly (an import from outside would keep the target's `recipes.off`).
        #expect(BackupPlan(checked, current: [:]).writes["recipes.off"] == nil)
        let plan = BackupPlan(checked, current: Self.domain(targetName), mode: .restoreAutomaticBackup)
        #expect(plan.recipesToApprove == [recipe] && plan.shortcuts == shortcuts)
        try plan.apply(to: target, domain: targetName)

        let second = Self.make(Self.domain(targetName), recipes: [recipe], files: ["shortcuts.json": shortcuts])
        // `settings.formatVersion` is in a backup for information and never imported (ruling 13).
        var expected = first
        expected.settings[AppSettings.formatVersionKey] = nil
        #expect(second == expected)
        for key in Set(second.settings.keys).union(expected.settings.keys) where second.settings[key] != expected.settings[key] {
            Issue.record("\(key): \(String(describing: second.settings[key]?.jsonText)) != \(String(describing: expected.settings[key]?.jsonText))")
        }
        #expect(second.encoded() == expected.encoded())
        // Every stored value came back as the same value (JSON ones as the app re-encodes them, keys sorted).
        let before = Self.domain(name), after = Self.domain(targetName)
        for key in after.keys {
            guard case .ok(let entry, _) = StoredKeys.check(key, after[key]!),
                  let old = BackupValue(stored: before[key]!, type: entry.type), let new = BackupValue(stored: after[key]!, type: entry.type)
            else { Issue.record("\(key)"); continue }
            #expect(old.sameValue(as: new) || entry.type == .json, "\(key)")
        }
        #expect(LayoutStore.layouts(in: target, device: "spaceMouseEnterprise") == LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise"))
        #expect(BuiltBlockLibrary.load(from: target) == BuiltBlockLibrary.load(from: defaults))
    }

    @Test func theEncodingIsStableAndSorted() throws {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        Self.everySetting(in: defaults)
        let one = Self.make(Self.domain(name)).encoded(), two = Self.make(Self.domain(name)).encoded()
        #expect(one == two)
        let text = String(decoding: one, as: UTF8.self)
        let topKeys = ["\"app\"", "\"created\"", "\"format\"", "\"formatVersion\"", "\"formats\"", "\"reason\"", "\"recipes\"", "\"settings\""]
        let positions = topKeys.map { text.range(of: "\n  " + $0 + ":")!.lowerBound }
        #expect(positions == positions.sorted())
        let settingLines = text.components(separatedBy: "\n").filter { $0.hasPrefix("    \"") }
        #expect(settingLines.count == Self.make(Self.domain(name)).settings.count)
        #expect(settingLines == settingLines.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
        #expect(text.contains("\"created\": \"2026-12-13T14:05:22Z\""))
        #expect(Backup.defaultFileName(for: Self.when, timeZone: TimeZone(identifier: "UTC")!) == "Open Orbital 2026-12-13.openorbital-backup")
    }

    // MARK: What goes in

    @Test func onlyStoredKeysGoIn() {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        Self.everySetting(in: defaults)
        let backup = Self.make(Self.domain(name))
        for key in backup.settings.keys {
            guard case .setting(_, let group) = StoredKeys.kind(of: key) else { Issue.record("\(key) is not a stored key"); continue }
            #expect(group != .recipes, "\(key)")
        }
        for key in ["status.connectedDevices", "ui.enterpriseTab", "setupShown", "debugKeys", "NSWindow Frame Settings",
                    "someOtherApp.setting", AppSettings.recipesApprovedKey] {
            #expect(backup.settings[key] == nil, "\(key)")
        }
        #expect(backup.settings["mode"] == .string("own"))
        #expect(backup.settings[AppSettings.formatVersionKey] == .integer(1))
        #expect(!String(decoding: backup.encoded(), as: UTF8.self).contains("recipes.approved"))
    }

    @Test func statusUIAndSetupShownAreNeverImported() throws {
        let data = Self.file(["status.connectedDevices": ["x"], "ui.enterpriseTab": "keys", "setupShown": true, "debugKeys": true,
                              "NSWindow Frame Settings": "{}", AppSettings.recipesApprovedKey: ["x": ["sha256": String(repeating: "a", count: 64)]],
                              "mode": "own"])
        let checked = try Backup.read(data)
        #expect(Array(checked.backup.settings.keys) == ["mode"])
        #expect(checked.counts == [.notBackedUp: 6])
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        try BackupPlan(checked, current: [:]).apply(to: defaults, domain: name)
        #expect(Array(Self.domain(name).keys) == ["mode"])
    }

    @Test func theMCPSwitchIsNeverImported() throws {
        // The contract leaves the MCP switch (stage E) out of `StoredKeys`, so no backup can turn MCP on.
        let data = Self.file(["mcp": true, "mcp.enabled": true, "mcpServer": true, "status.mcp": true, "navBridge": true])
        let checked = try Backup.read(data)
        #expect(Array(checked.backup.settings.keys) == ["navBridge"])
        #expect(checked.counts == [.unknownSetting: 3, .notBackedUp: 1])
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        try BackupPlan(checked, current: [:]).apply(to: defaults, domain: name)
        #expect(Self.domain(name).keys.allSatisfy { !$0.lowercased().contains("mcp") })
    }

    // MARK: Refusals of the whole file

    @Test func aNewerBackupFormatIsRefusedWithTheSentence() {
        let error = Self.refusal(Self.example { $0["formatVersion"] = 2 })
        #expect(error == .newerVersion(2))
        #expect(error?.description == "This backup was made by a newer Open Orbital (backup format 2). Update Open Orbital to import it.")
        #expect(error?.code == "newer-version" && error?.path == "formatVersion")
    }

    @Test func theTopLevelIsChecked() {
        #expect(Self.refusal(Data("[]".utf8)) == .notJSON)
        #expect(Self.refusal(Data([0xFF, 0xFE])) == .notUTF8)
        #expect(Self.refusal(Self.example { $0["format"] = "openorbital.recipe" }) == .notABackup)
        let fraction = String(decoding: Self.example { _ in }, as: UTF8.self)
            .replacingOccurrences(of: "\"formatVersion\":1,", with: "\"formatVersion\":1.0,")
        #expect(fraction.contains("1.0,") && Self.refusal(Data(fraction.utf8)) == .wrongType("formatVersion"))
        #expect(Self.refusal(Self.example { $0["created"] = "2026-02-30T10:00:00Z" }) == .badValue("created", "2026-02-30T10:00:00Z"))
        #expect(Self.refusal(Self.example { $0["reason"] = "whenever" }) == .badValue("reason", "whenever"))
        #expect(Self.refusal(Self.example { $0["app"] = ["version": String(repeating: "9", count: 21), "build": "3"] })
                == .textLength("app.version", min: 1, max: 20))
        #expect(Self.refusal(Self.example { $0["app"] = ["version": "0.2\u{202E}", "build": "3"] }) == .badCharacter("app.version"))
        #expect(Self.refusal(Self.example { $0["formats"] = ["backup": 1, "recipe": 1, "layout": 0, "settings": 1] })
                == .badValue("formats.layout", "0"))
        #expect(Self.refusal(Self.example { $0["settings"] = nil }) == .missing("settings"))
        #expect(Self.refusal(Self.example { $0["recipes"] = [:] as [String: Any] }) == .wrongType("recipes"))
        #expect(Self.refusal(Self.example { $0["files"] = "shortcuts" }) == .wrongType("files"))
        #expect(Self.refusal(Self.file(Dictionary(uniqueKeysWithValues: (0...5_000).map { ("x\($0)", true) })))
                == .tooMany("settings", max: 5_000))
        // Unknown fields are ignored.
        #expect(Self.refusal(Self.example { $0["comment"] = "from my old Mac" }) == nil)
    }

    @Test func theSizeIsCheckedBeforeParsingAndTheDepthOnTheRawText() {
        let big = Data(repeating: 0x20, count: Backup.maxBytes + 1)
        #expect(Self.refusal(big) == .tooBig(bytes: Backup.maxBytes + 1))
        let deep = Self.file(["mode": "own"]) { $0["deep"] = (0..<40).reduce("x" as Any) { inner, _ in [inner] } }
        #expect(Self.refusal(deep) == .tooDeep)
        // Brackets inside strings don't count.
        let brackets = Self.file(["mode": "own"]) { $0["comment"] = String(repeating: "[{", count: 100) }
        #expect(Self.refusal(brackets) == nil)
    }

    @Test func aVeryLongKeyIsUnknownWithoutBeingMatched() throws {
        // One pool: the large values go when the test ends its work (see the fuzz test).
        try autoreleasepool {
            // Matching a key against the table's patterns grows fast with its length: a key longer than any stored one is
            // unknown at once.
            let key = "layout.spaceMouseEnterprise." + String(repeating: "a", count: 200_000)
            let checked = try Backup.read(Self.file([key: Self.layout("x"), "mode": "own"]))
            #expect(checked.counts == [.unknownSetting: 1] && Array(checked.backup.settings.keys) == ["mode"])
            #expect(Self.make([key: Self.json(Self.layout("x")), "mode": "own"]).settings.keys.sorted() == ["mode"])
        }
    }

    @Test func datesAreReadAndWrittenInOneForm() {
        for text in ["1970-01-01T00:00:00Z", "1969-12-31T23:59:59Z", "2000-02-29T23:59:59Z", "2026-12-13T14:05:22Z",
                     "0001-01-01T00:00:00Z", "9999-12-31T23:59:59Z"] {
            #expect(Backup.date(fromText: text).map(Backup.dateText) == text, "\(text)")
        }
        #expect(Backup.date(fromText: "2026-12-13T14:05:22Z") == Self.when)
        for text in ["2026-02-29T00:00:00Z", "1900-02-29T00:00:00Z", "2026-13-01T00:00:00Z", "2026-12-13T24:00:00Z",
                     "2026-12-13T14:60:00Z", "2026-12-13 14:05:22Z", "2026-12-13T14:05:22+01:00", "2026-12-13T14:05:22.5Z",
                     "\u{FF12}026-12-13T14:05:22Z", "0000-01-01T00:00:00Z", ""] {
            #expect(Backup.date(fromText: text) == nil, "\(text)")
        }
        // The same text as Foundation's own formatter, without depending on the Mac's calendar or locale.
        let formatter = ISO8601DateFormatter()
        for seconds in stride(from: -1e10, to: 2.5e11, by: 7.3e8) {
            let date = Date(timeIntervalSince1970: seconds.rounded(.down))
            #expect(Backup.dateText(date) == formatter.string(from: date))
        }
    }

    @Test func aKeyTwiceInOneObjectIsRefused() {
        let text = String(decoding: Self.file(["mode": "own"]), as: UTF8.self)
        let twice = text.replacingOccurrences(of: "\"mode\":\"own\"", with: "\"mode\":\"own\",\"mo\\u0064e\":\"official\"")
        #expect(twice != text)
        #expect(Self.refusal(Data(twice.utf8)) == .duplicateKey("“settings.mode”"))
        let topTwice = text.replacingOccurrences(of: "{\"app\"", with: "{\"formatVersion\":1,\"app\"")
        #expect(Self.refusal(Data(topTwice.utf8)) == .duplicateKey("“formatVersion”"))
    }

    @Test func aRefusedRecipeInsideRefusesTheFile() {
        // A recipe the validator refuses for what it is (here a link that is not https) refuses the whole backup.
        let bad = Self.robotArmText.replacingOccurrences(of: "\"media:mute\"", with: "\"open:ftp://example.com\"")
        #expect(bad != Self.robotArmText)
        let error = Self.refusal(Self.example { $0["recipes"] = [Self.recipeEntry(bad, id: Self.robotID)] })
        guard case .recipeRefused(let path, let inner)? = error else { Issue.record("not refused: \(String(describing: error))"); return }
        #expect(path == "recipes[0]" && inner.code == "bad-open" && error?.code == "recipe-refused")
        // A reserved id too: a backup carries only added recipes.
        let reserved = Self.robotArmText.replacingOccurrences(of: "\"id\": \"\(Self.robotID)\"", with: "\"id\": \"openorbital.robotarm\"")
        let second = Self.refusal(Self.example { $0["recipes"] = [Self.recipeEntry(reserved, id: "openorbital.robotarm")] })
        if case .recipeRefused(_, let inner)? = second { #expect(inner.code == "reserved-id") } else { Issue.record("\(String(describing: second))") }
    }

    @Test func aHashMismatchRefusesTheFile() {
        let error = Self.refusal(Self.example { root in
            var recipes = root["recipes"] as! [[String: Any]]
            recipes[0]["sha256"] = String(repeating: "0", count: 64)
            root["recipes"] = recipes
        })
        #expect(error == .hashMismatch("recipes[0].sha256") && error?.code == "hash-mismatch")
        // Changing the text and not the hash is the same mismatch.
        let edited = Self.refusal(Self.example { root in
            var recipes = root["recipes"] as! [[String: Any]]
            recipes[0]["text"] = (recipes[0]["text"] as! String).replacingOccurrences(of: "Home", with: "Hone")
            root["recipes"] = recipes
        })
        #expect(edited == .hashMismatch("recipes[0].sha256"))
    }

    @Test func aRepeatedOrWrongIDRefusesTheFile() {
        let repeated = Self.refusal(Self.example { root in
            let recipes = root["recipes"] as! [[String: Any]]
            root["recipes"] = [recipes[0], recipes[1], recipes[0]]
        })
        #expect(repeated == .duplicateRecipe("com.example.robotarm-recipe", at: "recipes[2].id"))
        let wrong = Self.refusal(Self.example { root in
            var recipes = root["recipes"] as! [[String: Any]]
            recipes[0]["id"] = "com.example.other"
            root["recipes"] = recipes
        })
        #expect(wrong == .idMismatch("recipes[0].id", inside: "com.example.robotarm-recipe"))
        // Also for a recipe this version can't read (it is left out, but its id must still be its own).
        let newer = Self.robotArmText.replacingOccurrences(of: "\"formatVersion\": 1", with: "\"formatVersion\": 9")
        #expect(newer != Self.robotArmText)
        let wrongNewer = Self.refusal(Self.example { $0["recipes"] = [Self.recipeEntry(newer, id: "com.example.else")] })
        #expect(wrongNewer == .idMismatch("recipes[0].id", inside: Self.robotID))
    }

    // MARK: Parts left out

    @Test func aNewerRecipeIsLeftOutAndADeviceRecipeImports() throws {
        let newer = Self.robotArmText.replacingOccurrences(of: "\"formatVersion\": 1", with: "\"formatVersion\": 9")
        let device = try String(contentsOf: Self.fixtures.appendingPathComponent("recipes/device-1-sixkeys.openorbital-recipe"), encoding: .utf8)
        let deviceID = try RecipeValidator.read(Data(device.utf8), source: .user).id
        let checked = try Backup.read(Self.file(["mode": "own"], recipes: [Self.recipeEntry(newer, id: Self.robotID),
                                                                           Self.recipeEntry(device, id: deviceID)]))
        #expect(checked.backup.recipes.map(\.id) == [deviceID] && checked.backup.settings.count == 1)
        #expect(checked.counts == [.newerRecipe: 1])
        #expect(checked.leftOut.map(\.path) == ["recipes[0]"])
        #expect(checked.leftOut[0].code == "newer-version")
    }

    @Test func aNewerSettingsFormatLeavesEverySettingOut() throws {
        let checked = try Backup.read(Self.example {
            $0["formats"] = ["backup": 1, "recipe": 1, "layout": 1, "settings": 2]
        })
        let total = (try JSONSerialization.jsonObject(with: Self.example) as! [String: Any])["settings"] as! [String: Any]
        #expect(checked.newerSettings && checked.backup.settings.isEmpty)
        #expect(checked.counts[.newerSettings] == total.count)
        // Recipes and files still import (ruling 12).
        #expect(checked.backup.recipes.map(\.id).contains("com.example.robotarm-recipe"))
        #expect(checked.backup.shortcuts != nil)
        let plan = BackupPlan(checked, current: ["mode": "official"])
        #expect(!plan.presentGroups.contains(.general) && plan.writes.isEmpty)
    }

    @Test func anUnknownKeyAndAWrongTypeAreLeftOutAndCounted() throws {
        let checked = try Backup.read(Self.file([
            "mode": true, "bridgeSpeed": "fast", "layout.migrated": 1.5, "recipes.off": ["a", 1],
            "blocks.built": "[]",                                                   // JSON as a string, not the JSON itself
            "someNewSetting": 3, "device.cadMouseProWireless.newThing": true,
            "usageWindow": "weekly",
        ]))
        #expect(Array(checked.backup.settings.keys) == ["usageWindow"])
        #expect(checked.counts == [.wrongType: 5, .unknownSetting: 2])
        for leftOut in checked.leftOut { #expect(leftOut.path.hasPrefix("settings.") && !leftOut.sentence.isEmpty) }
    }

    @Test func aValueTheAppWouldNotWriteIsLeftOut() throws {
        let checked = try Backup.read(Self.file([
            "mode": "turbo", "bridgeSpeed": 40, "device.cadMouseProWireless.smoothness": -1,
            "device.cadMouseProWireless.button.middle": "CMD+W", "device.spaceMouseWireless.button.left": "view:sideways",
            "focus.spaceMouseEnterprise.lock": ["display", "screen"], "focus.spaceMouseEnterprise.part.cap": "not an app",
            "special.spaceMouseEnterprise.pair.v1.esc": "media:mute",                // V1 can't start a pair
            "special.spaceMouseEnterprise.pair.ctrl.esc": "open:file:///etc/passwd",
            "layout.spaceMouseEnterprise._screenKeys": ["V4": "claude"],
            "recipes.off": ["Not An Id"], "recipes.removed": ["x": ["name": "X", "module": "x"]],   // no kind, no date
            "device.spaceMouseEnterprise.bridgeAxes": ["settings": ["panX", ["source": "x", "invert": false, "speed": 9]]],
            "device.cadMouseProWireless.excludedApps": ["com.example.ok", "\u{202E}evil"],
            "showSessions": true,
        ]))
        #expect(Array(checked.backup.settings.keys) == ["showSessions"])
        #expect(checked.counts == [.badValue: 14])
        #expect(checked.leftOut.allSatisfy { !RecipeText.sentenceBreaksRule($0.sentence) })
        // A sentence quotes at most 40 characters of a key: never one of these keys whole.
        for leftOut in checked.leftOut {
            #expect(!leftOut.sentence.contains("special.spaceMouseEnterprise.pair.ctrl.esc"), "\(leftOut)")
        }
    }

    @Test func everyTextOrJSONSettingHasARule() throws {
        // A stored key that holds text or JSON is imported only through a rule of its own; switches and numbers need none.
        for entry in StoredKeys.all where entry.groupKind != .recipes && !StoredKeys.neverInBackup.contains(entry.pattern) {
            if BackupSettingCheck.plainTypes.contains(entry.type) { continue }
            #expect(BackupSettingCheck.patternsWithRules.contains(entry.pattern), "\(entry.pattern) has no rule for backups")
        }
        #expect(BackupSettingCheck.patternsWithRules.allSatisfy { pattern in StoredKeys.all.contains { $0.pattern == pattern } })
        // Each rule refuses something: a list of one wrong value per rule.
        let wrong: [String: Any] = [
            "mode": "x", "usageWindow": "x", "bridgeSpeed": 0, "device.spaceMouseWireless.bridgeSpeed": 5, "device.cadMouseProWireless.speed": 9,
            "device.cadMouseProWireless.smoothness": 2, "device.cadMouseProWireless.momentumLength": 2,
            "device.cadMouseProWireless.acceleration": 2, "device.cadMouseProWireless.style": "x",
            "device.cadMouseProWireless.excludedApps": ["a b"], "recipes.off": ["A"], "recipes.removed": ["x": 1],
            "layout.migrated": -1, "settings.formatVersion": 0, "device.cadMouseProWireless.button.middle": "hyper+x",
            "device.spaceMouseEnterprise.key.esc": "hyper+x", "device.spaceMouseWireless.button.left": "view:x",
            "device.spaceMouseWireless.bridgeAxes": ["settings": ["x"]],
            "device.spaceMouseWireless.app.com.example.bridgeAxes": ["settings": 1],
            "focus.spaceMouseEnterprise.app.com.example.behaviour": "x", "focus.spaceMouseEnterprise.part.cap": "a b",
            "focus.spaceMouseEnterprise.lock": ["x"], "special.spaceMouseEnterprise.pair.ctrl.esc": "x",
            "layout.spaceMouseEnterprise.any": ["id": "x"], "layout.spaceMouseEnterprise.com.example@sketch": ["device": "x"], "layout.spaceMouseEnterprise._pinned": [["kind": "action"]],
            "layout.spaceMouseEnterprise._screenKeys": ["V1": 1], "blocks.built": [["id": "x"]],
            "device.exampleSixKeys.bridgeSpeed": 5, "device.exampleSixKeys.pair.key1.key1": "media:next", "device.exampleSixKeys.pair.key1.key2": "x",
        ]
        let checked = try Backup.read(Self.file(wrong))
        #expect(checked.backup.settings.isEmpty, "\(checked.backup.settings.keys)")
        #expect(checked.counts == [.badValue: wrong.count])
    }

    @Test func aLayoutIsCheckedAsAnIncomingLayoutUnderItsStoredName() throws {
        let ok = Self.layout("com.apple.Safari", app: "com.apple.Safari", blocks: [["kind": "action", "keys": [1], "actions": ["1": "media:next"]]])
        /// `ok` stored as `a<n>`, changed.
        func variant(_ n: Int, _ change: (inout [String: Any]) -> Void) -> (String, [String: Any]) {
            var layout = ok
            layout["id"] = "a\(n)"
            change(&layout)
            return ("layout.spaceMouseEnterprise.a\(n)", layout)
        }
        let variants = [
            variant(1) { $0["id"] = "com.apple.Mail" },                             // not its stored name
            variant(2) { $0["device"] = "cadMouseProWireless" },                    // another device
            variant(3) { $0["version"] = 2 },                                       // a newer layout format
            variant(4) { $0["layer"] = true },                                      // a layer with an app
            variant(5) { $0["layer"] = "yes" },
            variant(6) { $0["context"] = "sketch" },                                // a context, stored without "@sketch"
            variant(7) { $0["blocks"] = [["kind": "action", "keys": [1, 5]]] },     // not a block's shape
            variant(8) { $0["blocks"] = [["kind": "action", "keys": [1]], ["kind": "x.y", "keys": [1, 2]]] },   // key 1 twice
        ]
        var settings: [String: Any] = ["layout.spaceMouseEnterprise.com.apple.Safari": ok]
        for (key, layout) in variants { settings[key] = layout }
        let checked = try Backup.read(Self.file(settings))
        #expect(Array(checked.backup.settings.keys) == ["layout.spaceMouseEnterprise.com.apple.Safari"])
        #expect(checked.counts == [.badValue: 8])
        let codes = Dictionary(uniqueKeysWithValues: checked.leftOut.map { ($0.path, $0.code) })
        #expect(codes["settings.layout.spaceMouseEnterprise.a1"] == "bad-value")
        #expect(codes["settings.layout.spaceMouseEnterprise.a3"] == "newer-version")
        #expect(codes["settings.layout.spaceMouseEnterprise.a7"] == "bad-block-keys")
        #expect(codes["settings.layout.spaceMouseEnterprise.a8"] == "bad-block-keys")
        #expect(codes["settings.layout.spaceMouseEnterprise.a5"] == "wrong-type")
    }

    @Test func aTwoMegabyteLabelIsLeftOutAndQuotedShort() throws {
        // One pool: the large values go when the test ends its work (see the fuzz test).
        try autoreleasepool {
            let label = String(repeating: "x", count: 2 * 1024 * 1024)
            let layout = Self.layout("any", blocks: [["kind": "action", "keys": [1], "actions": ["1": "media:next"], "labels": ["1": label]]])
            let checked = try Backup.read(Self.file(["layout.spaceMouseEnterprise.any": layout, "mode": "own"]))
            #expect(Array(checked.backup.settings.keys) == ["mode"])
            #expect(checked.leftOut.count == 1 && checked.leftOut[0].code == "too-big")         // over the layout's 256 KB
            #expect(checked.leftOut[0].sentence.count < 200 && checked.leftOut[0].path.count < 80)
            // A long name of a setting (300 KB) is quoted at most 40 characters too.
            let long = try Backup.read(Self.file([String(repeating: "k", count: 300 * 1024): true]))
            #expect(long.leftOut.count == 1 && long.leftOut[0].path.count <= "settings.".count + Backup.pathLimit + 1 && long.leftOut[0].sentence.count < 200)
        }
    }

    @Test func filesOtherThanShortcutsAreLeftOutAndCounted() throws {
        let checked = try Backup.read(Self.file(["mode": "own"]) {
            $0["files"] = ["shortcuts.json": "{\"claude.newchat\": \"cmd+shift+o\"}", "attention.sh": "#!/bin/sh\nrm -rf ~", "x": 1]
        })
        #expect(checked.backup.shortcuts == "{\"claude.newchat\": \"cmd+shift+o\"}")
        #expect(checked.counts == [.unknownFile: 2])
        for bad in ["{\"claude.newchat\": \"cmd+hyper+o\"}", "[\"cmd+n\"]", "{\"claude.newchat\": 1}", "not json",
                    String(repeating: " ", count: Backup.maxShortcutsBytes + 1)] {
            let refused = try Backup.read(Self.file([:]) { $0["files"] = ["shortcuts.json": bad] })
            #expect(refused.backup.shortcuts == nil && refused.counts == [.badFile: 1], "\(bad.prefix(30))")
        }
    }

    // MARK: Sensitive points

    @Test func aLayoutWithARiskyChainGivesTheRedPointFirst() throws {
        let terminal = "com.apple.Terminal"
        let layout = Self.layout("com.example.app", app: "com.example.app", blocks: [
            ["kind": "action", "keys": [1], "actions": ["1": "open:https://example.com"]],
            ["kind": "action", "keys": [2], "actions": ["2": "key:cmd+v@\(terminal)"]],
            ["kind": "action", "keys": [3], "actions": ["3": "key:return@\(terminal)"]],
        ])
        let checked = try Backup.read(Self.file(["layout.spaceMouseEnterprise.com.example.app": layout]))
        #expect(checked.backup.settings.count == 1)
        guard let first = checked.sensitivePoints.first, case .canPasteAndRun(let target, let steps) = first.point else {
            Issue.record("no chain: \(checked.sensitivePoints)"); return
        }
        #expect(target == terminal && steps.count == 2 && first.severity == .risky)
        #expect(first.subject == .device("spaceMouseEnterprise"))
        #expect(checked.sensitivePoints.map(\.severity) == checked.sensitivePoints.map(\.severity).sorted())
        #expect(checked.sensitivePoints.contains { if case .opensLink = $0.point { true } else { false } })
    }

    @Test func aChainSplitOverSettingsOfOneDeviceIsFound() throws {
        let terminal = "com.apple.Terminal"
        let checked = try Backup.read(Self.file([
            "layout.spaceMouseEnterprise._pinned": [["kind": "action", "keys": [12], "actions": ["12": "key:cmd+v@\(terminal)"]]],
            "special.spaceMouseEnterprise.pair.ctrl.esc": "key:return@\(terminal)",
        ]))
        #expect(checked.risky.contains { $0.subject == .device("spaceMouseEnterprise") })
        guard case .canPasteAndRun(let target, _)? = checked.risky.first(where: { $0.subject == .device("spaceMouseEnterprise") })?.point else {
            Issue.record("\(checked.sensitivePoints)"); return
        }
        #expect(target == terminal)
    }

    @Test func pinnedBuiltAndSpecialActionsHaveTheirPoints() throws {
        let built: [String: Any] = ["id": "b-abc", "name": "Mail", "behaviour": ["action": "open:mailto:a@example.com"]]
        let checked = try Backup.read(Self.file([
            "blocks.built": [built],
            "layout.spaceMouseEnterprise._pinned": [["kind": "action", "keys": [12], "actions": ["12": "system:lockMac"]]],
            "special.spaceMouseEnterprise.pair.shift.lock": "open:com.apple.Terminal",
        ]))
        let subjects = Set(checked.sensitivePoints.map(\.subject))
        #expect(subjects == [.setting("blocks.built"), .device("spaceMouseEnterprise")])
        let commands = checked.sensitivePoints.map(\.description)
        #expect(commands.contains { $0.contains("pinned key 12") } && commands.contains { $0.contains("pair shift+lock") })
        // And a recipe's own points, under its id.
        let recipe = Self.robotArmText.replacingOccurrences(of: "\"media:mute\"", with: "\"key:cmd+q@com.apple.finder\"")
        let withRecipe = try Backup.read(Self.file([:], recipes: [Self.recipeEntry(recipe, id: Self.robotID)]))
        #expect(withRecipe.sensitivePoints.contains { $0.subject == .recipe(Self.robotID) })
    }

    // MARK: The plan and partial import

    /// Current settings of two devices and General, and a backup with other values for them.
    static func twoDevices() throws -> (current: [String: Any], checked: Backup.Checked) {
        let current: [String: Any] = [
            "mode": "official", "ledAttention": false, "bridgeSpeed": 2.0, "layout.migrated": 1,
            "device.cadMouseProWireless.speed": 2.0, "device.cadMouseProWireless.reverse": true,
            "device.spaceMouseEnterprise.key.esc": "cmd+z", "focus.spaceMouseEnterprise.lock": ["cap"],
            "layout.spaceMouseEnterprise.any": Self.json(Self.layout("any")),
            "status.connectedDevices": ["spaceMouseEnterprise"], "ui.enterpriseTab": "keys", "someOtherApp.setting": 1,
            AppSettings.formatVersionKey: 1,
        ]
        let checked = try Backup.read(Self.file([
            "mode": "own", "bridgeSpeed": 1.5,
            "device.cadMouseProWireless.speed": 0.5,
            "device.spaceMouseEnterprise.key.esc": "none", "focus.spaceMouseEnterprise.part.cap": "io.tangencylabs.solidcraft",
            AppSettings.formatVersionKey: 5,
        ]))
        return (current, checked)
    }

    @Test func thePlanListsEachGroupComparedWithTheCurrentSettings() throws {
        let (current, checked) = try Self.twoDevices()
        let plan = BackupPlan(checked, current: current)
        #expect(plan.presentGroups == [.general, .device("cadMouseProWireless"), .device("spaceMouseEnterprise")])
        let general = plan.groups[0], cad = plan.groups[1], enterprise = plan.groups[2]
        // An import replaces what the backup has and keeps what it lacks.
        #expect(general.replaced == ["bridgeSpeed", "mode"] && general.added.isEmpty)
        #expect(general.keys.first { $0.key == "ledAttention" }?.action == .kept)
        #expect(cad.replaced == ["device.cadMouseProWireless.speed"])
        #expect(enterprise.added == ["focus.spaceMouseEnterprise.part.cap"] && enterprise.replaced == ["device.spaceMouseEnterprise.key.esc"])
        #expect(plan.writes[AppSettings.formatVersionKey] == nil)
        // A restore of an automatic backup keeps what the backup lacks too (B11 review, rule 1).
        let restore = BackupPlan(checked, current: current, mode: .restoreAutomaticBackup)
        #expect(restore.groups[0].keys.first { $0.key == "ledAttention" }?.action == .kept)
        #expect(restore.groups[1].keys.first { $0.key == "device.cadMouseProWireless.reverse" }?.action == .kept)
        #expect(Set(restore.writes.keys) == Set(plan.writes.keys))

        // Only one device: the others are left alone.
        let one = plan.choosing([.device("spaceMouseEnterprise")])
        #expect(one.groups.filter(\.chosen).map(\.group) == [.device("spaceMouseEnterprise")])
        #expect(one.groups[0].leftAlone == ["bridgeSpeed", "layout.migrated", "ledAttention", "mode"])
        #expect(general.leftAlone == ["layout.migrated", "ledAttention"])
        #expect(Set(one.writes.keys) == ["device.spaceMouseEnterprise.key.esc", "focus.spaceMouseEnterprise.part.cap"])
    }

    @Test func anImportReplacesExactlyTheChosenGroups() throws {
        let (current, checked) = try Self.twoDevices()
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.setPersistentDomain(current, forName: name)
        let plan = BackupPlan(checked, current: Self.domain(name), chosen: [.general, .device("spaceMouseEnterprise")])
        let applied = try plan.apply(to: defaults, domain: name)
        #expect(applied.written == ["bridgeSpeed", "device.spaceMouseEnterprise.key.esc", "focus.spaceMouseEnterprise.part.cap", "mode"])
        let after = Self.domain(name)
        var expected = current
        expected["mode"] = "own"; expected["bridgeSpeed"] = 1.5
        expected["device.spaceMouseEnterprise.key.esc"] = "none"
        expected["focus.spaceMouseEnterprise.part.cap"] = "io.tangencylabs.solidcraft"
        #expect(NSDictionary(dictionary: after).isEqual(to: expected), "\(after)")
        // The CadMouse, the status and window keys, another app's key and the format version are as they were.
        #expect(after["device.cadMouseProWireless.speed"] as? Double == 2 && after["someOtherApp.setting"] as? Int == 1)
        #expect(after[AppSettings.formatVersionKey] as? Int == 1)
    }

    @Test func blocksOnlyMergesIntoTheLibrary() throws {
        let mine = BuiltBlock(id: "b-mine", name: "Mine", action: .media(.next))
        let clash = BuiltBlock(id: "b-same", name: "Theirs", action: .media(.mute))
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        BuiltBlockLibrary.save([mine, BuiltBlock(id: "b-same", name: "Ours")], to: defaults)
        defaults.set("official", forKey: "mode")
        let incoming = try JSONSerialization.jsonObject(with: JSONEncoder().encode([clash, BuiltBlock(id: "b-new", name: "New")]))
        let checked = try Backup.read(Self.file(["blocks.built": incoming, "mode": "own"]))
        let plan = BackupPlan(checked, current: Self.domain(name), chosen: [.blocks])
        let blocks = plan.groups.first { $0.group == .blocks }!
        #expect(blocks.chosen && blocks.replaced == ["blocks.built"] && blocks.blocksRenamed.keys.sorted() == ["b-same"])
        let applied = try plan.apply(to: defaults, domain: name)
        let library = BuiltBlockLibrary.load(from: defaults)
        #expect(library.map(\.name) == ["Mine", "Ours", "Theirs", "New"])
        #expect(applied.blocksRenamed["b-same"] == library[2].id && library[2].id != "b-same")
        #expect(defaults.string(forKey: "mode") == "official")
    }

    @Test func bridgeAxesSurviveAsTheSameValue() throws {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        var axes = BridgeAxes.defaults
        axes.settings[.zoom] = BridgeAxisSetting(source: .y, invert: true, speed: 0.30000000000000004)
        axes.save(to: defaults, kind: .spaceMouseWireless, app: BridgeAxes.solidCraft)
        axes.save(to: defaults, kind: .spaceMouseEnterprise)
        let stored = Self.domain(name)
        let checked = try Backup.read(Self.make(stored).encoded())
        // In the file the table is the list that alternates names and settings, in the movements' order.
        let text = String(decoding: Self.make(stored).encoded(), as: UTF8.self)
        #expect(text.contains("\"device.spaceMouseEnterprise.bridgeAxes\": {\"settings\":[\"panX\","))

        let (target, targetName) = Self.scratch()
        defer { target.removePersistentDomain(forName: targetName) }
        try BackupPlan(checked, current: [:]).apply(to: target, domain: targetName)
        #expect(BridgeAxes.load(from: target, kind: .spaceMouseEnterprise) == axes)
        #expect(BridgeAxes.load(from: target, kind: .spaceMouseWireless, app: BridgeAxes.solidCraft) == axes)
        // A second export equals the first, to the byte.
        #expect(Self.make(Self.domain(targetName)).encoded() == Self.make(stored).encoded())
    }

    @Test func applyRefusesAStalePlanAndWritesNothing() throws {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("official", forKey: "mode")
        let plan = BackupPlan(try Backup.read(Self.file(["mode": "own", "navBridge": false])), current: Self.domain(name))
        defaults.set(true, forKey: "scrollInverted")                               // changed after the plan was made
        #expect(throws: BackupPlan.ApplyError.stale("scrollInverted")) { try plan.apply(to: defaults, domain: name) }
        #expect(defaults.string(forKey: "mode") == "official" && defaults.object(forKey: "navBridge") == nil)
        // A window or status key changing does not matter.
        let fresh = BackupPlan(try Backup.read(Self.file(["mode": "own"])), current: Self.domain(name))
        defaults.set("x", forKey: "ui.enterpriseTab")
        try fresh.apply(to: defaults, domain: name)
        #expect(defaults.string(forKey: "mode") == "own" && defaults.string(forKey: "ui.enterpriseTab") == "x")
    }

    @Test func recipesAreListedForApprovalAndNotWrittenToTheDefaults() throws {
        let checked = try Backup.read(Self.example)
        let id = "com.example.robotarm-recipe"
        let hash = checked.backup.recipes.first { $0.id == id }!.sha256
        let plan = BackupPlan(checked, current: [:], approved: [id: hash])
        #expect(plan.groups.first { $0.group == .recipe(id) }?.recipe == .same)
        #expect(BackupPlan(checked, current: [:], approved: [id: String(repeating: "0", count: 64)])
                .groups.first { $0.group == .recipe(id) }?.recipe == .update)
        #expect(BackupPlan(checked, current: [:]).groups.first { $0.group == .recipe(id) }?.recipe == .new)
        let none = plan.choosing([.general])
        #expect(none.recipesToApprove.isEmpty && none.shortcuts == nil)
        #expect(plan.writes.keys.allSatisfy { $0 != AppSettings.recipesApprovedKey })
    }

    // MARK: Files of released versions

    @Test func theExampleFileLoads() throws {
        let checked = try Backup.read(Self.example)
        let raw = (try JSONSerialization.jsonObject(with: Self.example) as! [String: Any])["settings"] as! [String: Any]
        #expect(checked.backup.created == Self.when && checked.backup.reason == .export && checked.backup.appVersion == "0.2.0")
        #expect(checked.backup.recipes.map(\.id).contains("com.example.robotarm-recipe"))
        #expect(checked.backup.shortcuts == "{\n  \"claude.copy\": \"cmd+shift+c\"\n}\n")
        // Left out until B9 lands: the icon set (kind `icons`). The context's layout imports.
        let allowed: [Backup.LeftOutReason: String] = [.newerRecipe: "recipes[1]"]
        #expect(checked.backup.settings["layout.spaceMouseEnterprise.com.example.robotarm@teach"] != nil)
        for leftOut in checked.leftOut { #expect(allowed[leftOut.reason] == leftOut.path, "\(leftOut)") }
        #expect(checked.backup.settings.count + checked.counts.filter { $0.key != .newerRecipe }.values.reduce(0, +) == raw.count)
        #expect(checked.backup.recipes.count + (checked.counts[.newerRecipe] ?? 0) == 2)
        #expect(checked.backup.settings["device.spaceMouseWireless.bridgeAxes"] != nil)
        #expect(checked.sensitivePoints.contains { $0.subject == .device("spaceMouseEnterprise") })
        // It applies to empty settings.
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        try BackupPlan(checked, current: [:]).apply(to: defaults, domain: name)
        #expect(defaults.string(forKey: "mode") == "own" && AppSettings(defaults: defaults).recipesRemoved["com.example.old-tools"] != nil)
        #expect(defaults.object(forKey: AppSettings.formatVersionKey) == nil)
        // The context layout is one the app reads (F8).
        let contexts = LayoutStore.contextLayouts(in: defaults, device: "spaceMouseEnterprise")
        #expect(contexts.map(\.id) == ["com.example.robotarm@teach"] && contexts.first?.context == "teach")
    }

    @Test func aBackupOfVersion010SettingsImports() throws {
        let folder = Self.fixtures.appendingPathComponent("upgrade/0.1.0")
        let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: folder.appendingPathComponent("defaults.plist")),
                                                                format: nil) as! [String: Any]
        let shortcuts = try String(contentsOf: folder.appendingPathComponent("Application Support/OpenOrbital/shortcuts.json"), encoding: .utf8)
        let backup = Self.make(values, files: ["shortcuts.json": shortcuts])
        #expect(Set(backup.settings.keys) == ["mode", "scrollInverted", "usageWindow", "ledAttention", "showSessions"])
        let checked = try Backup.read(backup.encoded())
        #expect(checked.leftOut.isEmpty && checked.backup == backup)
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let plan = BackupPlan(checked, current: [:])
        #expect(plan.shortcuts == shortcuts && plan.presentGroups == [.general, .shortcuts])
        try plan.apply(to: defaults, domain: name)
        var expected = values
        expected["setupShown"] = nil
        #expect(NSDictionary(dictionary: Self.domain(name)).isEqual(to: expected))
    }

    // MARK: Fuzzing

    /// SplitMix64: the same numbers on every run.
    struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(max(n, 1))) }
    }

    enum Step { case key(String), index(Int) }

    static func paths(_ value: Any, _ prefix: [Step] = []) -> [[Step]] {
        var out = [prefix]
        if let object = value as? [String: Any] {
            for key in object.keys.sorted() { out += paths(object[key]!, prefix + [.key(key)]) }
        } else if let list = value as? [Any] {
            for (index, item) in list.enumerated() { out += paths(item, prefix + [.index(index)]) }
        }
        return out
    }

    /// The value at `path` replaced by `change`'s result; nil deletes it.
    static func changing(_ value: Any, at path: ArraySlice<Step>, _ change: (Any) -> Any?) -> Any? {
        guard let step = path.first else { return change(value) }
        switch step {
        case .key(let key):
            guard var object = value as? [String: Any], let inner = object[key] else { return value }
            object[key] = changing(inner, at: path.dropFirst(), change)
            return object
        case .index(let index):
            guard var list = value as? [Any], list.indices.contains(index) else { return value }
            if let new = changing(list[index], at: path.dropFirst(), change) { list[index] = new } else { list.remove(at: index) }
            return list
        }
    }

    /// Recomputes every recipe's hash, so a mutated recipe reaches the validator instead of stopping at the hash check.
    static func rehashed(_ tree: Any) -> Any {
        guard var root = tree as? [String: Any], let recipes = root["recipes"] as? [Any] else { return tree }
        root["recipes"] = recipes.map { item -> Any in
            guard var entry = item as? [String: Any], let text = entry["text"] as? String else { return item }
            entry["sha256"] = Backup.sha256(Data(text.utf8))
            return entry
        }
        return root
    }

    /// One change to the raw text: a key twice, a byte order mark, an escape, a null, an extra field, a flipped bit, a cut.
    static func mutateBytes(_ data: Data, _ random: inout Random) -> Data {
        var bytes = [UInt8](data)
        guard !bytes.isEmpty else { return data }
        let objectStarts = bytes.indices.filter { bytes[$0] == 0x7B }
        let quotes = bytes.indices.filter { bytes[$0] == 0x22 }
        switch random.below(8) {
        case 0:                                                                  // a key twice: repeat the first member of an object
            guard let open = objectStarts.randomElement(using: &random), let colon = bytes[open...].firstIndex(of: 0x3A),
                  let comma = bytes[colon...].firstIndex(where: { $0 == 0x2C || $0 == 0x7D }), bytes[comma] == 0x2C else { break }
            bytes.insert(contentsOf: bytes[(open + 1)...comma], at: open + 1)
        case 1: bytes.insert(contentsOf: [0xEF, 0xBB, 0xBF], at: 0)              // a byte order mark
        case 2:                                                                  // an escape for a letter inside a string
            guard let quote = quotes.randomElement(using: &random), quote + 1 < bytes.count,
                  (0x61...0x7A).contains(bytes[quote + 1]) else { break }
            let letter = bytes[quote + 1]
            bytes.replaceSubrange((quote + 1)...(quote + 1), with: Array(String(format: "\\u%04x", letter).utf8))
        case 3, 4:                                                               // an extra field, often null, at any depth
            guard let open = objectStarts.randomElement(using: &random) else { break }
            let values = ["null", "{\"x\":null}", "[null]", "\"key:cmd+v@com.apple.Terminal\"", "1e400", "{}"]
            bytes.insert(contentsOf: Array("\"zz\(random.below(9))\":\(values[random.below(values.count)]),".utf8), at: open + 1)
        case 5: bytes[random.below(bytes.count)] ^= UInt8(1 << random.below(8))   // one bit
        case 6: bytes.append(contentsOf: Array(" x".utf8))                     // trailing content
        default: bytes.removeLast(random.below(min(bytes.count, 40)))          // cut
        }
        return Data(bytes)
    }

    @Test func mutatedExamplesNeverCrashAndKeepTheInvariants() throws {
        var random = Random(state: 0x0B5E_55ED)
        let original = try JSONSerialization.jsonObject(with: Self.example)
        let allPaths = Self.paths(original)
        let others: [Any] = [0, -1, 1.5, true, false, "", "x", [Any](), [String: Any](), NSNull(), 1e300, "open:file:///etc/passwd",
                             "key:cmd+v@com.apple.Terminal", ["kind": "action", "keys": [1]], "\u{202E}", ["deep": [["x": NSNull()]]]]
        var accepted = 0, refused = 0
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        for _ in 0..<1_500 {
            // One pool per round: the parser's objects go at once, so the run's memory stays flat (a test in
            // RecipeApprovalReviewTests measures the whole process).
            try autoreleasepool {
                var tree: Any = original
                for _ in 0..<random.below(3) {
                    let path = allPaths[random.below(allPaths.count)]
                    let operation = random.below(5)
                    tree = Self.changing(tree, at: path[...]) { value in
                        switch operation {
                        case 0: return nil                                                   // delete a field
                        case 1: return others[random.below(others.count)]                    // change a type
                        case 2:                                                              // lengthen a string
                            guard let text = value as? String else { return value }
                            let times = random.below(50) == 0 ? 500 + random.below(1_000) : 1 + random.below(40)
                            return String(repeating: text.isEmpty ? "a" : String(text.prefix(200)), count: times)
                        case 3: return (0..<(10 + random.below(30))).reduce(value) { inner, _ in [inner] }   // nest deeply
                        default:                                                             // an extra field
                            guard var object = value as? [String: Any] else { return value }
                            object["zz\(random.below(9))"] = others[random.below(others.count)]
                            return object
                        }
                    } ?? [String: Any]()
                }
                tree = Self.rehashed(tree)
                guard JSONSerialization.isValidJSONObject(tree), var data = try? JSONSerialization.data(withJSONObject: tree) else { return }
                if random.below(3) == 0 { data = Self.mutateBytes(data, &random) }
                do {
                    let checked = try Backup.read(data)
                    accepted += 1
                    // Invariants: only stored keys of the right type, never one of group `.recipes`; recipes that hash and
                    // validate, once each; left-out sentences cleaned and short; risky points first; a second read of what the
                    // import keeps gives it back whole.
                    for (key, value) in checked.backup.settings {
                        guard case .ok(_, let group) = StoredKeys.check(key, value.storedValue) else { Issue.record("\(key)"); continue }
                        #expect(group != .recipes && BackupPlan.isPropertyList(value.storedValue))
                    }
                    #expect(Set(checked.backup.recipes.map(\.id)).count == checked.backup.recipes.count)
                    for recipe in checked.backup.recipes {
                        #expect(Backup.sha256(Data(recipe.text.utf8)) == recipe.sha256)
                        #expect((try? RecipeValidator.read(Data(recipe.text.utf8), source: .user))?.id == recipe.id)
                    }
                    for leftOut in checked.leftOut {
                        #expect(!RecipeText.sentenceBreaksRule(leftOut.sentence) && leftOut.sentence.unicodeScalars.count < 600)
                        #expect(leftOut.path.unicodeScalars.count < 200)
                    }
                    #expect(checked.sensitivePoints.map(\.severity) == checked.sensitivePoints.map(\.severity).sorted())
                    let again = try Backup.read(checked.backup.encoded())
                    #expect(again.backup == checked.backup && again.leftOut.allSatisfy { $0.reason == .newerRecipe || $0.reason == .deviceRecipe })
                    // Apply every accepted result to scratch settings: only stored keys, only property lists, no crash.
                    defaults.removePersistentDomain(forName: name)
                    let plan = BackupPlan(checked, current: [:])
                    #expect(plan.writes.keys.allSatisfy { $0 != AppSettings.formatVersionKey && StoredKeys.setting(for: $0) != nil })
                    try plan.apply(to: defaults, domain: name)
                    for (key, value) in Self.domain(name) {
                        guard case .ok = StoredKeys.check(key, value) else { Issue.record("wrote \(key)"); continue }
                    }
                } catch let error as BackupError {
                    refused += 1
                    #expect(!RecipeText.sentenceBreaksRule(error.description) && error.description.unicodeScalars.count < 600)
                }
            }
        }
        #expect(accepted > 100 && refused > 100, "accepted \(accepted), refused \(refused)")
    }
}
