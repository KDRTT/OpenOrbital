import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
import OpenOrbitalDrawing

/// A layout file for tests, as JSON, changed per test.
enum LayoutFixture {
    static let device = "spaceMouseEnterprise"
    static let known = LayoutValidator.KnownNames(commands: ["claude.newchat"], layers: ["claude"], blockKinds: ["music.nowPlaying"])

    static var built: [String: Any] { [
        "id": "b-build", "name": "Build", "app": "com.apple.dt.Xcode", "size": 1,
        "icon": ["source": "line:hammer", "weight": "regular", "size": 24, "colour": "#4C9BF5"],
        "text": ["label": "Build", "size": "medium", "bold": true, "place": "below", "colour": "#FFFFFF"],
        "tile": ["background": "#12233F", "outline": 2, "outlineColour": "#4C9BF5", "corners": 8],
        "behaviour": ["action": "key:cmd+b@front", "pressed": "fill", "active": "appInFront"],
    ] }

    static var base: [String: Any] {
        ["format": "openorbital.layout", "version": 1, "name": "Xcode", "app": "com.apple.dt.Xcode", "device": device,
         "blocks": [["kind": "action", "keys": [1], "actions": ["1": "media:mute"], "labels": ["1": "Mute"]],
                    ["kind": "built", "keys": [2, 3], "built": built],
                    ["kind": "music.nowPlaying", "keys": [4, 5, 6]]],
         "keys": ["esc": "key:escape@front"],
         "builtBlocks": [built]]
    }

    static func data(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    static func read(_ object: [String: Any]) throws -> ValidatedLayout {
        try LayoutValidator.read(data(object), device: device, known: known)
    }

    static func read(json: String) throws -> ValidatedLayout {
        try LayoutValidator.read(Data(json.utf8), device: device, known: known)
    }

    /// The refusal of the base layout after `change`, nil when it reads.
    static func error(_ change: (inout [String: Any]) -> Void) -> LayoutFile.ReadError? {
        var object = base
        change(&object)
        do { _ = try read(object); return nil } catch let error as LayoutFile.ReadError { return error } catch { return nil }
    }

    /// The base layout's first block (an action block on key 1), changed.
    static func block(_ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
        { object in
            var blocks = object["blocks"] as! [[String: Any]]
            change(&blocks[0])
            object["blocks"] = blocks
        }
    }

    /// The base layout's built block in the list, changed in one group (`icon`, `text`, `tile`, `behaviour`) or at the top.
    static func builtBlock(_ group: String?, _ key: String, _ value: Any) -> (inout [String: Any]) -> Void {
        { object in
            var list = object["builtBlocks"] as! [[String: Any]]
            if let group { var inner = list[0][group] as! [String: Any]; inner[key] = value; list[0][group] = inner }
            else { list[0][key] = value }
            object["builtBlocks"] = list
        }
    }

    static func sideKey(_ action: String) -> (inout [String: Any]) -> Void { { $0["keys"] = ["esc": action] } }
}

/// Step B5a (docs/history/DESIGN-stage-B.md 11.2): layouts from outside pass the recipe validator's checks; stored layouts are
/// never refused.
struct LayoutValidatorTests {
    typealias L = LayoutFixture

    @Test func aValidLayoutReadsAsTheFileTheAppWrites() throws {
        let read = try L.read(L.base)
        let decoded = try JSONDecoder().decode(LayoutFile.self, from: L.data(L.base))
        #expect(read.file == decoded)
        #expect(read.sensitivePoints.isEmpty && read.unavailable.isEmpty)
        // And through LayoutFile.read, the one every caller uses.
        #expect(try LayoutFile.read(L.data(L.base), device: L.device) == decoded)
    }

    @Test func theFileIsRefusedWhole() {
        // At most 256 KB: a 2 MB label never reaches the parser.
        let big = L.error(L.block { $0["labels"] = ["1": String(repeating: "A", count: 2 * 1024 * 1024)] })
        #expect(big?.code == "too-big" && big?.path == nil)
        #expect(big?.description.hasPrefix("This layout is 20") == true)
        #expect(big?.description.hasSuffix(" KB; a layout file may be at most 256 KB.") == true)
        #expect(throws: LayoutFile.ReadError.refused(.notUTF8)) { try LayoutValidator.read(Data([0xFF, 0xFE]), device: L.device) }
        #expect(throws: LayoutFile.ReadError.refused(.notJSON)) { try L.read(json: "[1]") }
        let deep = String(repeating: "[", count: 17) + String(repeating: "]", count: 17)
        #expect(throws: LayoutFile.ReadError.refused(.tooDeep)) {
            try L.read(json: #"{"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise","x":"# + deep + "}")
        }
        #expect(L.error { $0["format"] = "openorbital.recipe" } == .notALayout)
        // Version 2 is read since 2026-12-20 (several screens of one app); the next one is newer.
        #expect(L.error { $0["version"] = 3 } == .newerVersion(3))
        #expect(L.error { $0["version"] = 0 } == .refused(.badValue("version", "0")))
        #expect(L.error { $0["version"] = "1" } == .refused(.wrongType("version")))
        #expect(throws: LayoutFile.ReadError.refused(.wrongType("version"))) {
            try L.read(json: #"{"format":"openorbital.layout","version":1.0,"device":"spaceMouseEnterprise"}"#)
        }
        #expect(L.error { $0["device"] = "cadMouseProWireless" } == .otherDevice("cadMouseProWireless"))
        #expect(L.error { $0["device"] = 3 } == .refused(.wrongType("device")))
        #expect(L.error { $0["device"] = "Space Mouse" } == .refused(.badValue("device", "Space Mouse")))
    }

    @Test func nameAndAppFollowTheTextRuleAndPatterns() {
        #expect(L.error { $0["name"] = String(repeating: "x", count: 81) } == .refused(.textLength("name", min: 0, max: 80)))
        #expect(L.error { $0["name"] = "Xcode\u{202E}edoc" } == .refused(.badCharacter("name")))
        #expect(L.error { $0["name"] = "" } == nil)
        #expect(L.error { $0["app"] = "com.apple/Xcode" } == .refused(.badValue("app", "com.apple/Xcode")))
        #expect(L.error { $0.removeValue(forKey: "app") } == nil)
        // A context only with an app, in its pattern.
        #expect(L.error { $0["context"] = "teach" } == nil)
        #expect(L.error { $0["context"] = "Teach" } == .refused(.badValue("context", "Teach")))
        #expect(L.error { $0["context"] = "teach"; $0.removeValue(forKey: "app") } == .refused(.missing("app")))
    }

    /// The settings' link field stores only what a layout may hold: the scheme in lower case, ASCII, at most 200 in all.
    @Test func theLinkFieldFollowsTheLinkRule() {
        #expect(LayoutValidator.linkForField(" HTTPS://Example.com/A ") == "https://Example.com/A")
        #expect(LayoutValidator.linkForField("Mailto:someone@example.com") == "mailto:someone@example.com")
        #expect(LayoutValidator.linkForField("https://" + String(repeating: "a", count: 187)) != nil)        // open: + 195
        #expect(LayoutValidator.linkForField("https://" + String(repeating: "a", count: 188)) == nil)
        for bad in ["https://exämple.com", "ftp://example.com", "javascript:alert(1)", "example.com", "https://a b", "https://x\u{202E}"] {
            #expect(LayoutValidator.linkForField(bad) == nil, "\(bad)")
        }
    }

    @Test func blocksHaveKnownShapesOnFreeKeys() {
        #expect(L.error { $0["blocks"] = Array(repeating: ["kind": "action", "keys": [1]], count: 65) } == .refused(.tooMany("blocks", max: 64)))
        #expect(L.error(L.block { $0["kind"] = "claude chats" }) == .refused(.badValue("blocks[0].kind", "claude chats")))
        #expect(L.error(L.block { $0["keys"] = [13] }) == .refused(.badValue("blocks[0].keys[0]", "13")))
        #expect(L.error(L.block { $0["keys"] = [0] }) == .refused(.badValue("blocks[0].keys[0]", "0")))
        #expect(L.error(L.block { $0["keys"] = ["1"] }) == .refused(.wrongType("blocks[0].keys[0]")))
        #expect(L.error(L.block { $0["keys"] = [1, 3]; $0["actions"] = nil; $0["labels"] = nil })?.code == "bad-block-keys")
        // A key number as written: 1.5 and 1.0 are not integers.
        for number in ["1.5", "1.0", "1e0"] {
            #expect(throws: LayoutFile.ReadError.refused(.wrongType("blocks[0].keys[0]"))) {
                try L.read(json: #"{"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise","blocks":[{"kind":"action","keys":["# + number + #"]}]}"#)
            }
        }
        // Two blocks on one key.
        let overlap = L.error { $0["blocks"] = [["kind": "action", "keys": [1]], ["kind": "music.nowPlaying", "keys": [1, 2, 3]]] }
        #expect(overlap == .refused(.badBlockKeys(at: "blocks[1].keys", reason: "key 1 is already another block's")))
        // A key's action or label only on the block's own keys.
        #expect(L.error(L.block { $0["actions"] = ["2": "media:mute"] })?.path == "blocks[0].actions")
        #expect(L.error(L.block { $0["labels"] = ["01": "Mute"] })?.path == "blocks[0].labels")
        #expect(L.error(L.block { $0["actions"] = ["1": 3] }) == .refused(.wrongType("blocks[0].actions.1")))
    }

    @Test func labelsAreShortTextUnderTheRule() {
        #expect(L.error(L.block { $0["labels"] = ["1": String(repeating: "x", count: 25)] })
                == .refused(.textLength("blocks[0].labels.1", min: 1, max: 24)))
        #expect(L.error(L.block { $0["labels"] = ["1": ""] }) == .refused(.textLength("blocks[0].labels.1", min: 1, max: 24)))
        for bad in ["\u{202E}", "\u{2028}", "\u{200B}", "\u{0007}"] {
            #expect(L.error(L.block { $0["labels"] = ["1": "Mu" + bad + "te"] }) == .refused(.badCharacter("blocks[0].labels.1")))
        }
    }

    @Test func sideKeysHaveDeviceKeyNames() {
        #expect(L.error { $0["keys"] = ["Esc": "none"] } == .refused(.badValue("keys", "Esc")))
        #expect(L.error { $0["keys"] = ["1": "none"] } == .refused(.badValue("keys", "1")))
        let many = Dictionary(uniqueKeysWithValues: (0...128).map { ("k\($0)", "none" as Any) })
        #expect(L.error { $0["keys"] = many } == .refused(.tooMany("keys", max: 128)))
        #expect(L.error { $0["keys"] = ["esc": "builtin"] } == nil)
    }

    @Test func actionsFollowTheRecipeRulesWithTheLayoutsLinks() {
        func refusal(_ action: String) -> String? { L.error(L.sideKey(action))?.code }
        for good in ["none", "builtin", "command:claude.newchat", "key:cmd+k@front", "key:return@com.apple.Terminal", "media:playPause",
                     "system:lockMac", "layer:claude", "open:https://example.com/a?b=c", "open:http://example.com",
                     "open:mailto:someone@example.com", "open:com.apple.Safari"] {
            #expect(refusal(good) == nil, "\(good)")
        }
        for bad in ["open:javascript:alert(1)", "open:file:///etc/passwd", "open:ftp://example.com", "open:x-apple.systempreferences:x",
                    "open:HTTPS://example.com", "open:https://exämple.com", "open:https://", "open:mailto:", "open:http://a b.com"] {
            #expect(refusal(bad) == "bad-open", "\(bad)")
        }
        for bad in ["key:CMD+K@front", "key:cmd+hyper@front", "key:cmd+k@com.apple/Terminal", "key:cmd+k@", "command:claude newchat",
                    "layer:a b", "media:louder", "system:reboot", "provider", "provider:send", "type:rm -rf ~", "frobnicate"] {
            #expect(refusal(bad) == "bad-run", "\(bad)")
        }
        #expect(L.error(L.sideKey("open:https://example.com/" + String(repeating: "a", count: 200)))
                == .refused(.textLength("keys.esc", min: 1, max: 200)))
        #expect(L.error(L.sideKey("key:cmd+k@front\u{202E}")) == .refused(.badCharacter("keys.esc")))
    }

    /// The link check is shared: a recipe's `open:` also refuses non-ASCII (docs/history/DESIGN-stage-B.md 9, B1) and upper-case schemes.
    @Test func recipesShareTheLinkCheck() {
        typealias F = RecipeFixture
        #expect(F.error(F.command(["run": "open:https://exämple.com"])) == .badOpen("https://exämple.com", at: "commands[0].run"))
        #expect(F.error(F.command(["run": "open:HTTPS://example.com"]))?.code == "bad-open")
        #expect(F.error(F.command(["run": "open:http://example.com"]))?.code == "bad-open")
        #expect(F.error(F.command(["run": "open:mailto:a@example.com"]))?.code == "bad-open")
        #expect(F.error(F.command(["run": "open:https://xn--exmple-cua.com/a"])) == nil)
    }

    @Test func builtBlocksAreInRange() {
        func refusal(_ group: String?, _ key: String, _ value: Any) -> LayoutFile.ReadError? { L.error(L.builtBlock(group, key, value)) }
        #expect(refusal(nil, "id", "build") == .refused(.badValue("builtBlocks[0].id", "build")))
        #expect(refusal(nil, "id", "b-" + String(repeating: "a", count: 17))?.code == "bad-value")
        #expect(refusal(nil, "name", String(repeating: "x", count: 41)) == .refused(.textLength("builtBlocks[0].name", min: 1, max: 40)))
        #expect(refusal(nil, "name", "") == .refused(.textLength("builtBlocks[0].name", min: 1, max: 40)))
        // A direction override in a block's name.
        #expect(refusal(nil, "name", "Build\u{202E}dliub") == .refused(.badCharacter("builtBlocks[0].name")))
        #expect(refusal(nil, "app", "not a bundle") == .refused(.badValue("builtBlocks[0].app", "not a bundle")))
        #expect(refusal(nil, "size", 4) == .refused(.badValue("builtBlocks[0].size", "4")))
        #expect(refusal("icon", "source", "letters:ABCD") == .refused(.textLength("builtBlocks[0].icon.source", min: 1, max: 3)))
        #expect(refusal("icon", "source", "letters:") == .refused(.textLength("builtBlocks[0].icon.source", min: 1, max: 3)))
        #expect(refusal("icon", "source", "letters:A\u{200B}") == .refused(.badCharacter("builtBlocks[0].icon.source")))
        #expect(refusal("icon", "source", "line:Hammer")?.code == "bad-value")
        #expect(refusal("icon", "source", "line:../x")?.code == "bad-value")
        #expect(refusal("icon", "source", "svg:<path/>")?.code == "bad-value")
        #expect(refusal("icon", "source", "line:cad.fillet") == nil)                 // an added set's icon (5.3)
        #expect(refusal("icon", "weight", "heavy") == .refused(.badValue("builtBlocks[0].icon.weight", "heavy")))
        #expect(refusal("icon", "size", 50) == .refused(.badValue("builtBlocks[0].icon.size", "50")))
        #expect(refusal("icon", "size", 11) == .refused(.badValue("builtBlocks[0].icon.size", "11")))
        #expect(refusal("icon", "size", 24.5) == nil)                                     // a number, as the contract says
        #expect(refusal("icon", "size", true) == .refused(.wrongType("builtBlocks[0].icon.size")))
        #expect(refusal("icon", "size", "24") == .refused(.wrongType("builtBlocks[0].icon.size")))
        #expect(refusal("tile", "corners", -1) == .refused(.badValue("builtBlocks[0].tile.corners", "-1")))
        #expect(refusal("icon", "colour", "#12345") == .refused(.badValue("builtBlocks[0].icon.colour", "#12345")))
        #expect(refusal("icon", "colour", "4C9BF5") == .refused(.badValue("builtBlocks[0].icon.colour", "4C9BF5")))
        #expect(refusal("text", "label", String(repeating: "x", count: 25)) == .refused(.textLength("builtBlocks[0].text.label", min: 0, max: 24)))
        #expect(refusal("text", "bold", "yes") == .refused(.wrongType("builtBlocks[0].text.bold")))
        #expect(refusal("text", "place", "above")?.code == "bad-value")
        #expect(refusal("tile", "outline", 4) == .refused(.badValue("builtBlocks[0].tile.outline", "4")))
        #expect(refusal("tile", "corners", 17) == .refused(.badValue("builtBlocks[0].tile.corners", "17")))
        #expect(refusal("behaviour", "action", "open:ftp://x")?.code == "bad-open")
        #expect(refusal("behaviour", "pressed", "glow")?.code == "bad-value")
        #expect(refusal("behaviour", "active", "always")?.code == "bad-value")
        #expect(L.error { $0["builtBlocks"] = [L.built, L.built] } == .refused(.duplicate("b-build", at: "builtBlocks[1].id")))
        #expect(L.error { $0["builtBlocks"] = Array(repeating: L.built, count: 201) } == .refused(.tooMany("builtBlocks", max: 200)))
        // A block of kind `built` carries its definition, on 1 to 3 keys; no other kind carries one.
        #expect(L.error(L.block { $0["kind"] = "built"; $0["labels"] = nil; $0["actions"] = nil }) == .refused(.missing("blocks[0].built")))
        #expect(L.error { $0["blocks"] = [["kind": "built", "keys": [1, 2, 3, 7, 8, 9], "built": L.built]] }?.code == "bad-block-keys")
        #expect(L.error(L.block { $0["built"] = L.built })?.code == "bad-block-keys")
        // The screen's copy is checked as the list's is.
        var inner = L.built; inner["name"] = "B\u{202E}"
        #expect(L.error { $0["blocks"] = [["kind": "built", "keys": [1], "built": inner]] } == .refused(.badCharacter("blocks[0].built.name")))
    }

    @Test func refusalsSayLayoutAndQuoteLittle() throws {
        let long = String(repeating: "Z", count: 5_000)
        let error = try #require(L.error(L.sideKey("open:" + "\u{202E}" + long.prefix(150))))
        #expect(error.code == "bad-character" && error.path == "keys.esc")
        let refused = try #require(L.error(L.sideKey("open:ftp://" + long.prefix(150))))
        #expect(refused.description.hasPrefix("The layout's keys.esc opens “ftp://ZZZ"))
        #expect(refused.description.hasSuffix("only an https, http or mailto link or an app's bundle id may be opened."))
        #expect(!refused.description.contains(String(repeating: "Z", count: RecipeText.quoteLimit)))
        let device = try #require(L.error { $0["device"] = "x\u{202E}" + long })
        #expect(!RecipeText.breaksRule(device.description) && device.description.count < 100)
        #expect(LayoutFile.ReadError.notALayout.code == "not-a-layout" && LayoutFile.ReadError.otherDevice("x").path == "device")
    }

    @Test func sensitivePointsComeFromTheRecipesFunction() throws {
        func points(_ action: String) throws -> [SensitivePoint] { try L.read(L.base.merging(["keys": ["esc": action]]) { $1 }).sensitivePoints }
        // A layout has no app of its own: a keystroke to any named app counts, also to the layout's app.
        #expect(try points("key:cmd+k@com.apple.Safari") == [.keystrokeToOtherApp(command: "key esc", keys: "cmd+k", target: "com.apple.Safari")])
        #expect(try points("key:cmd+b@com.apple.dt.Xcode") == [.keystrokeToOtherApp(command: "key esc", keys: "cmd+b", target: "com.apple.dt.Xcode")])
        #expect(try points("key:cmd+k@front").isEmpty)
        // A link carries its host and whether it is encrypted, from the parse that accepted it.
        #expect(try points("open:https://example.com/help") == [.opensLink(command: "key esc", link: "https://example.com/help", host: "example.com", encrypted: true)])
        #expect(try points("open:http://example.com:8080/x") == [.opensLink(command: "key esc", link: "http://example.com:8080/x", host: "example.com", encrypted: false)])
        #expect(try points("open:https://accounts.google.com.evil.example/") == [.opensLink(command: "key esc", link: "https://accounts.google.com.evil.example/", host: "accounts.google.com.evil.example", encrypted: true)])
        #expect(try points("open:https://xn--exmple-cua.com/") == [.opensLink(command: "key esc", link: "https://xn--exmple-cua.com/", host: "xn--exmple-cua.com", encrypted: true)])
        #expect(try points("open:mailto:someone@example.com") == [.startsEmail(command: "key esc", address: "someone@example.com")])
        #expect(try points("open:com.apple.Music") == [.opens(command: "key esc", thing: "com.apple.Music")])
        #expect(try points("open:http://example.com")[0].description == "key esc opens a web page on example.com without encryption.")
        #expect(try points("system:handBack") == [.systemAction(command: "key esc", action: .handBack)])
        // On a display key, and a built block counted once (on the screen, not again from the list).
        var built = L.built; built["behaviour"] = ["action": "system:lockMac"]
        let read = try L.read(L.base.merging(["blocks": [["kind": "built", "keys": [1, 2], "built": built],
                                                          ["kind": "action", "keys": [3], "actions": ["3": "open:https://example.com"]]],
                                              "builtBlocks": [built], "keys": [:]]) { $1 })
        #expect(read.sensitivePoints == [.systemAction(command: "key 1", action: .lockMac), .opensLink(command: "key 3", link: "https://example.com", host: "example.com", encrypted: true)])
        // A built block of the list that is not on the screen still counts: it joins the user's library.
        let library = try L.read(L.base.merging(["blocks": [], "builtBlocks": [built], "keys": [:]]) { $1 })
        #expect(library.sensitivePoints == [.systemAction(command: "block b-build", action: .lockMac)])
    }

    @Test func unknownCommandsLayersAndBlocksLoadAsUnavailable() throws {
        let read = try L.read(L.base.merging([
            "blocks": [["kind": "action", "keys": [1], "actions": ["1": "command:robot.home"]], ["kind": "robot.arm", "keys": [2]]],
            "keys": ["esc": "layer:robot", "tab": "command:claude.newchat"]]) { $1 })
        #expect(read.file.blocks[0].actions[1] == .command("robot.home") && read.file.keys["esc"] == .showLayer("robot"))
        #expect(read.unavailable == [
            .init(path: "blocks[0].actions.1", action: .command("robot.home"), reason: .unknownCommand("robot.home")),
            .init(path: "blocks[1].kind", action: nil, reason: .unknownBlock("robot.arm")),
            .init(path: "keys.esc", action: .showLayer("robot"), reason: .unknownLayer("robot"))])
    }

    /// Stored layouts are never refused (docs/history/DESIGN-stage-B.md 11.2, `storedLayoutsStillLoad`): a dev build's layout with an
    /// `ftp:` link, an unknown command and an upper-case keystroke loads as before, and those keys are reported unavailable.
    @Test func storedLayoutsStillLoad() throws {
        let layout = Layout(id: "any", name: "Any Application", device: L.device,
                            blocks: [.action(.open("ftp://example.com"), key: 1), .action(.command("gone.cmd"), key: 2),
                                     .action(.open("http://example.com"), key: 3), .action(.keystroke("CMD+K", .frontApp), key: 4)],
                            keys: ["esc": .showLayer("claude")])
        let stored = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
        #expect(stored == layout)
        #expect(LayoutValidator.stored(stored, known: L.known) == [
            .init(path: "blocks[0].actions.1", action: .open("ftp://example.com"), reason: .refused(code: "bad-open")),
            .init(path: "blocks[1].actions.2", action: .command("gone.cmd"), reason: .unknownCommand("gone.cmd")),
            .init(path: "blocks[3].actions.4", action: .keystroke("CMD+K", .frontApp), reason: .refused(code: "bad-run"))])
        // The same in a file read as stored: kept, with its sensitive points.
        let file = LayoutFile(name: "Old", app: nil, device: L.device, blocks: stored.blocks, keys: stored.keys, builtBlocks: [])
        let read = try LayoutValidator.read(file.encoded(), device: L.device, mode: .stored, known: L.known)
        #expect(read.file == file && read.unavailable.count == 3)
        // A refused action never runs, so it is no sensitive point: it is unavailable.
        #expect(!read.sensitivePoints.contains { $0.description.contains("ftp") })
        #expect(read.sensitivePoints.contains(.opensLink(command: "key 3", link: "http://example.com", host: "example.com", encrypted: false)))
        #expect(throws: LayoutFile.ReadError.refused(.badOpen("ftp://example.com", at: "blocks[0].actions.1"))) {
            try LayoutValidator.read(file.encoded(), device: L.device, known: L.known)
        }
    }

    /// Everything the settings can put on a key or a screen (`ActionPicker`'s menu, the block library, the block editor)
    /// passes `.incoming` after a save: files the app writes always open again.
    @Test func everyEditorActionPassesTheLayoutValidator() throws {
        let device = L.device
        var actions: [Action] = [.nothing, .builtIn]
        let apps = ["com.apple.dt.Xcode", "com.apple.Terminal"] + ModuleCatalog.all.map(\.app)
        for module in ModuleCatalog.all {
            actions += module.commands.map { .command($0.id) }
            if let layer = module.layerID { actions.append(.showLayer(layer)) }
        }
        actions += MediaKey.allCases.map(Action.media) + SystemAction.allCases.map(Action.system)
        actions += apps.map(Action.open)
        // "Open a Link…" stores what its field accepts.
        for typed in ["https://example.com/a?b=c#d", "HTTP://example.com:8080/x", "mailto:someone@example.com",
                      "https://" + String(repeating: "a", count: 187)] {
            let link = try #require(LayoutValidator.linkForField(typed))
            actions.append(.open(link))
        }
        // The keystroke recorder: every key it can name, with every set of modifiers, to the app in front or a named app.
        var recorded = Set<String>()
        for code in Set(KeyShortcut.keyCodes.values) {
            for bits in 0..<16 {
                if let text = KeyShortcut.text(keyCode: code, modifiers: .init(rawValue: bits)) { recorded.insert(text) }
            }
        }
        #expect(recorded.count > 500)
        for text in recorded.sorted() { actions += [.keystroke(text, .frontApp), .keystroke(text, .app("com.apple.dt.Xcode"))] }

        // One saved file per action, on a display key with a long label and on a side key.
        let label = String(repeating: "👩‍👩‍👧", count: 9)
        #expect(DeviceLayouts.cleanLabel(label)!.unicodeScalars.count <= DeviceLayouts.labelLimit)
        for action in actions {
            var layouts = DeviceLayouts(device: device)
            layouts.setDisplayKey(1, to: action, label: label, in: .anyApp)
            layouts.setSideKey("esc", to: action, in: .anyApp)
            let data = try layouts.exportFile(.anyApp, name: "Any Application \u{200E}" + String(repeating: "x", count: 90)).encoded()
            do { _ = try LayoutValidator.read(data, device: device) } catch { Issue.record("\(action.text): \(error)") }
        }

        // The block library: every module block in every size, and built blocks in every look the editor offers.
        var layouts = DeviceLayouts(device: device)
        for module in ModuleCatalog.all { for block in module.blocks { for size in block.sizes {
            layouts.placeBlock(block.kind, size: size, at: 1, in: .anyApp)
            let data = try layouts.exportFile(.anyApp, name: module.name).encoded()
            do { _ = try LayoutValidator.read(data, device: device) } catch { Issue.record("\(block.kind) \(size): \(error)") }
        } } }
        var looks: [BuiltBlock] = []
        let icons: [BlockIcon] = [.none, .letters(RecipeText.fitted("ABCD", limit: LayoutValidator.lettersLimit)), .letters("👍")]
            + IconSet.lucide.icons.map { .line($0.name) }
        for (n, icon) in icons.enumerated() {
            var block = BuiltBlock(id: BuiltBlock.newID(), name: RecipeText.fitted(String(repeating: "Name ", count: 20), limit: LayoutValidator.builtNameLimit),
                                   app: n % 2 == 0 ? nil : "com.apple.dt.Xcode", size: n % 3 + 1, icon: icon,
                                   label: RecipeText.fitted("Label \u{200B}" + label, limit: BuiltBlock.labelLimit),
                                   action: actions[n % actions.count])
            block.iconWeight = LineWeight.allCases[n % 3]
            block.iconSize = Double(12 + 2 * (n % 17))
            block.iconColour = BlockColour.bright[n % 7]; block.textColour = BlockColour.bright[(n + 1) % 7]
            block.background = BlockColour.dark[n % 7]; block.outlineColour = BlockColour.bright[(n + 2) % 7]
            block.textSize = TextSize.allCases[n % 3]; block.textPlace = TextPlace.allCases[n % 3]; block.textBold = n % 2 == 0
            block.outline = n % 4; block.corners = Double(n % 17)
            block.pressedLook = PressedLook.allCases[n % 3]; block.activeWhen = ActiveWhen.allCases[n % 3]
            looks.append(block)
        }
        for chunk in stride(from: 0, to: looks.count, by: 150) {
            var screen = DeviceLayouts(device: device)
            let some = Array(looks[chunk..<min(chunk + 150, looks.count)])
            screen.placeBuilt(some[0], at: 7, in: .anyApp)
            var file = screen.exportFile(.anyApp, name: "Built")
            file.builtBlocks = some
            do { _ = try LayoutValidator.read(try file.encoded(), device: device) } catch { Issue.record("built blocks \(chunk): \(error)") }
        }
    }
}
