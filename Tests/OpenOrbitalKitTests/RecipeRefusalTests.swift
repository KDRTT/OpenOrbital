import Testing
import Foundation
@testable import OpenOrbitalCore

/// Task A6: the text rule refuses control, format and separator characters (except U+200C and U+200D), and a refusal
/// quotes at most 40 cleaned characters of the file, with a stable code and the field path beside the sentence.
struct RecipeRefusalTests {
    typealias F = RecipeFixture
    typealias D = DeviceFixture

    /// No refused character, and no run of more than `RecipeText.quoteLimit` characters of `text`.
    func isSafe(_ sentence: String, quoting text: String) -> Bool {
        !RecipeText.breaksRule(sentence) && !sentence.contains(String(text.prefix(RecipeText.quoteLimit + 1)))
    }

    @Test func theTextRuleRefusesSeparatorsAndFormatCharacters() {
        for bad in ["\u{2028}", "\u{2029}", "\u{00AD}", "\u{FEFF}", "\u{200B}", "\u{061C}", "\u{202E}", "\u{0007}"] {
            #expect(F.error { $0["name"] = "Robot" + bad + "arm" } == .badCharacter("name"), "\(bad.unicodeScalars.first!.value)")
            #expect(F.error(F.command(["label": "A" + bad])) == .badCharacter("commands[0].label"))
            #expect(D.error { $0["brand"] = "B" + bad } == .badCharacter("brand"))
            #expect(D.error(D.first("keys", ["label": "K" + bad])) == .badCharacter("keys[0].label"))
            #expect(D.error { $0["translations"] = ["nl": ["name": "N" + bad]] } == .badCharacter("translations.nl.name"))
        }
    }

    @Test func zeroWidthJoinersStayForPersianAndHindi() throws {
        let persian = "می\u{200C}خواهم"          // "I want", with the non-joiner Persian spelling needs
        let hindi = "क्\u{200D}ष"                  // a half form, with the joiner
        #expect(F.error { $0["name"] = persian } == nil)
        #expect(F.error(F.command(["label": hindi])) == nil)
        #expect(D.error { $0["translations"] = ["fa": ["name": persian], "hi": ["name": hindi]] } == nil)
        #expect(try D.read(D.base.merging(["brand": hindi]) { $1 }).device?.brand == hindi)
    }

    @Test func aLongBadIdIsQuotedCutAndWithItsCodeAndPath() throws {
        let id = String(repeating: "A", count: 10_000)
        let error = try #require(F.error { $0["id"] = id })
        #expect(error == .badID(id))
        #expect(error.code == "bad-id" && error.path == "id")
        #expect(isSafe(error.description, quoting: id))
        #expect(error.description.contains("“" + String(repeating: "A", count: 40) + "…”"))
    }

    @Test func aBadValueWithDirectionAndLineCharactersIsCleaned() throws {
        let value = "robot\u{202E}\u{2028}arm"
        let error = try #require(F.error { $0["module"] = value })
        #expect(error == .badValue("module", value) && error.code == "bad-value" && error.path == "module")
        #expect(!RecipeText.breaksRule(error.description))
        #expect(error.description.contains("“robot\u{FFFD}\u{FFFD}arm”"))
        // Inside a device's action and a block's keys as well.
        let action = try #require(D.error(D.first("pairs", ["run": "key:x" + String(repeating: "\u{2029}", count: 3)])))
        #expect(action.code == "bad-character" && action.path == "pairs[0].run" && !RecipeText.breaksRule(action.description))
    }

    @Test func everyQuotedFileTextIsCut() throws {
        let long = "x\u{202E}" + String(repeating: "y", count: 500)
        // The keys of a block: a size named by the file, a command id named by the file.
        let size = try #require(F.error(F.block(["keys": [long: ["robot.x"]]])))
        #expect(size.code == "bad-block-keys" && isSafe(size.description, quoting: long))
        let command = try #require(F.error { F.command([:])(&$0); F.block(["keys": ["3": ["robot.x", "robot.x", long]]])(&$0) })
        #expect(command.code == "bad-block-keys" && isSafe(command.description, quoting: long))
        // A device: an unknown key named by a pair, a translation key, a bad token in a path, a bad action.
        let pair = try #require(D.error(D.first("pairs", ["first": long])))
        #expect(pair.code == "bad-device" && isSafe(pair.description, quoting: long))
        let translation = try #require(D.error { $0["translations"] = ["nl": [long: "x"]] })
        #expect(translation.code == "bad-device" && isSafe(translation.description, quoting: long))
        // The language and the key together are one segment, cut to 40 characters (A6 review nit).
        #expect(translation.path == "translations." + RecipeText.excerpt("nl." + long))
        #expect(translation.path.map { !RecipeText.breaksRule($0) && $0.unicodeScalars.count == "translations.".count + 41 } == true)
        let token = try #require(D.error(D.drawing { $0["details"] = [["path": "M 1 2 " + long, "style": "fine"]] }))
        #expect(token.code == "bad-device" && isSafe(token.description, quoting: long))
        let action = try #require(D.error(D.first("pairs", ["run": "key:" + String(repeating: "q", count: 150)])))
        #expect(action.code == "bad-device" && isSafe(action.description, quoting: String(repeating: "q", count: 150)))
        for field in ["settingsKey", "driver"] {
            let error = try #require(D.error { $0[field] = long })
            #expect(error.path == field && isSafe(error.description, quoting: long))
        }
    }

    /// The path limit counts Unicode scalars: one letter with 500,000 combining marks is one character but far over 8,000.
    @Test func lengthLimitsCountUnicodeScalars() {
        let path = "M " + "a" + String(repeating: "\u{0301}", count: 500_000)
        #expect(D.error(D.drawing { $0["details"] = [["path": path, "style": "fine"]] })
                == .textLength("drawings[0].details[0].path", min: 1, max: 8000))
    }

    /// Callers key on the codes: they never change.
    @Test func refusalCodesNeverChange() {
        let errors: [RecipeError] = [
            .tooBig(bytes: 1), .notUTF8, .notJSON, .tooDeep, .notARecipe, .newerVersion(2), .unknownKind("x"), .missing("a"),
            .wrongType("a"), .badID("a"), .reservedID("a"), .badCharacter("a"), .textLength("a", min: 1, max: 2), .badValue("a", "b"),
            .tooMany("a", max: 1), .outsideModule("a", module: "b", at: "c"), .duplicate("a", at: "b"), .badRun("a", at: "b"),
            .badOpen("a", at: "b"), .needsProvider(at: "a"), .badBlockKeys(at: "a", reason: "b"), .alreadyLoaded("a", at: "b"),
            .reservedSettingsKey("a"), .readsKeyboardOrMouse("a"), .needsDriver("a", at: "b"), .wrongDevice(driver: "a", match: "b"),
            .badDevice("a", "b"), .appleDevice("a"), .badPath("a", "b"), .reservedPrefix("a"),
            .needsMotion(at: "a"), .unknownField("a"), .duplicateKey("a"), .readsProtectedDevice("a"),
            .unknownReplacement("a"), .replacementUsesProvider("a"),
            .replacementForOtherApp("a", builtInApp: "b", app: "c"), .replacementTeam("a"),
        ]
        #expect(errors.map(\.code) == [
            "too-big", "not-utf8", "not-json", "too-deep", "not-a-recipe", "newer-version", "unknown-kind", "missing",
            "wrong-type", "bad-id", "reserved-id", "bad-character", "text-length", "bad-value",
            "too-many", "outside-module", "duplicate", "bad-run",
            "bad-open", "needs-provider", "bad-block-keys", "already-loaded",
            "reserved-settings-key", "reads-keyboard-or-mouse", "needs-driver", "wrong-device",
            "bad-device", "apple-device", "bad-path", "reserved-prefix",
            "needs-motion", "unknown-field",                         // stage F
            "duplicate-key", "reads-protected-device",               // release review, 2026-12-20
            "unknown-replacement", "replacement-uses-provider",      // replacing a built-in recipe, 2026-12-20
            "unknown-replacement", "replacement-team",               // its security review, 2026-12-20
        ])
        #expect(errors.allSatisfy { $0.description.hasSuffix(".") })
        #expect(errors.filter { $0.path == nil }.map(\.code) == ["too-big", "not-utf8", "not-json", "too-deep", "not-a-recipe"])
    }

    @Test func excerptCutsAndCleans() {
        #expect(RecipeText.excerpt("abc") == "abc")
        #expect(RecipeText.excerpt(String(repeating: "a", count: 40)) == String(repeating: "a", count: 40))
        #expect(RecipeText.excerpt(String(repeating: "a", count: 41)) == String(repeating: "a", count: 40) + "…")
        #expect(RecipeText.excerpt("a\u{2028}b\u{200D}c") == "a\u{FFFD}b\u{200D}c")
    }
}

/// A2 review V4: numbers are integers as written; `10.0` and `6.4e2` are refused even though their value is whole.
struct RecipeIntegerTests {
    /// The fixture as JSON text with `old` replaced by `new` (a number written another way than the encoder writes it).
    func error(_ object: [String: Any], _ old: String, _ new: String) -> RecipeError? {
        let text = String(decoding: RecipeFixture.data(object), as: UTF8.self)
        #expect(text.contains(old), "\(old)")
        do { _ = try RecipeValidator.read(Data(text.replacingOccurrences(of: old, with: new).utf8), source: .user); return nil }
        catch { return error as? RecipeError }
    }

    @Test func numbersWrittenWithAFractionOrAnExponentAreRefused() throws {
        #expect(error(RecipeFixture.base, #""formatVersion":1"#, #""formatVersion":1"#) == nil)
        #expect(error(RecipeFixture.base, #""formatVersion":1"#, #""formatVersion":1.0"#) == .wrongType("formatVersion"))
        #expect(error(RecipeFixture.base, #""formatVersion":1"#, #""formatVersion":1e0"#) == .wrongType("formatVersion"))
        var blocks = RecipeFixture.base
        blocks["blocks"] = [["kind": "robot.b", "label": "B", "symbol": "b", "sizes": [1]]]
        #expect(error(blocks, #""sizes":[1]"#, #""sizes":[1.0]"#) == .wrongType("blocks[0].sizes[0]"))
        // A device: the first `"byte":n` of its input.
        let device = String(decoding: RecipeFixture.data(DeviceFixture.base), as: UTF8.self)
        let byte = String(device[try #require(device.range(of: #""byte":[0-9]+"#, options: .regularExpression))])
        #expect(error(DeviceFixture.base, byte, byte)?.code == nil)
        #expect(error(DeviceFixture.base, byte, byte + ".0")?.code == "wrong-type")
        #expect(error(DeviceFixture.base, byte, byte + "e0")?.code == "wrong-type")
    }
}
