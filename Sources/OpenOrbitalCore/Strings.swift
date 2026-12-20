import Foundation

/// One language's texts, as a language file gives them (docs/history/DESIGN-languages.md, section 3). Step 2 (kind `language`)
/// builds these from validated files and installs them; nothing here reads a file.
public struct LanguageTable: Sendable, Equatable {
    /// Where the table came from: an added file is read before the built-in one with the same id, per key.
    public enum Origin: Int, Sendable, Comparable, CaseIterable {
        case added, builtIn
        public static func < (a: Origin, b: Origin) -> Bool { a.rawValue < b.rawValue }
    }

    /// The file's id (`lang.nl.core`); with `origin`, what `install` replaces and `remove` names.
    public var id: String
    /// The language tag (`nl`, `pt-BR`, `zh-Hant`), written as ruling 2 says.
    public var language: String
    /// The language's own name ("Nederlands"), for the picker.
    public var languageName: String
    /// `core`, or the id of the recipe the file translates. Only core tables make a language choosable.
    public var translates: String
    public var origin: Origin
    public var plural: PluralFamily
    public var rightToLeft: Bool
    /// key → text.
    public var texts: [String: String]
    /// key → category → text, for keys whose English is a plural entry.
    public var plurals: [String: [PluralCategory: String]]

    public init(id: String, language: String, languageName: String = "", translates: String = "core",
                origin: Origin = .builtIn, plural: PluralFamily = .oneOther, rightToLeft: Bool = false,
                texts: [String: String] = [:], plurals: [String: [PluralCategory: String]] = [:]) {
        self.id = id
        self.language = language
        self.languageName = languageName
        self.translates = translates
        self.origin = origin
        self.plural = plural
        self.rightToLeft = rightToLeft
        self.texts = texts
        self.plurals = plurals
    }

    public var isCore: Bool { translates == "core" }
}

/// A language the user can choose: one with a core table.
public struct InstalledLanguage: Sendable, Hashable {
    public let tag: String
    public let name: String
}

/// The text lookup (docs/history/DESIGN-languages.md, section 2, option B): every call passes its key and its English; a
/// translation is used when the chosen language (or its base language) has one, else the English. Values fill `{name}`
/// placeholders in one pass. Nothing in a table can crash it: there are no format strings.
///
/// Thread-safe. Every change (a table installed or removed, the choice, macOS's languages) raises `revision` and posts
/// `Strings.didChange` with the instance as object, so a view redraws in the new language without a restart.
public final class Strings: @unchecked Sendable {   // every stored var is read and written under `lock`
    public static let shared = Strings()

    /// macOS's preferred languages, first first. `OPENORBITAL_LANGUAGE=en` in the environment replaces that list for this
    /// process: `scripts/test.sh` sets it, so the suite compares English on a Mac in any language.
    public static var preferredLanguages: [String] { preferredLanguages(environment: ProcessInfo.processInfo.environment) }

    static func preferredLanguages(environment: [String: String], macOS: [String] = Locale.preferredLanguages) -> [String] {
        environment["OPENORBITAL_LANGUAGE"].flatMap { $0.isEmpty ? nil : [$0] } ?? macOS
    }

    /// A lookup for the current task and the tasks it starts, read by `tr`, `trPlural` and `StageBText` instead of
    /// `shared`. Tests that need a made-up language install it on their own instance under this override and never
    /// change `shared`: tests run in parallel, and a language set on `shared` would show in another test's English. The
    /// app never sets it.
    @TaskLocal public static var override: Strings?

    /// The lookup in use: the task's override, else `shared`.
    public static var current: Strings { override ?? shared }

    /// Posted after every change, on the thread that made it; the object is the `Strings` instance.
    public static let didChange = Notification.Name("OpenOrbital.Strings.didChange")
    /// The settings key that stores the user's choice (a tag, or absent for "follow macOS").
    public static let preferenceKey = "general.language"
    /// The language of the call sites.
    public static let english = "en"

    private struct State: Sendable {
        var tables: [LanguageTable] = []
        var preference: String?
        var system: [String]
        var revision = 0
        var language = Strings.english
        /// The tables a lookup reads, in order: chosen tag (added, then built-in), then its base tags.
        var chain: [LanguageTable] = []
        /// The keys looked up since `startRecordingKeys`; nil (always, in the app): nothing is noted.
        var recorded: Set<String>?
    }

    private let lock = NSLock()
    private var stored: State

    /// Core may import only Foundation (MCPPackageTests), so an NSLock rather than `OSAllocatedUnfairLock`.
    private var state: Locked { Locked(owner: self) }

    private struct Locked {
        let owner: Strings
        func withLock<T>(_ body: (inout State) -> T) -> T {
            owner.lock.lock()
            defer { owner.lock.unlock() }
            return body(&owner.stored)
        }
    }

    /// `systemLanguages`: macOS's preferred languages, first first.
    public init(systemLanguages: [String] = Strings.preferredLanguages, preference: String? = nil) {
        var initial = State(preference: preference, system: systemLanguages)
        Strings.recompute(&initial)
        stored = initial
    }

    // MARK: Reading

    /// Raised by every change.
    public var revision: Int { state.withLock { $0.revision } }

    /// The language texts are shown in: a tag with a core table, or `en`.
    public var language: String { state.withLock { $0.language } }

    /// True when the shown language is written right to left.
    public var isRightToLeft: Bool { state.withLock { $0.chain.first?.rightToLeft ?? false } }

    /// True when the language of the guarded texts (`GuardedTexts`) is written right to left: only a table that came with
    /// the app counts, so an added file never turns a review sheet round.
    public var guardedTextsAreRightToLeft: Bool {
        state.withLock { $0.chain.first { $0.origin == .builtIn && $0.isCore }?.rightToLeft ?? false }
    }

    /// How dates and numbers are written in the guarded texts: in their language, with the Mac's region (`nl_BE`).
    public var guardedLocale: Locale {
        let language = state.withLock { $0.chain.first { $0.origin == .builtIn && $0.isCore }?.language ?? Strings.english }
        let hasRegion = language.range(of: "-[A-Z]{2}$", options: .regularExpression) != nil
        guard !hasRegion, let region = Locale.current.region?.identifier else { return Locale(identifier: language) }
        return Locale(identifier: language + "_" + region)
    }

    /// The language macOS's list gives, whatever the choice is: what "Follow macOS" shows.
    public var systemLanguage: String {
        state.withLock { state in
            Strings.resolve(preference: nil, system: state.system, available: Set(state.tables.filter(\.isCore).map(\.language)))
        }
    }

    /// macOS's languages as last handed over.
    public var systemLanguages: [String] { state.withLock { $0.system } }

    /// The stored choice, nil for "follow macOS".
    public var preference: String? { state.withLock { $0.preference } }

    /// The languages with a core table, for the picker (English is always there and not listed). The name is the added
    /// table's when there is one.
    public var languages: [InstalledLanguage] {
        state.withLock { state in
            var seen: [String: String] = [:]
            for table in state.tables.sorted(by: { $0.origin > $1.origin }) where table.isCore {
                seen[table.language] = table.languageName.isEmpty ? table.language : table.languageName
            }
            return seen.map { InstalledLanguage(tag: $0.key, name: $0.value) }.sorted { $0.tag < $1.tag }
        }
    }

    /// Every installed table.
    public var tables: [LanguageTable] { state.withLock { $0.tables } }

    /// The text of a key as a template, placeholders not filled: the first translation along the chain, else `english`.
    public func template(_ key: String, english: String) -> String { lookup(key, english: english).template }

    /// The text of a key with its placeholders filled.
    public func text(_ key: String, english: String, _ values: [String: String] = [:]) -> String {
        let found = lookup(key, english: english)
        return Strings.substitute(found.template, values, isolate: found.rightToLeft)
    }

    /// The plural text of a key for `count`, with its placeholders filled; `{count}` is the count unless `values` gives
    /// it (formatted by the caller). English picks `one` for exactly 1, else `other`; a translation picks by its family.
    public func plural(_ key: String, count: PluralOperands, one: String, other: String,
                       _ values: [String: String] = [:], countText: String? = nil) -> String {
        var filled = values
        if filled["count"] == nil { filled["count"] = countText ?? (count.v == 0 ? String(count.i) : nil) }
        let found = pluralLookup(key, count: count, one: one, other: other)
        return Strings.substitute(found.template, filled, isolate: found.rightToLeft)
    }

    /// The plural text of a key for `count` as a template, placeholders not filled.
    public func pluralTemplate(_ key: String, count: PluralOperands, one: String, other: String) -> String {
        pluralLookup(key, count: count, one: one, other: other).template
    }

    private func pluralLookup(_ key: String, count: PluralOperands, one: String, other: String) -> (template: String, rightToLeft: Bool) {
        for table in chain(for: key) {
            guard let forms = table.plurals[key] else { continue }
            if let text = forms[table.plural.category(count)] ?? forms[.other] { return (text, table.rightToLeft) }
        }
        return (PluralFamily.oneOther.category(count) == .one ? one : other, false)
    }

    /// The first translation of a key along the chain, as installed (cleaned, placeholders not filled); nil when no table
    /// has it. For a caller with a fallback of its own between the language files and the English (`RecipeTexts`).
    /// `shippedOnly`: only from a file that came with the app.
    public func translation(_ key: String, shippedOnly: Bool = false) -> String? {
        let chain = chain(for: key)
        for table in chain where !shippedOnly || table.origin == .builtIn {
            if let text = table.texts[key] { return text }
        }
        return nil
    }

    /// The tables to read for a lookup of `key`, which is noted while keys are recorded.
    private func chain(for key: String) -> [LanguageTable] {
        state.withLock { state in
            state.recorded?.insert(key)
            return state.chain
        }
    }

    private func lookup(_ key: String, english: String) -> (template: String, rightToLeft: Bool) {
        let chain = chain(for: key)
        for table in chain {
            if let text = table.texts[key] { return (text, table.rightToLeft) }
        }
        return (english, false)
    }

    // MARK: Which keys a picture shows (developer snapshots, docs/history/DESIGN-languages.md, section 6)

    /// From now on, notes every key a text is looked up under, with or without a translation (a recipe's text as
    /// `recipe:<recipe id>:<field>`). Only the snapshot commands call this.
    public func startRecordingKeys() { state.withLock { $0.recorded = [] } }

    /// The keys looked up since `startRecordingKeys`; notes nothing more.
    public func stopRecordingKeys() -> Set<String> {
        state.withLock { state in
            defer { state.recorded = nil }
            return state.recorded ?? []
        }
    }

    // MARK: Changing (step 2 and the General page)

    /// Adds a table, or replaces the one with the same id and origin. The tag is normalised; a tag that breaks ruling 2
    /// is refused (false). Texts are cleaned by the text rule (a refused character becomes U+FFFD), so a table that
    /// skipped the validator still cannot hide text or reorder it.
    @discardableResult
    public func install(_ table: LanguageTable) -> Bool {
        guard let tag = LanguageTag.normalized(table.language) else { return false }
        var clean = table
        clean.language = tag
        clean.texts = table.texts.mapValues(Strings.cleaned)
        clean.plurals = table.plurals.mapValues { $0.mapValues(Strings.cleaned) }
        if clean.origin == .added {       // the app's warnings and approvals keep the app's own words
            clean.texts = clean.texts.filter { !GuardedTexts.contains($0.key) }
            clean.plurals = clean.plurals.filter { !GuardedTexts.contains($0.key) }
        }
        change { state in
            state.tables.removeAll { $0.id == clean.id && $0.origin == clean.origin }
            state.tables.append(clean)
        }
        return true
    }

    /// Removes the table with this id (of one origin, or of both).
    public func remove(id: String, origin: LanguageTable.Origin? = nil) {
        change { state in state.tables.removeAll { $0.id == id && (origin == nil || $0.origin == origin) } }
    }

    /// Removes every table.
    public func removeAll() { change { $0.tables.removeAll() } }

    /// Stores the user's choice for this instance (nil: follow macOS). Saving it under `preferenceKey` is the caller's.
    public func setPreference(_ tag: String?) { change { $0.preference = tag } }

    /// macOS's preferred languages changed (`NSLocale.currentLocaleDidChangeNotification`).
    public func setSystemLanguages(_ tags: [String]) { change { $0.system = tags } }

    private func change(_ body: (inout State) -> Void) {
        state.withLock { state in
            body(&state)
            Strings.recompute(&state)
            state.revision &+= 1
        }
        NotificationCenter.default.post(name: Strings.didChange, object: self)
    }

    private static func recompute(_ state: inout State) {
        let available = Set(state.tables.filter(\.isCore).map(\.language))
        state.language = resolve(preference: state.preference, system: state.system, available: available)
        let tags = LanguageTag.fallbacks(state.language)
        state.chain = tags.flatMap { tag in
            state.tables.enumerated()
                .filter { $0.element.language == tag }
                .sorted { ($0.element.origin, -$0.offset) < ($1.element.origin, -$1.offset) }   // added first, newest first
                .map(\.element)
        }
    }

    /// The language to show: the stored choice when it (or its base) has a core table or is English, else the first of
    /// macOS's languages that does, else English. `nl-BE` finds `nl`; `zh-Hant-TW` finds `zh-Hant` but never `zh`.
    public static func resolve(preference: String?, system: [String], available: Set<String>) -> String {
        func pick(_ raw: String) -> String? {
            guard let tag = LanguageTag.normalized(raw) else { return nil }
            return LanguageTag.fallbacks(tag).first { available.contains($0) || $0 == english }
        }
        if let preference, let hit = pick(preference) { return hit }
        for raw in system { if let hit = pick(raw) { return hit } }
        return english
    }

    private static func cleaned(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { RecipeText.isRefused($0) ? "\u{FFFD}" : $0 }))
    }
}

/// Language tags as ruling 2 writes them: `^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$`.
public enum LanguageTag {
    /// The tag in canonical case, from any spelling macOS or a user gives (`nl_be`, `zh-hant-TW`, `en-US-u-ca-gregory`):
    /// language, optional script, optional two-letter region; anything after is dropped. Nil when the language is not
    /// 2–3 ASCII letters.
    public static func normalized(_ raw: String) -> String? {
        let parts = raw.replacingOccurrences(of: "_", with: "-").split(separator: "-", omittingEmptySubsequences: false)
        func letters(_ part: Substring, _ count: ClosedRange<Int>) -> Bool {
            count.contains(part.unicodeScalars.count) && part.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) }
        }
        guard let first = parts.first, letters(first, 2...3) else { return nil }
        var tag = first.lowercased()
        var rest = parts.dropFirst()
        if let script = rest.first, letters(script, 4...4) {
            tag += "-" + script.prefix(1).uppercased() + script.dropFirst().lowercased()
            rest = rest.dropFirst()
        }
        if let region = rest.first, letters(region, 2...2) { tag += "-" + region.uppercased() }
        return tag
    }

    /// The tags a text is looked up under, most specific first: `nl-BE` → `nl-BE`, `nl`; `zh-Hant-TW` → `zh-Hant-TW`,
    /// `zh-Hant`. A script is never dropped (Traditional Chinese must not fall to a Simplified `zh` file).
    public static func fallbacks(_ tag: String) -> [String] {
        let parts = tag.split(separator: "-").map(String.init)
        guard let language = parts.first else { return [] }
        let hasScript = parts.count > 1 && parts[1].count == 4
        var out = [tag]
        if parts.count == 3 { out.append(parts[0] + "-" + parts[1]) }
        else if parts.count == 2 && !hasScript { out.append(language) }
        return out
    }
}

// MARK: The call sites

/// The text of `key` in the chosen language, else `english`, with `{name}` placeholders filled from `values`.
public func tr(_ key: String, _ english: String, _ values: [String: String] = [:]) -> String {
    Strings.current.text(key, english: english, values)
}

/// The plural text of `key` for `count`: English `one` for exactly 1, else `other`; a translation picks its own form.
/// `{count}` is `count` written plainly unless `values` gives it.
public func trPlural(_ key: String, count: Int, one: String, other: String, _ values: [String: String] = [:]) -> String {
    Strings.current.plural(key, count: PluralOperands(count), one: one, other: other, values, countText: String(count))
}
