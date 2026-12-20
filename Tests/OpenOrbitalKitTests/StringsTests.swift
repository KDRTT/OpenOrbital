import Foundation
import Testing
@testable import OpenOrbitalCore
import OpenOrbitalSettingsUI

// Stage C step 1: the text lookup (docs/history/DESIGN-languages.md, section 2). Every test uses its own `Strings`, never
// `Strings.shared`, so tests running at once never see each other's tables.

private func dutch(origin: LanguageTable.Origin = .builtIn, texts: [String: String] = [:],
                   plurals: [String: [PluralCategory: String]] = [:]) -> LanguageTable {
    LanguageTable(id: "lang.nl.core", language: "nl", languageName: "Nederlands", origin: origin, texts: texts, plurals: plurals)
}

struct StringsTemplateTests {
    let sub = { (template: String, values: [String: String]) in Strings.substitute(template, values) }

    @Test func fillsNamedPlaceholders() {
        #expect(sub("Connected · {transport}", ["transport": "USB"]) == "Connected · USB")
        #expect(sub("{a} and {b} and {a}", ["a": "1", "b": "2"]) == "1 and 2 and 1")   // repeated, any order
        #expect(sub("{b}{a}", ["a": "x", "b": "y"]) == "yx")
        #expect(sub("No placeholders", ["a": "1"]) == "No placeholders")
    }

    @Test func aValueIsNeverFilledAgain() {
        #expect(sub("{a} {b}", ["a": "{b}", "b": "B"]) == "{b} B")
        #expect(sub("{a}", ["a": "{{a}}"]) == "{{a}}")
    }

    @Test func unknownPlaceholdersStayAsWritten() {
        #expect(sub("Hello {name}", [:]) == "Hello {name}")
        #expect(sub("Hello {name}, {other}", ["other": "x"]) == "Hello {name}, x")
    }

    @Test func doubledBracesWriteOneBrace() {
        #expect(sub("{{a}} is {a}", ["a": "1"]) == "{a} is 1")
        #expect(sub("}}{{", [:]) == "}{")
        #expect(sub("{{{a}}}", ["a": "1"]) == "{1}")
    }

    @Test func brokenBracesArePlainText() {
        #expect(sub("unclosed {a", ["a": "1"]) == "unclosed {a")
        #expect(sub("lone } brace", [:]) == "lone } brace")
        #expect(sub("{}", [:]) == "{}")
        #expect(sub("{a{b}}", ["a": "A", "b": "B"]) == "{aB}")                       // nested: the inner one fills
        #expect(sub("{Bad} {a b} {1a} {a-b}", ["Bad": "x", "a b": "x", "1a": "x", "a-b": "x"]) == "{Bad} {a b} {1a} {a-b}")
        let long = String(repeating: "a", count: 25)
        #expect(sub("{\(long)}", [long: "x"]) == "{\(long)}")                        // names are at most 24 long
        let limit = String(repeating: "a", count: 24)
        #expect(sub("{\(limit)}", [limit: "x"]) == "x")
        #expect(sub("{a", [:]) == "{a" && sub("{", [:]) == "{" && sub("}", [:]) == "}" && sub("", [:]) == "")
    }

    @Test func piecesSplitAtPlaceholders() {
        #expect(Strings.pieces(ofTemplate: "Remove {count} keys from {app}?") ==
                [.text("Remove "), .placeholder("count"), .text(" keys from "), .placeholder("app"), .text("?")])
        #expect(Strings.pieces(ofTemplate: "{a}{b}") == [.placeholder("a"), .placeholder("b")])
        #expect(Strings.pieces(ofTemplate: "a {{b}} c") == [.text("a {b} c")])
    }

    @Test func rightToLeftValuesAreIsolated() {
        #expect(Strings.substitute("{a}!", ["a": "Claude"], isolate: true) == "\u{2068}Claude\u{2069}!")
    }

    /// Every stage B text keeps its English: no table text uses `{{`, a stray brace or an invalid name, so the stricter
    /// splitter cuts them as the old one did.
    @Test func stageBTextsAreUnchanged() {
        for key in StageBText.allKeys {
            let english = StageBText.english(key)!
            #expect(StageBText.text(key) == english)
            let pieces = StageBText.pieces(key)
            let rebuilt = pieces.map { piece -> String in
                switch piece { case .text(let t): t; case .placeholder(let n): "{\(n)}" }
            }.joined()
            #expect(rebuilt == english, "\(key)")
        }
        #expect(StageBText.text("no.such.key") == "⟨no.such.key⟩")
        #expect(StageBText.text("no.such.key", ["a": "b"]) == "⟨no.such.key⟩")
    }
}

struct PluralFamilyTests {
    /// CLDR's example numbers per family and category (cardinal, CLDR 42+).
    @Test(arguments: [
        (PluralFamily.oneOther, [("1", PluralCategory.one), ("0", .other), ("2", .other), ("3", .other), ("5", .other),
                                 ("11", .other), ("21", .other), ("100", .other), ("101", .other), ("1.5", .other),
                                 ("1.0", .other)]),
        (.french, [("0", .one), ("1", .one), ("1.5", .one), ("0.5", .one), ("2", .other), ("3", .other), ("5", .other),
                   ("11", .other), ("21", .other), ("100", .other), ("101", .other), ("2.5", .other),
                   ("1000000", .many), ("2000000", .many), ("1000000.0", .other), ("1000001", .other)]),
        (.none, [("0", .other), ("1", .other), ("2", .other), ("21", .other), ("1.5", .other)]),
        (.eastSlavic, [("1", .one), ("21", .one), ("101", .one), ("2", .few), ("3", .few), ("22", .few), ("0", .many),
                       ("5", .many), ("11", .many), ("12", .many), ("100", .many), ("111", .many), ("1.5", .other)]),
        (.polish, [("1", .one), ("2", .few), ("3", .few), ("22", .few), ("0", .many), ("5", .many), ("11", .many),
                   ("12", .many), ("21", .many), ("100", .many), ("101", .many), ("1.5", .other)]),
        (.czech, [("1", .one), ("2", .few), ("3", .few), ("4", .few), ("0", .other), ("5", .other), ("11", .other),
                  ("21", .other), ("100", .other), ("101", .other), ("1.5", .many), ("1.0", .many)]),
        (.arabic, [("0", .zero), ("0.0", .zero), ("1", .one), ("1.0", .one), ("2", .two), ("3", .few), ("5", .few),
                   ("10", .few), ("103", .few), ("11", .many), ("21", .many), ("99", .many), ("111", .many),
                   ("100", .other), ("101", .other), ("102", .other), ("1.5", .other)]),
    ])
    func everyFamilyMatchesCLDR(family: PluralFamily, examples: [(String, PluralCategory)]) {
        for (number, expected) in examples {
            #expect(family.category(PluralOperands(number)!) == expected, "\(family) \(number)")
            if !number.contains(".") { #expect(family.category(Int(number)!) == expected) }
        }
        for (number, _) in examples { #expect(family.categories.contains(family.category(PluralOperands(number)!))) }
    }

    @Test func operandsReadNumbersAsWritten() {
        #expect(PluralOperands("1.50") == PluralOperands("1.50"))
        #expect(PluralOperands("1.50")!.v == 2 && !PluralOperands("1.50")!.fractionIsZero)
        #expect(PluralOperands("-21")!.i == 21)
        #expect(PluralOperands(-1) == PluralOperands("1"))
        #expect(PluralOperands(1.5) == PluralOperands("1.5"))
        #expect(PluralOperands(3.0) == PluralOperands(3))
        for bad in ["", "-", "1.", ".5", "1e5", "1,5", "a", "1.2.3", "١"] { #expect(PluralOperands(bad) == nil, "\(bad)") }
        #expect(PluralOperands(Double.nan) == nil && PluralOperands(Double.infinity) == nil)
        let huge = PluralOperands("1" + String(repeating: "0", count: 30))!
        #expect(huge.isHuge && PluralFamily.french.category(huge) == .many && PluralFamily.oneOther.category(huge) == .other)
        #expect(PluralFamily.arabic.category(PluralOperands("1" + String(repeating: "0", count: 17) + "1")!) == .other)
    }
}

struct StringsLookupTests {
    @Test func englishWhenNothingIsInstalled() {
        let strings = Strings(systemLanguages: ["nl-BE", "en"])
        #expect(strings.language == "en")
        #expect(strings.text("a.b", english: "Hello {name}", ["name": "Kim"]) == "Hello Kim")
        #expect(strings.plural("a.c", count: PluralOperands(1), one: "{count} key", other: "{count} keys") == "1 key")
        #expect(strings.plural("a.c", count: PluralOperands(3), one: "{count} key", other: "{count} keys") == "3 keys")
        #expect(strings.plural("a.c", count: PluralOperands(0), one: "{count} key", other: "{count} keys", ["count": "no"]) == "no keys")
    }

    @Test func fallbackOrderPerText() {
        let strings = Strings(systemLanguages: ["nl-BE"])
        strings.install(dutch(origin: .builtIn, texts: ["a.one": "nl ingebouwd", "a.two": "nl ingebouwd", "a.three": "nl ingebouwd"]))
        strings.install(LanguageTable(id: "lang.nl-BE.core", language: "nl-BE", origin: .builtIn,
                                      texts: ["a.one": "be ingebouwd", "a.two": "be ingebouwd"]))
        strings.install(LanguageTable(id: "lang.nl-BE.core", language: "nl-BE", origin: .added, texts: ["a.one": "be toegevoegd"]))
        #expect(strings.language == "nl-BE")
        #expect(strings.text("a.one", english: "en") == "be toegevoegd")   // added file first
        #expect(strings.text("a.two", english: "en") == "be ingebouwd")    // then the built-in one
        #expect(strings.text("a.three", english: "en") == "nl ingebouwd")  // then the language without its region
        #expect(strings.text("a.four", english: "en") == "en")             // then English from the call site
        #expect(strings.template("a.one", english: "en") == "be toegevoegd")
    }

    @Test func pluralsPickByTheTablesFamily() {
        let strings = Strings(systemLanguages: ["pl"])
        strings.install(LanguageTable(id: "lang.pl.core", language: "pl", plural: .polish,
                                      plurals: ["k": [.one: "{count} klawisz", .few: "{count} klawisze", .many: "{count} klawiszy",
                                                      .other: "{count} klawisza"]]))
        let say = { (n: Int) in strings.plural("k", count: PluralOperands(n), one: "{count} key", other: "{count} keys",
                                               countText: String(n)) }
        #expect(say(1) == "1 klawisz" && say(3) == "3 klawisze" && say(5) == "5 klawiszy" && say(22) == "22 klawisze")
        #expect(strings.plural("k", count: PluralOperands("1.5")!, one: "", other: "", ["count": "1,5"]) == "1,5 klawisza")
        #expect(strings.plural("other.key", count: PluralOperands(1), one: "{count} key", other: "{count} keys") == "1 key")
    }

    @Test func aMissingCategoryFallsToOther() {
        let strings = Strings(systemLanguages: ["nl"])
        strings.install(dutch(plurals: ["k": [.other: "{count} toetsen"]]))
        #expect(strings.plural("k", count: PluralOperands(1), one: "{count} key", other: "{count} keys") == "1 toetsen")
    }

    @Test func rightToLeftTablesIsolateValues() {
        let strings = Strings(systemLanguages: ["ar"])
        strings.install(LanguageTable(id: "lang.ar.core", language: "ar", plural: .arabic, rightToLeft: true, texts: ["a": "افتح {app}"]))
        #expect(strings.isRightToLeft)
        #expect(strings.text("a", english: "Open {app}", ["app": "Claude"]) == "افتح \u{2068}Claude\u{2069}")
        #expect(strings.text("b", english: "Open {app}", ["app": "Claude"]) == "Open Claude")   // English: as written
    }

    @Test func installCleansTextsByTheTextRule() {
        let strings = Strings(systemLanguages: ["nl"])
        strings.install(dutch(texts: ["a": "x\u{202E}y\u{2068}z\u{0}"], plurals: ["p": [.other: "\u{200F}{count}"]]))
        #expect(strings.text("a", english: "") == "x\u{FFFD}y\u{FFFD}z\u{FFFD}")
        #expect(strings.plural("p", count: PluralOperands(2), one: "", other: "") == "\u{FFFD}2")
        #expect(!strings.install(LanguageTable(id: "x", language: "dutch")))   // a tag that breaks ruling 2
    }
}

struct LanguageResolutionTests {
    let resolve = Strings.resolve

    @Test func normalisesTags() {
        #expect(LanguageTag.normalized("nl_be") == "nl-BE")
        #expect(LanguageTag.normalized("zh-hant-tw") == "zh-Hant-TW")
        #expect(LanguageTag.normalized("en-US-u-ca-gregory") == "en-US")
        #expect(LanguageTag.normalized("es-419") == "es")
        #expect(LanguageTag.normalized("sr-Latn") == "sr-Latn")
        #expect(LanguageTag.normalized("fil") == "fil")
        for bad in ["", "n", "dutch", "nl1", "-nl", "ñl", "１２"] { #expect(LanguageTag.normalized(bad) == nil, "\(bad)") }
        let rule = /^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$/
        for raw in ["nl", "NL-be", "zh_Hant_HK", "pt-br", "x-y", "ab-cdef-gh-ij"] {
            if let tag = LanguageTag.normalized(raw) { #expect(tag.wholeMatch(of: rule) != nil, "\(tag)") }
        }
    }

    @Test func fallbacksDropTheRegionButNeverTheScript() {
        #expect(LanguageTag.fallbacks("nl-BE") == ["nl-BE", "nl"])
        #expect(LanguageTag.fallbacks("nl") == ["nl"])
        #expect(LanguageTag.fallbacks("zh-Hant-TW") == ["zh-Hant-TW", "zh-Hant"])
        #expect(LanguageTag.fallbacks("zh-Hant") == ["zh-Hant"])
    }

    @Test func followsMacOS() {
        #expect(resolve(nil, ["nl-BE", "en-US"], ["nl"]) == "nl")
        #expect(resolve(nil, ["nl-BE"], ["nl", "nl-BE"]) == "nl-BE")
        #expect(resolve(nil, ["en-US", "nl-BE"], ["nl"]) == "en")                     // English first wins
        #expect(resolve(nil, ["fr-FR", "nl-BE"], ["nl"]) == "nl")                     // first with a table
        #expect(resolve(nil, ["fr-FR"], ["nl"]) == "en")
        #expect(resolve(nil, [], ["nl"]) == "en")
        #expect(resolve(nil, ["zh-Hant-TW"], ["zh-Hant", "zh"]) == "zh-Hant")
        #expect(resolve(nil, ["zh-Hant-TW"], ["zh"]) == "en")                         // never Simplified for Traditional
        #expect(resolve(nil, ["pt_BR"], ["pt-BR", "pt"]) == "pt-BR")
        #expect(resolve(nil, ["en-GB"], ["en-GB"]) == "en-GB")
    }

    @Test func theStoredChoiceWins() {
        #expect(resolve("nl", ["fr-FR"], ["nl", "fr"]) == "nl")
        #expect(resolve("en", ["nl-BE"], ["nl"]) == "en")
        #expect(resolve("nl-BE", ["fr"], ["nl"]) == "nl")
        #expect(resolve("de", ["nl-BE"], ["nl"]) == "nl")                              // choice not installed: follow macOS
        #expect(resolve("garbage!", ["nl"], ["nl"]) == "nl")
    }

    @Test func onlyCoreTablesMakeALanguageChoosable() {
        let strings = Strings(systemLanguages: ["nl"])
        strings.install(LanguageTable(id: "lang.nl.openorbital.claude", language: "nl", translates: "openorbital.claude",
                                      texts: ["a": "nl"]))
        #expect(strings.language == "en" && strings.languages.isEmpty)
        #expect(strings.text("a", english: "en") == "en")
        strings.install(dutch())
        #expect(strings.language == "nl" && strings.languages == [InstalledLanguage(tag: "nl", name: "Nederlands")])
        #expect(strings.text("a", english: "en") == "nl")
    }
}

struct StringsChangeTests {
    @Test func installRemoveAndRevision() {
        let strings = Strings(systemLanguages: ["nl-BE"])
        let start = strings.revision
        strings.install(dutch(texts: ["a": "ingebouwd"]))
        #expect(strings.revision == start + 1 && strings.text("a", english: "en") == "ingebouwd")
        strings.install(dutch(origin: .added, texts: ["a": "toegevoegd"]))
        #expect(strings.text("a", english: "en") == "toegevoegd" && strings.tables.count == 2)
        strings.install(dutch(origin: .added, texts: ["a": "opnieuw"]))                  // same id and origin: replaced
        #expect(strings.text("a", english: "en") == "opnieuw" && strings.tables.count == 2)
        strings.remove(id: "lang.nl.core", origin: .added)
        #expect(strings.text("a", english: "en") == "ingebouwd")
        strings.remove(id: "lang.nl.core")
        #expect(strings.text("a", english: "en") == "en" && strings.language == "en")
        #expect(strings.revision == start + 5)
    }

    @Test func choiceAndSystemChangesSwitchWithoutARestart() {
        let strings = Strings(systemLanguages: ["en"])
        strings.install(dutch(texts: ["a": "nl"]))
        #expect(strings.text("a", english: "en") == "en")
        strings.setPreference("nl")
        #expect(strings.preference == "nl" && strings.text("a", english: "en") == "nl")
        strings.setPreference(nil)
        #expect(strings.text("a", english: "en") == "en")
        strings.setSystemLanguages(["nl-NL"])
        #expect(strings.text("a", english: "en") == "nl")
        strings.removeAll()
        #expect(strings.tables.isEmpty && strings.language == "en")
    }

    @Test func everyChangeIsPosted() {
        let strings = Strings(systemLanguages: ["nl"])
        let other = Strings(systemLanguages: ["nl"])
        let seen = Counter()
        let token = NotificationCenter.default.addObserver(forName: Strings.didChange, object: strings, queue: nil) { _ in seen.add() }
        defer { NotificationCenter.default.removeObserver(token) }
        strings.install(dutch())
        strings.setPreference("en")
        other.install(dutch())                                                             // another instance: not ours
        #expect(seen.count == 2)
    }

    @Test @MainActor func viewsObserveTheRevision() async {
        let strings = Strings(systemLanguages: ["nl"])
        let observed = StringsRevision(strings)
        #expect(observed.revision == strings.revision)
        strings.install(dutch())
        for _ in 0..<100 where observed.revision != strings.revision { await Task.yield(); try? await Task.sleep(nanoseconds: 1_000_000) }
        #expect(observed.revision == strings.revision)
    }

    @Test func lookupsFromManyThreads() async {
        let strings = Strings(systemLanguages: ["nl"])
        await withTaskGroup(of: Void.self) { group in
            for n in 0..<50 {
                group.addTask {
                    if n % 5 == 0 { strings.install(dutch(texts: ["a": "nl \(n)"])) }
                    if n % 7 == 0 { strings.remove(id: "lang.nl.core") }
                    _ = strings.text("a", english: "en {x}", ["x": "\(n)"])
                    _ = strings.plural("p", count: PluralOperands(n), one: "", other: "")
                }
            }
        }
        #expect(strings.revision > 0)
    }
}

/// A counter tests can bump from any thread.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

struct StringsMutationTests {
    /// Random templates, values and tables, made of the characters that matter: never a crash, and a template without
    /// braces comes back unchanged.
    @Test func mutatedInputNeverCrashes() {
        var rng = SplitMix(seed: 0x5EED)
        let alphabet: [String] = ["{", "}", "{{", "}}", "a", "b", "Z", "0", " ", "%@", "%d", "%1$@", "\\", "é", "\u{301}",
                                  "\u{202E}", "\u{2068}", "\u{0}", "👩‍💻", "{a}", "{b}", "{count}", "-", "."]
        let strings = Strings(systemLanguages: ["nl"])
        for round in 0..<2000 {
            let template = (0..<rng.next(16)).map { _ in alphabet[rng.next(alphabet.count)] }.joined()
            let value = (0..<rng.next(6)).map { _ in alphabet[rng.next(alphabet.count)] }.joined()
            let values = ["a": value, "b": template, "count": value]
            _ = Strings.substitute(template, values)
            _ = Strings.substitute(template, values, isolate: true)
            _ = Strings.pieces(ofTemplate: template)
            if !template.contains("{") && !template.contains("}") { #expect(Strings.substitute(template, values) == template) }
            if round % 50 == 0 {
                let family = PluralFamily.allCases[rng.next(PluralFamily.allCases.count)]
                var forms: [PluralCategory: String] = [:]
                for category in PluralCategory.allCases where rng.next(2) == 0 { forms[category] = template }
                strings.install(LanguageTable(id: "lang.nl.core", language: "nl", plural: family, rightToLeft: rng.next(2) == 0,
                                              texts: ["k": template], plurals: ["p": forms]))
            }
            _ = strings.text("k", english: template, values)
            _ = strings.plural("p", count: PluralOperands(rng.next(1_000_000) - 500_000), one: template, other: value, values)
            if let operands = PluralOperands(template) { _ = PluralFamily.allCases.map { $0.category(operands) } }
            _ = LanguageTag.normalized(template)
        }
    }
}

/// A small seeded generator, so a failure repeats.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next(_ bound: Int) -> Int {
        guard bound > 0 else { return 0 }
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(bound))
    }
}

struct TestLanguageEnvironmentTests {
    @Test func theTestLanguageInTheEnvironmentReplacesMacOSsList() {
        #expect(Strings.preferredLanguages(environment: ["OPENORBITAL_LANGUAGE": "en"], macOS: ["nl-BE", "en"]) == ["en"])
        #expect(Strings.preferredLanguages(environment: ["OPENORBITAL_LANGUAGE": ""], macOS: ["nl-BE"]) == ["nl-BE"])
        #expect(Strings.preferredLanguages(environment: [:], macOS: ["nl-BE", "en"]) == ["nl-BE", "en"])
    }
}
