import Foundation

// Recipes (docs/history/PLAN-open-platform.md, "Stage A contract: the recipe file, version 1"): what the app knows about an
// app, read from a plain JSON file. A recipe is data, never code. Every recipe, built in or not, passes
// `RecipeValidator.read`. The field names are in users' files: never rename one.

/// Where a recipe comes from: the app's own bundle, or the user (a file, later the MCP server or a backup).
public enum RecipeSource: Hashable, Sendable {
    case builtIn
    case user
}

/// The fields every kind of recipe has.
public struct RecipeHeader: Hashable, Sendable {
    /// "app" or "device" (stage A), "icons" (stage B), "language" (stage C).
    public var kind: String
    public var formatVersion: Int
    /// `openorbital.claude`; `openorbital.` is reserved for the built-in recipes.
    public var id: String
    public var name: String
    public var version: String?
    public var author: String?
    public var license: String?
}

/// A recipe of kind `app`: one app, its commands and its ready-made blocks.
public struct AppRecipe: Hashable, Sendable {
    /// What a command does.
    public enum Run: Hashable, Sendable {
        /// The recipe's provider runs it (`provider`, or `provider:<verb>` with the verb).
        case provider(verb: String?)
        /// An action in the layouts' stored form (never `builtin`, `none` or `command:`).
        case action(Action)
        /// The key goes to the recipe's own app over the motion stream (format version 2).
        case stream

        public var text: String {
            switch self {
            case .provider(let verb): verb.map { "provider:" + $0 } ?? "provider"
            case .action(let action): action.text
            case .stream: "stream"
            }
        }
    }

    public struct Command: Hashable, Sendable {
        /// Stable id, stored in users' layouts (`claude.newchat`).
        public var id: String
        public var label: String
        /// An SF Symbol for the settings.
        public var symbol: String
        /// A line icon for the device: a built-in (Lucide) name, or `<prefix>.<name>` of an icon set.
        public var icon: String?
        /// The shortcut shown on the key ("E", "⌘Z").
        public var hint: String?
        public var run: Run
        /// What the app itself calls this command, when it says over the stream (or SolidCraft's bridge) which of its commands
        /// can't start now: the key is drawn grey while none of these can (format version 2). It never changes what a key does.
        public var appCommands: [String] = []
    }

    public struct Block: Hashable, Sendable {
        /// Stable kind, stored in users' layouts (`music.nowPlaying`).
        public var kind: String
        public var label: String
        public var symbol: String
        /// Numbers of display keys it can cover: 1, 2, 3 or 6.
        public var sizes: [Int]
        /// For each size, the commands of its keys in reading order; nil for a block the provider draws.
        public var keys: [Int: [String]]?
        /// The app fills it over the motion stream (format version 2); then `keys` is nil.
        public var live = false
    }

    /// The module's own screen: its layer id and the key that shows it by default.
    public struct Screen: Hashable, Sendable {
        public var layer: String
        public var key: String
    }

    public var header: RecipeHeader
    /// The app's bundle id.
    public var app: String
    /// Short id; every command id and block kind starts with `<module>.`.
    public var module: String
    public var summary: String
    public var detail: String
    /// A core provider by name (`claude`, `music`, `solidcraft`); an unknown one does nothing.
    public var provider: String?
    public var callsForUser: Bool
    public var screen: Screen?
    public var commands: [Command]
    public var blocks: [Block]
    /// Language → text key → text: the recipe's own translations (`RecipeTexts` reads them after a language file).
    public var translations: [String: [String: String]] = [:]
    /// Format version 2 (`AppRecipe+Stream.swift`): the cap's movement, and the app's modes.
    public var motion: Motion?
    public var contexts: [Context] = []
    /// Format version 2: the Apple developer team whose signature alone proves the app on the motion stream. Without it,
    /// every program that claims the app is asked about first.
    public var team: String? = nil
    /// The id of a recipe that comes with the app (`openorbital.music`) that this one replaces while it is switched on:
    /// it takes the built-in recipe's app, which is then set aside as if switched off (`RecipeRegistry`). Nil: none.
    public var replaces: String? = nil

    public var id: String { header.id }
    public var name: String { header.name }
}

extension Recipe {
    /// The `translations` an app or device recipe carries itself (language → text key → text); none for the other kinds.
    var ownTranslations: [String: [String: String]] {
        switch self {
        case .app(let app): app.translations
        case .device(let device): device.translations
        case .icons, .language: [:]
        }
    }
}

/// A validated recipe of any kind.
public enum Recipe: Hashable, Sendable {
    case app(AppRecipe)
    case device(DeviceRecipe)
    case icons(IconSetRecipe)
    case language(LanguageRecipe)

    public var header: RecipeHeader {
        switch self {
        case .app(let app): app.header
        case .device(let device): device.header
        case .icons(let set): set.header
        case .language(let language): language.header
        }
    }

    public var id: String { header.id }
}

/// A link a recipe or layout may open, as the validator parsed it: what the review sheet shows comes from the same parse
/// that accepted the link.
public struct Link: Hashable, Sendable {
    public enum Place: Hashable, Sendable {
        /// A web page: the host as written in the link (`xn--…` stays so), and whether it is `https`.
        case web(host: String, encrypted: Bool)
        /// One email address (`mailto:`).
        case email(address: String)
    }
    public var text: String
    public var place: Place
}

/// Something the user should know before approving a recipe (stage B's review sheet shows these on top).
/// `command` names what does it: an app recipe's command id, or a device recipe's "key esc" or "pair shift+lock".
public enum SensitivePoint: Hashable, Sendable, CustomStringConvertible {
    /// A command or key sends a keystroke to a named app other than the recipe's own (one to the app in front is not
    /// one; a device recipe has no app of its own, so for it every named app counts).
    case keystrokeToOtherApp(command: String, keys: String, target: String)
    /// A command or key opens an app (a bundle id; a stored layout may hold something else, which never runs).
    case opens(command: String, thing: String)
    /// A command or key opens a web page: the link, its host as the validator parsed it, and whether it is `https`.
    case opensLink(command: String, link: String, host: String, encrypted: Bool)
    /// A command or key starts an email to one address (`mailto:`, layouts only).
    case startsEmail(command: String, address: String)
    /// A command or key runs one of the Mac's or Open Orbital's own actions.
    case systemAction(command: String, action: SystemAction)
    /// A device recipe says how to read a device (its `input`).
    case readsDevice(match: String)
    /// A device recipe names a driver this version does not have: what needs it counts as absent.
    case unknownDriver(String)
    /// An added app recipe names a provider built into this app (its `provider:` commands run that part).
    case usesBuiltInPart(provider: String)
    /// An added app recipe replaces a recipe that comes with the app (`replaces`): `recipe` is the built-in recipe's id,
    /// `app` the bundle id both are for. Its keys and screen take the built-in ones' place while it is switched on.
    case replacesBuiltIn(recipe: String, app: String)
    /// An icon set takes a prefix whose icons already mean something: a removed set had it, or a stored block or a loaded
    /// recipe names icons with it. Its icons would take their place (`IconSetRecipe.prefixIsInUse`).
    case takesIconPrefix(prefix: String)
    /// An added language file for Open Orbital itself: it changes the words of the app's own menus and settings (never the
    /// guarded ones, `GuardedTexts`).
    case changesAppTexts(language: String)
    /// An added language file for a recipe that comes with the app: it changes the words on keys the user knows as the app's.
    case changesBuiltInTexts(recipe: String)
    /// An app recipe asks for the cap's movement also while another app is in front (`motion.background`): the app then
    /// receives movement made for other apps.
    case receivesMotionInBackground(app: String)
    /// A keystroke aimed at a risky app (`RiskyTargets`): every keystroke to a terminal, a security app or a remote
    /// control app, a delete shortcut to Finder. Counted also for a recipe's own app, and for `front` in a recipe or layout
    /// made for a risky app. Severity `risky`.
    case typesIntoRiskyApp(command: String, keys: String, target: String)
    /// Keys of one recipe or layout that together paste and press Return in one risky app (for a browser: the address bar,
    /// paste and Return), so they run whatever is on the clipboard. One point for all of them. Severity `risky`, first.
    case canPasteAndRun(target: String, steps: [KeystrokeStep])
    /// Keys that paste and press Return in whatever app is in front: a note, not a warning.
    case pasteAndRunInFront(steps: [KeystrokeStep])

    /// One key of a chain: what does it (as in the other cases) and its shortcut.
    public struct KeystrokeStep: Hashable, Sendable {
        public var command: String
        public var keys: String
        public init(command: String, keys: String) { self.command = command; self.keys = keys }
    }

    /// How the review sheet shows a point: risky ones first (red), then ordinary ones (orange), then notes (grey).
    public enum Severity: Int, Comparable, Sendable {
        case risky, ordinary, note
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    public var severity: Severity {
        switch self {
        case .typesIntoRiskyApp, .canPasteAndRun: .risky
        case .pasteAndRunInFront: .note
        case .keystrokeToOtherApp, .opens, .opensLink, .startsEmail, .systemAction, .readsDevice, .unknownDriver, .usesBuiltInPart,
             .replacesBuiltIn, .takesIconPrefix, .changesAppTexts, .changesBuiltInTexts, .receivesMotionInBackground: .ordinary
        }
    }

    /// A sentence for a log or a test. Every value is cut and cleaned as file text (`RecipeText.excerpt`): a stored
    /// layout's values were never checked.
    public var description: String {
        let x = { (text: String) in RecipeText.isolated(RecipeText.excerpt(text)) }
        // A host or an address is cut from the left: its end (the registered domain) is what says where it goes.
        let end = { (text: String) in RecipeText.isolated(RecipeText.excerptEnd(text)) }
        let keys = { (text: String) in RecipeText.excerpt(KeyShortcut.symbols(text)) }
        switch self {
        case .typesIntoRiskyApp(let command, let shortcut, let target):
            return tr("error.recipe.point.typesIntoRiskyApp",
                      "{command} sends {keys} to {target}, where keys can run commands, change security settings or delete files.",
                      ["command": x(command), "keys": keys(shortcut), "target": x(target)])
        case .canPasteAndRun(let target, let steps):
            let list = steps.map {
                tr("error.recipe.point.step", "{command} sends {keys}", ["command": x($0.command), "keys": keys($0.keys)])
            }.joined(separator: ", ")
            let values = ["target": x(target), "list": list]
            return RiskyTargets.app(target)?.category == .browser
                ? tr("error.recipe.point.pasteAndRunBrowser", "Together these keys can open whatever address is on the clipboard in {target}: {list}.", values)
                : tr("error.recipe.point.pasteAndRun", "Together these keys can paste and run commands in {target}: {list}.", values)
        case .pasteAndRunInFront(let steps):
            return tr("error.recipe.point.pasteAndRunInFront",
                      "Two of these keys paste and press Return in whatever app is in front: {commands}.",
                      ["commands": steps.map { x($0.command) }.joined(separator: ", ")])
        case .replacesBuiltIn(_, let app):
            return tr("error.recipe.point.replacesBuiltIn",
                      "It replaces Open Orbital's own recipe for {app}. Its keys and screen take the place of the built-in ones until you switch it off.",
                      ["app": x(app)])
        case .usesBuiltInPart(let provider):
            return tr("error.recipe.point.usesBuiltInPart", "It uses Open Orbital's built-in {provider} part.", ["provider": x(provider)])
        case .changesBuiltInTexts(let recipe):
            return tr("error.recipe.point.changesBuiltInTexts", "It changes the words of the built-in recipe {recipe}.", ["recipe": x(recipe)])
        case .changesAppTexts(let language):
            return tr("error.recipe.point.changesAppTexts", "It changes the words of Open Orbital's own menus and settings ({language}).", ["language": x(language)])
        case .takesIconPrefix(let prefix):
            return tr("error.recipe.point.takesIconPrefix",
                      "Its icons take the place of icons named {prefix}.… that your blocks or recipes already use.", ["prefix": x(prefix)])
        case .receivesMotionInBackground(let app):
            return tr("error.recipe.point.motionInBackground", "{app} receives the cap's movement also while another app is in front.", ["app": x(app)])
        case .readsDevice(let match): return tr("error.recipe.point.readsDevice", "It reads the device {match}.", ["match": x(match)])
        case .unknownDriver(let name):
            return tr("error.recipe.point.unknownDriver", "It names the driver “{name}”, which this version of Open Orbital does not have.", ["name": x(name)])
        case .keystrokeToOtherApp(let command, let shortcut, let target):
            return tr("error.recipe.point.keystrokeToOtherApp", "{command} sends {keys} to {target}.",
                      ["command": x(command), "keys": keys(shortcut), "target": x(target)])
        case .opens(let command, let thing):
            return tr("error.recipe.point.opens", "{command} opens {thing}.", ["command": x(command), "thing": x(thing)])
        case .opensLink(let command, _, let host, let encrypted):
            let values = ["command": x(command), "host": end(host)]
            return encrypted
                ? tr("error.recipe.point.opensLink", "{command} opens a web page on {host}.", values)
                : tr("error.recipe.point.opensLinkPlain", "{command} opens a web page on {host} without encryption.", values)
        case .startsEmail(let command, let address):
            return tr("error.recipe.point.startsEmail", "{command} starts an email to {address}.", ["command": x(command), "address": end(address)])
        case .systemAction(let command, let action):
            return tr("error.recipe.point.systemAction", "{command} runs “{action}”.", ["command": x(command), "action": action.label])
        }
    }
}

/// A recipe that passed the validator, with what the user should know about it.
public struct ValidatedRecipe: Hashable, Sendable {
    public var recipe: Recipe
    public var source: RecipeSource
    public var sensitivePoints: [SensitivePoint]

    public var id: String { recipe.id }
    public var app: AppRecipe? {
        switch recipe {
        case .app(let app): app
        case .device, .icons, .language: nil
        }
    }

    public var device: DeviceRecipe? {
        switch recipe {
        case .app, .icons, .language: nil
        case .device(let device): device
        }
    }

    public var iconSet: IconSetRecipe? {
        if case .icons(let set) = recipe { set } else { nil }
    }

    public var language: LanguageRecipe? {
        if case .language(let language) = recipe { language } else { nil }
    }

    /// The risky rows (`RiskyTargets`): the sensitive points of severity `risky`, which come first in `sensitivePoints`.
    public var risky: [SensitivePoint] { sensitivePoints.filter { $0.severity == .risky } }
}

/// Why a recipe was refused. Each error has a stable `code`, the field `path` it is about (paths read `commands[3].label`),
/// and a sentence for the user (`description`). A sentence repeats at most `RecipeText.quoteLimit` characters of the
/// file's own text, cleaned by the text rule and in quotes, so a caller can show it on a sheet; a caller that wants no
/// sentence shows the code and the path.
public enum RecipeError: Error, Equatable, CustomStringConvertible {
    case tooBig(bytes: Int)
    case notUTF8
    case notJSON
    /// One object names a key twice (the path of the second). Two parsers could disagree about which value is meant (a
    /// recipe's `run`, for instance), so the file is refused (`BackupError.duplicateKey` for a backup).
    case duplicateKey(String)
    case tooDeep
    case notARecipe
    case newerVersion(Int)
    case unknownKind(String)
    case missing(String)
    case wrongType(String)
    case badID(String)
    case reservedID(String)
    case badCharacter(String)
    case textLength(String, min: Int, max: Int)
    case badValue(String, String)
    /// A list (at the path) with more than `max` entries.
    case tooMany(String, max: Int)
    /// An id (command id or block kind) that doesn't start with the recipe's module and a dot.
    case outsideModule(String, module: String, at: String)
    /// A value that must be unique in its list, the second time.
    case duplicate(String, at: String)
    /// A `run` (or a device's action) that is not an action a recipe may run.
    case badRun(String, at: String)
    /// An `open:` of something other than an https link or a bundle id.
    case badOpen(String, at: String)
    /// A part that needs a provider, in a recipe that names none.
    case needsProvider(at: String)
    /// A part that needs `motion` (a command that runs `stream`), in a recipe without it.
    case needsMotion(at: String)
    /// A field this version refuses instead of ignoring it (`contextFrom`).
    case unknownField(String)
    case badBlockKeys(at: String, reason: String)
    /// The registry has a recipe with this id, module, command id, block kind or layer already (or, for a device, this
    /// `settingsKey` or match).
    case alreadyLoaded(String, at: String)
    /// A device recipe's `settingsKey` is reserved (`other`, `3dconnexion-xxxx`, or a built-in device's).
    case reservedSettingsKey(String)
    /// A device recipe's match is a keyboard, keypad or mouse interface.
    case readsKeyboardOrMouse(String)
    /// An app recipe's `replaces` names no app recipe that comes with this version of Open Orbital.
    case unknownReplacement(String)
    /// An app recipe's `replaces` names a built-in recipe for another app than its own `app` (code `unknown-replacement`).
    case replacementForOtherApp(String, builtInApp: String, app: String)
    /// An app recipe that replaces a built-in one names another developer team than the built-in recipe: the team admits
    /// programs to the motion stream without asking the user.
    case replacementTeam(String)
    /// An app recipe that replaces a built-in one names a provider built into the app: providers are code, so a replacing
    /// recipe brings its own commands.
    case replacementUsesProvider(String)
    /// A device recipe's match is on a usage page of security keys (FIDO), phone keypads (telephony), typed characters
    /// (Unicode), Braille displays or card readers (magnetic stripe): pages a recipe can never read
    /// (`DeviceInterfaceCheck.protectedPages`).
    case readsProtectedDevice(String)
    /// A device recipe has a part that needs a driver, and names none that provides it.
    case needsDriver(String, at: String)
    /// A device recipe names a known driver that does not drive its device.
    case wrongDevice(driver: String, match: String)
    /// A device recipe breaks a rule of its screen, keys, pairs, input, drawings or translations.
    case badDevice(String, String)
    /// A device recipe names an Apple vendor id (USB 0x05AC, or Bluetooth 0x004C): Apple's devices are never read.
    case appleDevice(String)
    /// An icon's path breaks the path grammar (`IconPath`), or the set holds too many path values.
    case badPath(String, String)
    /// An icon set's `prefix` is reserved (`IconSetRecipe.reservedPrefixes`).
    case reservedPrefix(String)
    /// A language file breaks a rule of its own kind (`LanguageRefusal`, which gives the code); the path names the text.
    case badLanguage(String, LanguageRefusal)

    /// Stable: callers (the review sheet, the MCP server) key on it. `refusalCodesNeverChange` guards the list.
    public var code: String {
        switch self {
        case .tooBig: "too-big"
        case .notUTF8: "not-utf8"
        case .notJSON: "not-json"
        case .duplicateKey: "duplicate-key"
        case .tooDeep: "too-deep"
        case .notARecipe: "not-a-recipe"
        case .newerVersion: "newer-version"
        case .unknownKind: "unknown-kind"
        case .missing: "missing"
        case .wrongType: "wrong-type"
        case .badID: "bad-id"
        case .reservedID: "reserved-id"
        case .badCharacter: "bad-character"
        case .textLength: "text-length"
        case .badValue: "bad-value"
        case .tooMany: "too-many"
        case .outsideModule: "outside-module"
        case .duplicate: "duplicate"
        case .badRun: "bad-run"
        case .badOpen: "bad-open"
        case .needsProvider: "needs-provider"
        case .needsMotion: "needs-motion"
        case .unknownField: "unknown-field"
        case .badBlockKeys: "bad-block-keys"
        case .alreadyLoaded: "already-loaded"
        case .reservedSettingsKey: "reserved-settings-key"
        case .readsKeyboardOrMouse: "reads-keyboard-or-mouse"
        case .readsProtectedDevice: "reads-protected-device"
        case .unknownReplacement, .replacementForOtherApp: "unknown-replacement"
        case .replacementTeam: "replacement-team"
        case .replacementUsesProvider: "replacement-uses-provider"
        case .needsDriver: "needs-driver"
        case .wrongDevice: "wrong-device"
        case .badDevice: "bad-device"
        case .appleDevice: "apple-device"
        case .badPath: "bad-path"
        case .reservedPrefix: "reserved-prefix"
        case .badLanguage(_, let refusal): refusal.code
        }
    }

    /// The field the error is about, nil when it is about the whole file. A name the file chose (a `keys` size, a
    /// translation key) appears in it cut and cleaned (`RecipeText.excerpt`).
    public var path: String? {
        switch self {
        case .tooBig, .notUTF8, .notJSON, .tooDeep, .notARecipe: nil
        case .newerVersion: "formatVersion"
        case .unknownKind: "kind"
        case .badID, .reservedID: "id"
        case .reservedSettingsKey: "settingsKey"
        case .readsKeyboardOrMouse: "match"
        case .readsProtectedDevice: "match.usagePage"
        case .unknownReplacement, .replacementForOtherApp: "replaces"
        case .replacementTeam: "team"
        case .replacementUsesProvider: "provider"
        case .appleDevice: "match.vendorId"
        case .reservedPrefix: "prefix"
        case .wrongDevice: "driver"
        case .missing(let path), .wrongType(let path), .duplicateKey(let path), .badCharacter(let path), .textLength(let path, _, _), .badValue(let path, _),
             .tooMany(let path, _), .badDevice(let path, _), .badPath(let path, _), .badLanguage(let path, _):
            path
        case .outsideModule(_, _, let path), .duplicate(_, let path), .badRun(_, let path), .badOpen(_, let path),
             .needsProvider(let path), .needsMotion(let path), .unknownField(let path), .badBlockKeys(let path, _), .alreadyLoaded(_, let path), .needsDriver(_, let path):
            path
        }
    }

    public var description: String { description(for: .recipe) }

    /// An unknown kind that is well formed (lower-case letters, digits and hyphens, as the kinds are): most likely a kind
    /// of a newer Open Orbital, so the sentence says "update", as for a newer `formatVersion`. The code stays `unknown-kind`.
    public var isNewerKind: Bool {
        guard case .unknownKind(let kind) = self else { return false }
        return RecipeValidator.matches(kind, RecipeValidator.kindPattern)
    }

    /// What a refusal is about: a recipe, or a layout file (`LayoutValidator` shares the recipe validator's checks and
    /// errors, and says "layout" in its sentences).
    public enum Subject: Sendable {
        case recipe
        case layout
    }

    /// The sentence for the user, about a recipe or a layout file.
    public func description(for subject: Subject) -> String { RecipeText.cleaned(sentence(subject)) }

    /// Each case is a whole sentence for a recipe and another for a layout file (one key each), with the same words today.
    private func sentence(_ subject: Subject) -> String {
        let q = { (text: String) in RecipeText.quote(text) }
        let recipe = subject == .recipe
        switch self {
        case .tooBig(let bytes):
            let values = ["kb": String(bytes / 1024)]
            return recipe ? tr("error.recipe.read.tooBig", "This recipe is {kb} KB; a recipe may be at most 2 MB.", values)
                          : tr("error.layout.read.tooBig", "This layout is {kb} KB; a layout file may be at most 256 KB.", values)
        case .notUTF8:
            return recipe ? tr("error.recipe.read.notUTF8", "This recipe is not UTF-8 text.")
                          : tr("error.layout.read.notUTF8", "This layout is not UTF-8 text.")
        case .notJSON:
            return recipe ? tr("error.recipe.read.notJSON", "This recipe is not a JSON object.")
                          : tr("error.layout.read.notJSON", "This layout is not a JSON object.")
        case .duplicateKey(let field):
            return recipe ? tr("error.recipe.read.duplicateKey", "The recipe names {field} twice in one object.", ["field": field])
                          : tr("error.layout.read.duplicateKey", "The layout names {field} twice in one object.", ["field": field])
        case .tooDeep:
            let values = ["max": String(RecipeValidator.maxDepth)]
            return recipe ? tr("error.recipe.read.tooDeep", "This recipe is nested more than {max} levels deep.", values)
                          : tr("error.layout.read.tooDeep", "This layout is nested more than {max} levels deep.", values)
        case .notARecipe:
            return recipe ? tr("error.recipe.read.notARecipe", "This file is not an Open Orbital recipe.")
                          : tr("error.layout.read.notARecipe", "This file is not an Open Orbital layout.")
        case .newerVersion(let version):
            return recipe
                ? tr("error.recipe.read.newerVersion", "This recipe was written for a newer Open Orbital (format {version}). Update Open Orbital to use it.",
                     ["version": String(version)])
                : tr("error.layout.read.newerVersion", "This layout was saved by a newer Open Orbital (format {version}). Update Open Orbital to open it.",
                     ["version": String(version)])
        case .unknownKind(let kind) where recipe && isNewerKind:
            return tr("error.recipe.read.newerKind",
                      "This recipe is of a kind this version doesn't know, {kind}: it was written for a newer Open Orbital. Update Open Orbital to use it.",
                      ["kind": q(kind)])
        case .unknownKind(let kind):
            return recipe ? tr("error.recipe.read.unknownKind", "This version of Open Orbital can't read recipes of kind {kind}.", ["kind": q(kind)])
                          : tr("error.layout.read.unknownKind", "This version of Open Orbital can't read layouts of kind {kind}.", ["kind": q(kind)])
        case .missing(let field):
            return recipe ? tr("error.recipe.read.missing", "The recipe has no {field}.", ["field": field])
                          : tr("error.layout.read.missing", "The layout has no {field}.", ["field": field])
        case .wrongType(let field):
            return recipe ? tr("error.recipe.read.wrongType", "The recipe's {field} has the wrong type.", ["field": field])
                          : tr("error.layout.read.wrongType", "The layout's {field} has the wrong type.", ["field": field])
        case .badID(let id):
            return recipe
                ? tr("error.recipe.read.badID", "{id} is not a recipe id: use 1 to 64 lower-case letters, digits, dots and hyphens.", ["id": q(id)])
                : tr("error.layout.read.badID", "{id} is not a layout id: use 1 to 64 lower-case letters, digits, dots and hyphens.", ["id": q(id)])
        case .reservedID(let id):
            return tr("error.recipe.read.reservedID", "{id} is reserved for the recipes that come with Open Orbital.", ["id": q(id)])
        case .badCharacter(let field):
            return recipe
                ? tr("error.recipe.read.badCharacter", "The recipe's {field} holds a control, format, line-break or direction character.", ["field": field])
                : tr("error.layout.read.badCharacter", "The layout's {field} holds a control, format, line-break or direction character.", ["field": field])
        case .textLength(let field, let min, let max):
            let values = ["field": field, "min": String(min), "max": String(max)]
            if min > 0 {
                return recipe ? tr("error.recipe.read.textLength", "The recipe's {field} must be {min} to {max} characters long.", values)
                              : tr("error.layout.read.textLength", "The layout's {field} must be {min} to {max} characters long.", values)
            }
            return recipe ? tr("error.recipe.read.textMax", "The recipe's {field} may be at most {max} characters long.", values)
                          : tr("error.layout.read.textMax", "The layout's {field} may be at most {max} characters long.", values)
        case .badValue(let field, let value):
            return recipe ? tr("error.recipe.read.badValue", "The recipe's {field} {value} is not allowed there.", ["field": field, "value": q(value)])
                          : tr("error.layout.read.badValue", "The layout's {field} {value} is not allowed there.", ["field": field, "value": q(value)])
        case .tooMany(let field, let max):
            return recipe ? tr("error.recipe.read.tooMany", "The recipe's {field} has more than {max} entries.", ["field": field, "max": String(max)])
                          : tr("error.layout.read.tooMany", "The layout's {field} has more than {max} entries.", ["field": field, "max": String(max)])
        case .outsideModule(let id, _, let field):
            return recipe
                ? tr("error.recipe.read.outsideModule", "The recipe's {field} {id} must start with the recipe's module and a dot.", ["field": field, "id": q(id)])
                : tr("error.layout.read.outsideModule", "The layout's {field} {id} must start with the recipe's module and a dot.", ["field": field, "id": q(id)])
        case .duplicate(let value, let field):
            return recipe ? tr("error.recipe.read.duplicate", "The recipe's {field} names {value} a second time.", ["field": field, "value": q(value)])
                          : tr("error.layout.read.duplicate", "The layout's {field} names {value} a second time.", ["field": field, "value": q(value)])
        case .badRun(let run, let field):
            return recipe ? tr("error.recipe.read.badRun", "The recipe's {field} {run} is not an action a recipe can run.", ["field": field, "run": q(run)])
                          : tr("error.layout.read.badRun", "The layout's {field} {run} is not an action a layout can run.", ["field": field, "run": q(run)])
        case .badOpen(let thing, let field):
            let values = ["field": field, "thing": q(thing)]
            return recipe
                ? tr("error.recipe.read.badOpen", "The recipe's {field} opens {thing}: only an https link or an app's bundle id may be opened.", values)
                : tr("error.layout.read.badOpen", "The layout's {field} opens {thing}: only an https, http or mailto link or an app's bundle id may be opened.", values)
        case .needsProvider(let field):
            return recipe ? tr("error.recipe.read.needsProvider", "The recipe's {field} needs a provider, and the recipe names none.", ["field": field])
                          : tr("error.layout.read.needsProvider", "The layout's {field} needs a provider, and the layout names none.", ["field": field])
        case .needsMotion(let field):
            return tr("error.recipe.read.needsMotion", "The recipe's {field} needs motion, and the recipe has none.", ["field": field])
        case .unknownField(let field):
            return tr("error.recipe.read.unknownField", "This version of Open Orbital doesn't know the recipe's {field}.", ["field": field])
        case .badBlockKeys(let field, let reason):
            return recipe ? tr("error.recipe.read.badBlockKeys", "The recipe's {field}: {reason}.", ["field": field, "reason": reason])
                          : tr("error.layout.read.badBlockKeys", "The layout's {field}: {reason}.", ["field": field, "reason": reason])
        case .alreadyLoaded(let value, let field):
            return recipe ? tr("error.recipe.read.alreadyLoaded", "Another recipe already has the {field} {value}.", ["field": field, "value": q(value)])
                          : tr("error.layout.read.alreadyLoaded", "Another layout already has the {field} {value}.", ["field": field, "value": q(value)])
        case .reservedSettingsKey(let key):
            return tr("error.recipe.device.reservedSettingsKey", "The settingsKey {key} is reserved for the devices that come with Open Orbital.", ["key": q(key)])
        case .readsKeyboardOrMouse(let match):
            return tr("error.recipe.device.readsKeyboardOrMouse",
                      "The recipe would read {match}, a keyboard, keypad, mouse, pen or touch interface: a recipe can never read one.", ["match": match])
        case .unknownReplacement(let id):
            return tr("error.recipe.read.unknownReplacement",
                      "The recipe replaces {id}, which is not a recipe for an app that comes with this version of Open Orbital.", ["id": q(id)])
        case .replacementForOtherApp(let id, let builtInApp, let app):
            return tr("error.recipe.read.replacementForOtherApp",
                      "The recipe replaces {id}, which is Open Orbital's own recipe for {builtInApp}, but the recipe is for {app}: a recipe can only replace the one for its own app.",
                      ["id": q(id), "builtInApp": q(builtInApp), "app": q(app)])
        case .replacementTeam(let team):
            return tr("error.recipe.read.replacementTeam",
                      "A recipe that replaces a built-in one can't name the developer team {team}: only the built-in recipe's own team, or none.",
                      ["team": q(team)])
        case .replacementUsesProvider(let provider):
            return tr("error.recipe.read.replacementUsesProvider",
                      "A recipe that replaces a built-in one can't use the built-in part {provider}: it brings its own commands.", ["provider": q(provider)])
        case .readsProtectedDevice(let match):
            return tr("error.recipe.device.readsProtectedDevice",
                      "The recipe would read {match}, a security key, phone keypad, Unicode or Braille keyboard, or card reader: a recipe can never read one.",
                      ["match": match])
        case .needsDriver(let what, _):
            return tr("error.recipe.device.needsDriver", "The device's {what} needs a driver that provides it.", ["what": what])
        case .wrongDevice(let driver, let match):
            return tr("error.recipe.device.wrongDevice", "The driver {driver} does not drive the device {match}.", ["driver": driver, "match": match])
        case .badDevice(let field, let reason):
            return recipe ? tr("error.recipe.device.bad", "The recipe's {field}: {reason}.", ["field": field, "reason": reason])
                          : tr("error.layout.device.bad", "The layout's {field}: {reason}.", ["field": field, "reason": reason])
        case .appleDevice(let vendor):
            return recipe ? tr("error.recipe.device.apple", "The recipe names the vendor {vendor}, an Apple device: a recipe can never read one.", ["vendor": vendor])
                          : tr("error.layout.device.apple", "The layout names the vendor {vendor}, an Apple device: a recipe can never read one.", ["vendor": vendor])
        case .badPath(let field, let reason):
            return recipe ? tr("error.recipe.icons.badPath", "The recipe's {field}: {reason}.", ["field": field, "reason": reason])
                          : tr("error.layout.icons.badPath", "The layout's {field}: {reason}.", ["field": field, "reason": reason])
        case .badLanguage(let field, let refusal): return refusal.sentence(at: field)
        case .reservedPrefix(let prefix):
            return tr("error.recipe.icons.reservedPrefix", "The prefix {prefix} is reserved: choose another short name for the icon set.", ["prefix": q(prefix)])
        }
    }
}
