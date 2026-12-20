import Foundation

// The loaded recipes (docs/history/PLAN-open-platform.md, "Registry"). `ModuleCatalog` reads its modules from here. The
// settings pane and the device screen read it from different threads, so every access takes the lock.
//
// Two sources (stage B, step B4): the built-in recipes load first; the recipes the user added (`setUserRecipes`, from
// `RecipeApprovals`) after them, all replaced in one change. An added recipe that clashes with a built-in one is set
// aside, one that clashes with an added one loaded before it too: neither loads, both are listed as problems, and
// nothing is deleted. The tombstones of removed recipes (`recipes.removed`) stay known, so a key that needs one says so.

/// The recipes the user added, as `RecipeApprovals` reads them: what may load, the tombstones, and the problems found.
public struct UserRecipes: Sendable {
    public var recipes: [ValidatedRecipe]
    public var removed: [String: RemovedRecipeRecord]
    public var problems: [RecipeProblem]
    public init(recipes: [ValidatedRecipe] = [], removed: [String: RemovedRecipeRecord] = [:], problems: [RecipeProblem] = []) {
        self.recipes = recipes; self.removed = removed; self.problems = problems
    }
}

public final class RecipeRegistry: @unchecked Sendable {
    /// The app's registry: the built-in recipes, loaded on first use.
    public static let shared = RecipeRegistry(loader: { RecipeRegistry.builtInRecipes(languages: RecipeFiles.builtInLanguagesFolder) },
                                              strings: .shared)

    /// A registry for the current task and the tasks it starts (tests: run code with no recipes, or with chosen ones).
    @TaskLocal public static var override: RecipeRegistry?

    /// The registry in use: the task's override, else `shared`.
    public static var current: RecipeRegistry { override ?? shared }

    /// Posted (object: the registry) after its recipes or the switched-off ids changed. Posted on the thread that made the
    /// change, after the lock is released.
    public static let didChange = Notification.Name("OpenOrbital.recipeRegistryChanged")

    let lock = NSLock()
    /// Loads the built-in recipes; kept for `reload`.
    private let loader: (@Sendable () -> (recipes: [ValidatedRecipe], problems: [String]))?
    private var loaded = false
    /// Every recipe that passed, switched on or off, in the order it was added.
    var stored: [ValidatedRecipe] = []
    /// Ids the user switched off (`recipes.off`): such a recipe stays known but nothing uses it.
    var off: Set<String> = []
    private var cachedModules: [ModuleInfo] = []
    private var storedProblems: [RecipeProblem] = []
    /// The added recipes as last given (`setUserRecipes`), kept so `reload` can load them again after the built-in ones.
    private var userInputStorage = UserRecipes()
    /// Added recipes that clash with a loaded one: known (their keys can name them), never loaded.
    private var setAside: [ValidatedRecipe] = []
    /// Problems of the added recipes: the folder scan's, and the clashes.
    private var userProblems: [RecipeProblem] = []
    /// Reads the added recipes for `reloadUserRecipes` (the app and the pane set it; nil: none).
    private var userLoader: (@Sendable () -> UserRecipes)?
    /// The language lookup the language recipes in use are installed into (`RecipeRegistry+Language.swift`).
    let strings: Strings?
    /// The language recipes may have changed: install them again after the lock is released.
    var languagesDirty = false
    /// What the last install put into `strings`, and the problems it found.
    var installedLanguages: [LanguageTableKey: LanguageTable] = [:]
    var languageProblems: [RecipeProblem] = []
    /// Held while installing into `strings` (recursive: a listener of `Strings.didChange` may read the registry).
    let languageLock = NSRecursiveLock()

    /// An empty registry. With `strings`, its language recipes in use are installed there.
    public init(strings: Strings? = nil) { loader = nil; self.strings = strings }

    /// A registry with these recipes, in this order (refused as `add` refuses them).
    public convenience init(_ recipes: [ValidatedRecipe], off: Set<String> = []) throws {
        self.init()
        for recipe in recipes { try add(recipe) }
        setSwitchedOff(off)
    }

    /// A registry that loads its recipes with `loader` on first use (and again on `reload`).
    public init(loader: @escaping @Sendable () -> (recipes: [ValidatedRecipe], problems: [String]), strings: Strings? = nil) {
        self.loader = loader; self.strings = strings
    }

    /// Runs `body` with the lock held, after loading the built-in recipes if that has not happened yet.
    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        loadIfNeeded()
        let install = languagesDirty && strings != nil
        defer {
            lock.unlock()
            if install { installLanguages() }
        }
        return try body()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        languagesDirty = true
        guard let loader else { return }
        let (recipes, problems) = loader()
        storedProblems += problems.map(Self.builtInProblem)
        for recipe in recipes {
            do { try insert(recipe) } catch { storedProblems.append(.builtInBroken(file: recipe.id, sentence: "\(error)")) }
        }
    }

    /// A built-in loader's line ("file: sentence") as a problem.
    private static func builtInProblem(_ line: String) -> RecipeProblem {
        guard let colon = line.range(of: ": ") else { return .builtInBroken(file: "", sentence: line) }
        return .builtInBroken(file: String(line[..<colon.lowerBound]), sentence: String(line[colon.upperBound...]))
    }

    /// Runs a change with the lock held and tells the listeners afterwards when it changed anything.
    private func change<T>(_ body: () throws -> (T, changed: Bool)) rethrows -> T {
        lock.lock()
        loadIfNeeded()
        let result: (T, changed: Bool)
        do { result = try body() } catch { lock.unlock(); throw error }
        if result.changed { refreshCache(); languagesDirty = true }
        let install = languagesDirty && strings != nil
        lock.unlock()
        if install { installLanguages() }
        if result.changed { NotificationCenter.default.post(name: Self.didChange, object: self) }
        return result.0
    }

    /// Adds a recipe. Refuses one whose id, module, app, command ids, block kinds, screen layer or icon set prefix another
    /// recipe has (switched off or not).
    public func add(_ recipe: ValidatedRecipe) throws { try change { try insert(recipe); return ((), true) } }

    /// Removes a recipe. True when there was one with this id.
    @discardableResult
    public func remove(id: String) -> Bool {
        change {
            let before = stored.count
            stored.removeAll { $0.id == id }
            return (stored.count != before, stored.count != before)
        }
    }

    /// Forgets every recipe and loads the built-in ones again, then the added ones as last given (the switched-off ids
    /// and the tombstones stay).
    public func reload() {
        change {
            stored = []; storedProblems = []; loaded = false; setAside = []; userProblems = []
            loadIfNeeded()
            applyUser()
            return ((), true)
        }
    }

    // MARK: Added recipes

    /// Replaces every added recipe (source `.user`) in one change, after the built-in ones, and tells the listeners once
    /// (only when something changed). `recipes` load in the order given (`RecipeApprovals` gives file-name order of
    /// `Approved/`); one that clashes with a loaded recipe, switched off or not, is set aside. `removed` replaces the
    /// tombstones (nil keeps them); `problems` are the folder scan's. Returns the added recipes' problems.
    /// `off`, when given, replaces the switched-off ids in the same change (removing a recipe takes its id out).
    @discardableResult
    public func setUserRecipes(_ recipes: [ValidatedRecipe], removed: [String: RemovedRecipeRecord]? = nil,
                               problems: [RecipeProblem] = [], off newOff: Set<String>? = nil) -> [RecipeProblem] {
        change {
            let before = (stored, setAside, userInputStorage.removed, userProblems, off)
            userInputStorage = UserRecipes(recipes: recipes, removed: removed ?? userInputStorage.removed, problems: problems)
            if let newOff { off = newOff }
            applyUser()
            let changed = before.0 != stored || before.1 != setAside || before.2 != userInputStorage.removed || before.3 != userProblems
                || before.4 != off
            return (userProblems, changed)
        }
    }

    /// The added recipes as last given to `setUserRecipes` (loaded or set aside), with their tombstones and problems.
    public var userInput: UserRecipes { locked { userInputStorage } }

    /// Reads the added recipes again with the loader set by `setUserLoader` and applies them (`setUserRecipes`). The pane
    /// calls this when the app says the recipes changed. Without a loader nothing changes.
    @discardableResult
    public func reloadUserRecipes() -> [RecipeProblem] {
        let loader = locked { userLoader }
        guard let loader else { return userProblemsNow }
        let user = loader()
        return setUserRecipes(user.recipes, removed: user.removed, problems: user.problems)
    }

    /// Sets what `reloadUserRecipes` reads the added recipes with (it does not read them yet).
    public func setUserLoader(_ loader: (@Sendable () -> UserRecipes)?) { locked { userLoader = loader } }

    private var userProblemsNow: [RecipeProblem] { locked { userProblems } }

    /// With the lock held: takes every added recipe out, and puts the given ones in again after the built-in ones.
    private func applyUser() {
        stored.removeAll { $0.source == .user }
        setAside = []
        var problems = userInputStorage.problems
        var seen = Set<String>()
        for recipe in userInputStorage.recipes {
            // A second recipe with one id never loads.
            if recipe.device != nil && !RecipeInbox.acceptsDeviceRecipes { continue }
            guard seen.insert(recipe.id).inserted else { continue }
            if let (found, error) = conflict(recipe) {
                setAside.append(recipe)
                // A `replaces` that names no built-in recipe for this app (or another team): no other recipe to name.
                guard let other = found else {
                    problems.append(.unreadable(file: recipe.id, code: error.code, sentence: error.description))
                    continue
                }
                let what = RecipeProblem.what(error)
                problems.append(other.source == .builtIn
                    ? .setAside(id: recipe.id, name: recipe.recipe.header.name, builtIn: other.recipe.header.name, what: what)
                    : .clash(id: recipe.id, name: recipe.recipe.header.name, other: other.recipe.header.name, what: what))
                continue
            }
            stored.append(recipe)
        }
        userProblems = problems
        refreshCache()
    }

    /// The added recipes set aside because they clash with a loaded one.
    public var setAsideRecipes: [ValidatedRecipe] { locked { setAside } }

    /// The tombstones the registry knows (`recipes.removed`).
    public var removedRecipes: [String: RemovedRecipeRecord] { locked { userInputStorage.removed } }

    /// The added recipes in use or switched off (source `.user`), in the order they loaded.
    public var userRecipes: [ValidatedRecipe] { locked { stored.filter { $0.source == .user } } }

    // MARK: Unavailable

    /// Modules whose keys show as unavailable, with the name of the recipe they need: recipes switched off, added recipes
    /// set aside, and removed ones (their tombstones). A module that is loaded and on is never in it.
    public var unavailableModules: [String: String] {
        let found: [(module: String, name: String, app: AppRecipe?)] = locked {
            unavailableApps().filter { !Block.reservedKinds.contains($0.module) }
        }
        var out: [String: String] = [:]
        for (module, name, app) in found where out[module] == nil { out[module] = app.map(shownName) ?? name }
        return out
    }

    /// The name an unavailable recipe shows. Called without the lock (it reads the registry again).
    private func shownName(_ app: AppRecipe) -> String { app.shownName(registry: self) }

    /// A command of a recipe that is switched off, set aside or removed: the recipe's name and the command's label (a
    /// removed recipe's label is gone: its command id stands in).
    public func unavailableCommand(_ id: String) -> (recipe: String, label: String)? {
        let found = locked { () -> (AppRecipe, AppRecipe.Command)? in
            for app in knownButUnavailableApps() { if let command = app.commands.first(where: { $0.id == id }) { return (app, command) } }
            return nil
        }
        if let (app, command) = found { return (shownName(app), app.shownLabel(command, registry: self)) }
        return locked { tombstone(forID: id) }.map { ($0, id) }
    }

    /// A block of a recipe that is switched off, set aside or removed: the recipe's name and the block's label (a removed
    /// recipe's block kind stands in for its label).
    public func unavailableBlock(_ kind: String) -> (recipe: String, label: String)? {
        let found = locked { () -> (AppRecipe, AppRecipe.Block)? in
            for app in knownButUnavailableApps() { if let block = app.blocks.first(where: { $0.kind == kind }) { return (app, block) } }
            return nil
        }
        if let (app, block) = found { return (shownName(app), app.shownLabel(block, registry: self)) }
        return locked { tombstone(forID: kind) }.map { ($0, kind) }
    }

    /// The name of the switched-off or set-aside recipe whose screen is this layer.
    public func unavailableLayer(_ id: String) -> String? {
        locked { knownButUnavailableApps().first { $0.screen?.layer == id } }.map(shownName)
    }

    /// With the lock held: the app recipes known but not in use (switched off, then set aside). A set-aside recipe whose
    /// module a loaded recipe has (the clash itself) is left out: that module's keys belong to the loaded one.
    private func knownButUnavailableApps() -> [AppRecipe] {
        let modules = Set(stored.compactMap { $0.app?.module })
        return stored.filter { isInactive($0.id) }.compactMap(\.app) + setAside.compactMap(\.app).filter { !modules.contains($0.module) }
    }

    /// With the lock held: module → recipe name, for every unavailable module, switched-off and set-aside ones first.
    private func unavailableApps() -> [(module: String, name: String, app: AppRecipe?)] {
        let known = knownButUnavailableApps().map { (module: $0.module, name: $0.name, app: Optional($0)) }
        let tombstones = userInputStorage.removed.sorted { $0.key < $1.key }.compactMap { _, record -> (module: String, name: String, app: AppRecipe?)? in
            guard record.kind == .app, record.isUsable, let module = record.module, !isKnownModule(module) else { return nil }
            return (module, record.name, nil)
        }
        return known + tombstones
    }

    /// With the lock held: the tombstone's recipe name for a command id or block kind (`<module>.…`) whose module no
    /// loaded or set-aside recipe has.
    private func tombstone(forID id: String) -> String? {
        guard let dot = id.firstIndex(of: "."), dot != id.startIndex else { return nil }
        let module = String(id[..<dot])
        guard RemovedRecipeRecord.isUsable(module), !isKnownModule(module) else { return nil }
        return userInputStorage.removed.sorted { $0.key < $1.key }
            .first { $0.value.kind == .app && $0.value.isUsable && $0.value.module == module }?.value.name
    }

    private func isKnownModule(_ module: String) -> Bool {
        stored.contains { $0.app?.module == module } || setAside.contains { $0.app?.module == module }
    }

    /// The recipes the user switched off (`AppSettings.recipesOff`). Takes effect at once; listeners are told.
    public func setSwitchedOff(_ ids: Set<String>) {
        change {
            let changed = ids != off
            off = ids
            return ((), changed)
        }
    }

    private func insert(_ recipe: ValidatedRecipe) throws {
        if let (_, error) = conflict(recipe) { throw error }
        stored.append(recipe)
        refreshCache()
    }

    /// With the lock held: the first loaded recipe (switched off or not) that has this recipe's id, module, app, a
    /// command id, a block kind or its screen layer (for a device: its settings key or match), and the refusal.
    /// `other` is nil for a `replaces` that does not resolve (`replacementCheck`): no loaded recipe to name.
    private func conflict(_ recipe: ValidatedRecipe) -> (ValidatedRecipe?, RecipeError)? {
        // A recipe that replaces a built-in app recipe (`replaces`) does not clash with that one, and only that one, once
        // it is the built-in recipe for the same app (security review, 2026-12-20): it takes its place.
        var replaced: String?
        if let app = recipe.app, let check = replacementCheck(app) {
            switch check {
            case .failure(let error): return (nil, error)
            case .success(let builtIn): replaced = builtIn.id
            }
        }
        let stored = stored.filter { $0.id != replaced || $0.source != .builtIn }
        // An added language file with a built-in one's id loads beside it and is read first, per key (design, section 3).
        if let other = stored.first(where: { $0.id == recipe.id && !Self.languageOverride(recipe, $0) }) {
            return (other, .alreadyLoaded(recipe.id, at: "id"))
        }
        if let app = recipe.app {
            if let other = stored.first(where: { $0.app?.module == app.module }) { return (other, .alreadyLoaded(app.module, at: "module")) }
            if let other = stored.first(where: { $0.app?.app == app.app }) { return (other, .alreadyLoaded(app.app, at: "app")) }
            for (i, command) in app.commands.enumerated() {
                if let other = stored.first(where: { $0.app?.commands.contains { $0.id == command.id } == true }) {
                    return (other, .alreadyLoaded(command.id, at: "commands[\(i)].id"))
                }
            }
            for (i, block) in app.blocks.enumerated() {
                if let other = stored.first(where: { $0.app?.blocks.contains { $0.kind == block.kind } == true }) {
                    return (other, .alreadyLoaded(block.kind, at: "blocks[\(i)].kind"))
                }
            }
            if let layer = app.screen?.layer, let other = stored.first(where: { $0.app?.screen?.layer == layer }) {
                return (other, .alreadyLoaded(layer, at: "screen.layer"))
            }
        }
        if let device = recipe.device {
            if let other = stored.first(where: { $0.device?.settingsKey == device.settingsKey }) {
                return (other, .alreadyLoaded(device.settingsKey, at: "settingsKey"))
            }
            // Two recipes for one vendor and product must both name the interface, and name different ones. A core driver
            // opens every interface on its page (the receiver's), so with a driver's recipe the page alone decides: no
            // added recipe ever shares an interface with a core driver, nor names its driver beside the built-in recipe.
            for other in stored {
                guard let theirs = other.device, theirs.match.vendorID == device.match.vendorID,
                      theirs.match.productID == device.match.productID else { continue }
                guard let page = device.match.usagePage, let otherPage = theirs.match.usagePage,
                      page != otherPage || (device.match.usage != theirs.match.usage && device.knownDriver == nil && theirs.knownDriver == nil) else {
                    return (other, .alreadyLoaded(device.match.text, at: "match"))
                }
            }
        }
        if let set = recipe.iconSet, let other = stored.first(where: { $0.iconSet?.prefix == set.prefix }) {
            return (other, .alreadyLoaded(set.prefix, at: "prefix"))
        }
        return nil
    }

    /// The loaded recipe that `recipe` clashes with, and the refusal: what `setUserRecipes` would set aside it for.
    /// `OpenOrbital --validate-recipe` asks it of a registry of the built-in recipes, so the check refuses what the app does.
    func clash(with recipe: ValidatedRecipe) -> (ValidatedRecipe?, RecipeError)? { locked { conflict(recipe) } }

    // MARK: Replacing a built-in recipe

    /// With the lock held: the built-in app recipe with this id for this app (bundle id), which an added recipe for that
    /// app may replace; nil when there is none.
    func replaceable(_ id: String, for app: String) -> ValidatedRecipe? {
        stored.first { $0.id == id && $0.source == .builtIn && $0.app?.app == app }
    }

    /// With the lock held: the built-in recipe an app recipe's `replaces` names, or why it may not replace it: no built-in
    /// app recipe has that id (`unknownReplacement`), it is for another app (`replacementForOtherApp`), or the recipe names
    /// another developer team than the built-in one (`replacementTeam`: the team admits programs to the motion stream
    /// without a question). Nil for a recipe without `replaces`.
    func replacementCheck(_ app: AppRecipe) -> Result<ValidatedRecipe, RecipeError>? {
        guard let target = app.replaces else { return nil }
        guard let builtIn = stored.first(where: { $0.id == target && $0.source == .builtIn }), let theirs = builtIn.app else {
            return .failure(.unknownReplacement(target))
        }
        guard theirs.app == app.app else { return .failure(.replacementForOtherApp(target, builtInApp: theirs.app, app: app.app)) }
        if let team = app.team, team != theirs.team { return .failure(.replacementTeam(team)) }
        return .success(builtIn)
    }

    /// With the lock held: the built-in recipes an added recipe in use replaces. They are set aside as if switched off;
    /// switching the added recipe off, or removing it, brings them back.
    private var replacedIDs: Set<String> {
        Set(stored.filter { $0.source == .user && !off.contains($0.id) }.compactMap { recipe -> String? in
            guard let app = recipe.app, case .success(let builtIn)? = replacementCheck(app) else { return nil }
            return builtIn.id
        })
    }

    /// With the lock held: not in use, because switched off or replaced.
    private func isInactive(_ id: String) -> Bool { off.contains(id) || replacedIDs.contains(id) }

    /// The added recipe in use that replaces this built-in recipe, if any.
    public func replacement(of id: String) -> ValidatedRecipe? {
        locked {
            stored.first { recipe in
                guard recipe.source == .user, !off.contains(recipe.id), let app = recipe.app, case .success(let builtIn)? = replacementCheck(app) else { return false }
                return builtIn.id == id
            }
        }
    }

    /// True when this built-in recipe is replaced by an added recipe in use.
    public func isReplaced(_ id: String) -> Bool { locked { replacedIDs.contains(id) } }

    /// The built-in app recipe `recipe` replaces, or the refusal when its `replaces` names none (for `--validate-recipe`).
    func replacementTarget(of recipe: ValidatedRecipe) -> Result<ValidatedRecipe, RecipeError>? {
        guard let app = recipe.app else { return nil }
        return locked { replacementCheck(app) }
    }

    private func refreshCache() {
        cachedModules = stored.filter { !isInactive($0.id) }.compactMap(\.app).map(ModuleInfo.init)
    }

    /// The recipes in use (switched on), in the order they were loaded.
    public var recipes: [ValidatedRecipe] { locked { stored.filter { !isInactive($0.id) } } }

    /// Every known recipe, also the switched-off ones (the settings list them with a switch).
    public var allRecipes: [ValidatedRecipe] { locked { stored } }

    /// The app recipes in use.
    public var apps: [AppRecipe] { locked { stored.filter { !isInactive($0.id) }.compactMap(\.app) } }

    /// The app recipes that are known but switched off.
    public var switchedOffApps: [AppRecipe] { locked { stored.filter { off.contains($0.id) }.compactMap(\.app) } }

    /// The app recipes in use as the settings see them.
    public var modules: [ModuleInfo] { locked { cachedModules } }

    /// The device recipes in use.
    public var devices: [DeviceRecipe] { locked { stored.filter { !isInactive($0.id) }.compactMap(\.device) } }

    /// Every known device recipe, also the switched-off ones (the settings list them with a switch).
    public var allDevices: [DeviceRecipe] { locked { stored.compactMap(\.device) } }

    /// The device recipes in use that name this driver: the driver runs only while there is one (design, step 8).
    public func devices(driver: String) -> [DeviceRecipe] { devices.filter { $0.driver == driver } }

    /// The device recipe stored under this settings key, in use or not.
    public func device(settingsKey: String) -> DeviceRecipe? { allDevices.first { $0.settingsKey == settingsKey } }

    /// The device recipe for these ids, in use or not. A recipe that names the interface (page, usage) wins over one that
    /// does not; with no page given, the first recipe for the vendor and product.
    public func device(vendorID: Int, productID: Int, usagePage: Int? = nil, usage: Int? = nil) -> DeviceRecipe? {
        let candidates = allDevices.filter { $0.match.vendorID == vendorID && $0.match.productID == productID }
        guard let usagePage else { return candidates.first }
        return candidates.first { $0.match.usagePage == usagePage && ($0.match.usage == nil || $0.match.usage == usage) }
            ?? candidates.first { $0.match.usagePage == nil }
    }

    /// The icon sets in use, in the order they were loaded (`IconLibrary` draws from them).
    public var iconSets: [IconSetRecipe] { locked { stored.filter { !isInactive($0.id) }.compactMap(\.iconSet) } }

    /// The core providers that a recipe in use names.
    public var providers: Set<String> { Set(apps.compactMap(\.provider)) }

    /// The recipe with this id, in use or not.
    public func recipe(id: String) -> ValidatedRecipe? { locked { stored.first { $0.id == id } } }

    public func isSwitchedOff(_ id: String) -> Bool { locked { off.contains(id) } }

    /// The ids switched off (also ids of recipes that are not loaded: the setting keeps them).
    public var switchedOff: Set<String> { locked { off } }

    /// What is wrong: built-in recipes that could not be loaded (a broken build; the tests keep those empty), then the
    /// added recipes' problems (the folder scan's, and the clashes).
    public var problems: [RecipeProblem] { locked { storedProblems + userProblems + languageProblems } }

    // MARK: Built-in recipes

    /// Every `.openorbital-recipe` file in the built-in folder, by file name, read as built-in recipes; then those of the
    /// built-in languages folder (optional: a build without languages has none), which must all be of kind `language`.
    public static func builtInRecipes(in folder: URL? = RecipeFiles.builtInFolder,
                                      languages: URL? = nil) -> (recipes: [ValidatedRecipe], problems: [String]) {
        guard let folder else { return ([], ["The built-in Recipes folder is missing."]) }
        var recipes: [ValidatedRecipe] = [], problems: [String] = []
        for (place, onlyLanguages) in [(folder, false)] + (languages.map { [($0, true)] } ?? []) {
            let files = ((try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == RecipeValidator.fileExtension }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for file in files {
                do {
                    let data = try Data(contentsOf: file)
                    let recipe = try RecipeValidator.read(data, source: .builtIn)
                    guard !onlyLanguages || recipe.language != nil else { throw RecipeError.unknownKind(recipe.recipe.header.kind) }
                    recipes.append(recipe)
                } catch {
                    problems.append("\(file.lastPathComponent): \(error)")
                }
            }
        }
        return (recipes, problems)
    }
}

/// Where the built-in recipes are: `Resources/Recipes/`, copied into the app's and the pane's bundle by
/// `scripts/build.sh`; in a development build (`swift run`, `swift test`) read from the repository. Core can't use
/// `OpenOrbitalDrawing`'s `Resources`, so it has this small locator of its own.
public enum RecipeFiles {
    private final class Token {}

    public static let folderName = "Recipes"
    /// The built-in language files (`Resources/Languages/`), next to the recipes; nil when the build has none.
    public static let languagesFolderName = "Languages"

    public static var builtInLanguagesFolder: URL? { folder(named: languagesFolderName) }

    public static var builtInFolder: URL? { folder(named: folderName) }

    static func folder(named name: String) -> URL? {
        for bundle in [Bundle(for: Token.self), Bundle.main] {
            if let url = bundle.url(forResource: name, withExtension: nil) { return url }
        }
        guard let repo = SourceTree.root else { return nil }
        let source = repo.appendingPathComponent("Resources").appendingPathComponent(name)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder) && isFolder.boolValue ? source : nil
    }
}
