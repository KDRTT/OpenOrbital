import Foundation

/// Something wrong with the recipes, as the General page lists it (docs/history/PLAN-open-platform.md, "Stage B contract",
/// "Problems"; docs/history/DESIGN-stage-B.md, section 3.5). The case names and `code` are stable: the settings key their buttons
/// on them. Every value that came from a file (a file name, a recipe's name, a clashing value) is quoted in `description`
/// through `RecipeText.quote`, never shown raw.
public enum RecipeProblem: Hashable, Sendable, CustomStringConvertible {
    /// A file in the Recipes folder fails the validator, is over 2 MB, is not a plain file, or is refused for its kind.
    /// `code` is the validator's refusal code, or one of `UnreadableCode`.
    case unreadable(file: String, code: String, sentence: String)
    /// An added recipe clashes with a built-in one (`what`: the field and value, as "the app “com.example.x”"): it is
    /// not loaded and not deleted.
    case setAside(id: String, name: String, builtIn: String, what: String)
    /// An added recipe clashes with another added one, loaded before it.
    case clash(id: String, name: String, other: String, what: String)
    /// An approved recipe has no file in the Recipes folder: it is off until put back or removed.
    case missing(id: String, name: String)
    /// `Approved/<id>…` is gone, has another hash, fails the validator, or is not what was approved.
    case approvedCopyChanged(id: String, name: String)
    /// The Recipes folder has more than `RecipeFolderScan.maxEntries` recipe files; only the first are read.
    case tooMany(count: Int)
    /// A built-in recipe fails (a broken build; the tests keep this empty).
    case builtInBroken(file: String, sentence: String)
    /// `recipes.approved` holds more than `RecipeFolderScan.maxApprovals` approvals; only the first (by id) are read.
    case tooManyApproved(count: Int)

    /// The codes of an unreadable file that are not the validator's.
    public enum UnreadableCode {
        /// A symbolic link, a folder, a device file or a pipe.
        public static let notAFile = "not-a-file"
        /// A file the folder could not open or read.
        public static let cannotRead = "cannot-read"
        /// A device recipe while `RecipeInbox.acceptsDeviceRecipes` is off.
        public static let deviceRecipeLater = "device-recipe-later"
        /// A file with an added recipe's id and another kind (ruling 7).
        public static let otherKind = "other-kind"
    }

    /// Stable: the settings and tests key on it.
    public var code: String {
        switch self {
        case .unreadable: "unreadable"
        case .setAside: "set-aside"
        case .clash: "clash"
        case .missing: "missing"
        case .approvedCopyChanged: "approved-copy-changed"
        case .tooMany: "too-many"
        case .builtInBroken: "built-in-broken"
        case .tooManyApproved: "too-many-approved"
        }
    }

    /// The recipe the problem is about, when it is about one.
    public var recipeID: String? {
        switch self {
        case .setAside(let id, _, _, _), .clash(let id, _, _, _), .missing(let id, _), .approvedCopyChanged(let id, _): id
        case .unreadable, .tooMany, .builtInBroken, .tooManyApproved: nil
        }
    }

    /// The row's text. File text appears only quoted (at most 40 characters, cleaned).
    public var description: String {
        let q = { (text: String) in RecipeText.quote(text) }
        let text: String
        switch self {
        case .unreadable(let file, _, let sentence):
            text = tr("error.recipe.problem.unreadable", "{file} can't be read: {sentence}", ["file": q(file), "sentence": sentence])
        case .setAside(_, let name, let builtIn, let what):
            text = tr("error.recipe.problem.setAside", "{name} is set aside: {builtIn}, which comes with Open Orbital, already has {what}.",
                      ["name": q(name), "builtIn": q(builtIn), "what": what])
        case .clash(_, let name, let other, let what):
            text = tr("error.recipe.problem.clash", "{name} is set aside: {other} already has {what}.", ["name": q(name), "other": q(other), "what": what])
        case .missing(_, let name):
            text = tr("error.recipe.problem.missing", "{name}'s file is no longer in the Recipes folder. It is off.", ["name": q(name)])
        case .approvedCopyChanged(_, let name):
            text = tr("error.recipe.problem.approvedCopyChanged",
                      "{name}'s approved copy changed outside Open Orbital. It is off until you review it again.", ["name": q(name)])
        case .tooMany(let count):
            text = tr("error.recipe.problem.tooMany",
                      "The Recipes folder has {count} recipe files; only the first {max} by name are read. Your added recipes are still found under their own file names; other files past the first {max} are not looked at.",
                      ["count": String(count), "max": String(RecipeFolderScan.maxEntries)])
        case .tooManyApproved(let count):
            text = tr("error.recipe.problem.tooManyApproved", "Open Orbital's settings hold {count} recipe approvals; only the first {max} are read.",
                      ["count": String(count), "max": String(RecipeFolderScan.maxApprovals)])
        case .builtInBroken(let file, let sentence):
            text = tr("error.recipe.problem.builtInBroken", "The built-in recipe {file} can't be read: {sentence}", ["file": q(file), "sentence": sentence])
        }
        return RecipeText.cleaned(text)
    }

    /// The clashing field and value of a registry refusal, as the problem rows say it ("the command id “robotarm.home”").
    /// Each field is a whole phrase with its value inside, so a translation can put the value where its grammar wants it.
    static func what(_ error: RecipeError) -> String {
        guard case .alreadyLoaded(let value, let path) = error else { return error.description }
        let v = ["value": RecipeText.quote(value)]
        switch path {
        case "id": return tr("error.recipe.problem.what.id", "the id {value}", v)
        case "module": return tr("error.recipe.problem.what.module", "the module {value}", v)
        case "app": return tr("error.recipe.problem.what.app", "a recipe for the app {value}", v)
        case "screen.layer": return tr("error.recipe.problem.what.layer", "the screen layer {value}", v)
        case "settingsKey": return tr("error.recipe.problem.what.settingsKey", "the settings key {value}", v)
        case "match": return tr("error.recipe.problem.what.device", "the device {value}", v)
        case "prefix": return tr("error.recipe.problem.what.prefix", "the icon set prefix {value}", v)
        default:
            if path.hasPrefix("commands[") { return tr("error.recipe.problem.what.command", "the command id {value}", v) }
            if path.hasPrefix("blocks[") { return tr("error.recipe.problem.what.block", "the block kind {value}", v) }
            return tr("error.recipe.problem.what.value", "the value {value}", v)
        }
    }
}
