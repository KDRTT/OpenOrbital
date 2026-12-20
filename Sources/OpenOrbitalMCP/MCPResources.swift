import Foundation
import OpenOrbitalCore

// The guides, schemas and examples the helper serves (docs/history/DESIGN-mcp.md, 4.1), and where it finds them. They are the
// repository's own files: scripts/build.sh copies them into OpenOrbital.app/Contents/Resources/MCP/ (guides/, schemas/,
// examples/) and the icon list sits in Contents/Resources/lucide-icons.json. A debug build outside the app reads them
// from the repository. Every file is read once, when the helper starts, from these fixed places; nothing a client sends
// names a file.

/// One file served as an MCP resource. The list is fixed; `resourcesListOnlyNamesFilesThatExist` checks it.
public struct ResourceEntry: Sendable, Equatable {
    public enum Folder: Sendable { case guides, schemas, examples }
    public let uri: String
    public let name: String
    public let title: String
    public let description: String
    public let mimeType: String
    public let folder: Folder
    public let file: String
}

public enum ResourceCatalog {
    public static let entries: [ResourceEntry] = [
        ResourceEntry(uri: "openorbital://guides/README.md", name: "guide-recipes", title: "Recipes: kinds and safety rules",
                      description: "What a recipe is, the kinds, the safety rules every recipe follows, and how to find a device's values.",
                      mimeType: "text/markdown", folder: .guides, file: "README.md"),
        ResourceEntry(uri: "openorbital://guides/app.md", name: "guide-app", title: "Writing an app recipe",
                      description: "Every field of an app recipe: commands, actions, blocks, and what the validator refuses.",
                      mimeType: "text/markdown", folder: .guides, file: "app.md"),
        ResourceEntry(uri: "openorbital://guides/device.md", name: "guide-device", title: "Writing a device recipe",
                      description: "Every field of a device recipe: match, keys, cap, screen, input reports, drawings, translations.",
                      mimeType: "text/markdown", folder: .guides, file: "device.md"),
        ResourceEntry(uri: "openorbital://guides/screen.md", name: "guide-screen", title: "Writing a screen (layout)",
                      description: "Every field of an .openorbital-layout file: blocks, keys, built blocks, icons and colours.",
                      mimeType: "text/markdown", folder: .guides, file: "screen.md"),
        ResourceEntry(uri: "openorbital://guides/icons.md", name: "guide-icons", title: "Writing an icon set",
                      description: "Every field of an icon set: prefix, grid and paths.",
                      mimeType: "text/markdown", folder: .guides, file: "icons.md"),
        ResourceEntry(uri: "openorbital://guides/language.md", name: "guide-language", title: "Writing a language file",
                      description: "Translations of Open Orbital's own texts or of one recipe's: keys, placeholders, plural forms.",
                      mimeType: "text/markdown", folder: .guides, file: "language.md"),
        ResourceEntry(uri: "openorbital://schemas/recipe-app-1.schema.json", name: "schema-app-1", title: "JSON Schema: app recipe, version 1",
                      description: "The shape of an app recipe. The validator checks a few more rules; the guide explains them.",
                      mimeType: "application/schema+json", folder: .schemas, file: "recipe-app-1.schema.json"),
        ResourceEntry(uri: "openorbital://schemas/recipe-app-2.schema.json", name: "schema-app-2", title: "JSON Schema: app recipe, version 2",
                      description: "Version 1 plus the motion stream: motion, run stream, live blocks, contexts. Only for an app that speaks the stream.",
                      mimeType: "application/schema+json", folder: .schemas, file: "recipe-app-2.schema.json"),
        ResourceEntry(uri: "openorbital://schemas/recipe-device-1.schema.json", name: "schema-device-1", title: "JSON Schema: device recipe, version 1",
                      description: "The shape of a device recipe. The validator checks a few more rules; the guide explains them.",
                      mimeType: "application/schema+json", folder: .schemas, file: "recipe-device-1.schema.json"),
        ResourceEntry(uri: "openorbital://schemas/layout-1.schema.json", name: "schema-layout-1", title: "JSON Schema: layout, version 1",
                      description: "The shape of an .openorbital-layout file: one screen and the side keys of one device, for one app.",
                      mimeType: "application/schema+json", folder: .schemas, file: "layout-1.schema.json"),
        ResourceEntry(uri: "openorbital://schemas/layout-2.schema.json", name: "schema-layout-2", title: "JSON Schema: layout, version 2",
                      description: "Every screen of one app in one file: its own screen and one for each of its modes, for one device.",
                      mimeType: "application/schema+json", folder: .schemas, file: "layout-2.schema.json"),
        ResourceEntry(uri: "openorbital://schemas/recipe-icons-1.schema.json", name: "schema-icons-1", title: "JSON Schema: icon set, version 1",
                      description: "The shape of an icon set. The validator checks a few more rules; the guide explains them.",
                      mimeType: "application/schema+json", folder: .schemas, file: "recipe-icons-1.schema.json"),
        ResourceEntry(uri: "openorbital://schemas/recipe-language-1.schema.json", name: "schema-language-1", title: "JSON Schema: language file, version 1",
                      description: "The shape of a language file. The validator checks a few more rules; the guide explains them.",
                      mimeType: "application/schema+json", folder: .schemas, file: "recipe-language-1.schema.json"),
        ResourceEntry(uri: "openorbital://examples/app-1-robotarm.openorbital-recipe", name: "example-app-1", title: "Example app recipe (robot arm)",
                      description: "A complete, valid app recipe, given as data inside <openorbital-data>.",
                      mimeType: "text/plain", folder: .examples, file: "app-1-robotarm.openorbital-recipe"),
        ResourceEntry(uri: "openorbital://examples/app-2-robotarm.openorbital-recipe", name: "example-app-2", title: "Example app recipe, version 2 (motion stream)",
                      description: "A complete, valid app recipe that uses the motion stream, given as data inside <openorbital-data>.",
                      mimeType: "text/plain", folder: .examples, file: "app-2-robotarm.openorbital-recipe"),
        ResourceEntry(uri: "openorbital://examples/device-1-sixkeys.openorbital-recipe", name: "example-device-1", title: "Example device recipe (six keys)",
                      description: "A complete, valid device recipe, given as data inside <openorbital-data>.",
                      mimeType: "text/plain", folder: .examples, file: "device-1-sixkeys.openorbital-recipe"),
        ResourceEntry(uri: "openorbital://examples/layout-1-example.openorbital-layout", name: "example-layout-1", title: "Example layout (robot arm)",
                      description: "A complete, valid layout for the SpaceMouse Enterprise, given as data inside <openorbital-data>.",
                      mimeType: "text/plain", folder: .examples, file: "layout-1-example.openorbital-layout"),
        ResourceEntry(uri: "openorbital://examples/layout-2-example.openorbital-layout", name: "example-layout-2", title: "Example layout, version 2 (robot arm, three screens)",
                      description: "A complete, valid version 2 layout: the app's own screen and two modes' screens, given as data inside <openorbital-data>.",
                      mimeType: "text/plain", folder: .examples, file: "layout-2-example.openorbital-layout"),
        ResourceEntry(uri: "openorbital://examples/icons-1-example.openorbital-recipe", name: "example-icons-1", title: "Example icon set",
                      description: "A complete, valid icon set, given as data inside <openorbital-data>.",
                      mimeType: "text/plain", folder: .examples, file: "icons-1-example.openorbital-recipe"),
        ResourceEntry(uri: "openorbital://examples/language-1-nl-core.openorbital-recipe", name: "example-language-1", title: "Example language file",
                      description: "A complete, valid language file, given as data inside <openorbital-data>.",
                      mimeType: "text/plain", folder: .examples, file: "language-1-nl-core.openorbital-recipe"),
    ]

    /// The format versions of a kind this version reads, newest last. App recipes and layouts have a version 2.
    static func versions(ofKind kind: String) -> [Int] {
        Array(1...(kind == "layout" ? LayoutFile.newestVersion : RecipeValidator.newestVersion(ofKind: kind)))
    }

    /// The resources each `get_recipe_format` kind (and format version) points to.
    static func files(forKind kind: String, version: Int) -> (guide: String, schema: String, example: String) {
        let (guide, example) = switch kind {
        case "app": ("app", "app-\(version)-robotarm.openorbital-recipe")
        case "layout": ("screen", "layout-\(version)-example.openorbital-layout")
        case "icons": ("icons", "icons-1-example.openorbital-recipe")
        case "language": ("language", "language-1-nl-core.openorbital-recipe")
        default: ("device", "device-1-sixkeys.openorbital-recipe")
        }
        let schema = (kind == "layout" ? "" : "recipe-") + "\(kind)-\(version).schema.json"
        return ("openorbital://guides/\(guide).md", "openorbital://schemas/\(schema)", "openorbital://examples/\(example)")
    }
}

/// Where the helper's files are.
public struct MCPFileLocations: Sendable, Equatable {
    public var guides: URL
    public var schemas: URL
    public var examples: URL
    public var icons: URL
    /// The app's Info.plist, for the version; nil when there is none.
    public var infoPlist: URL?

    public init(guides: URL, schemas: URL, examples: URL, icons: URL, infoPlist: URL?) {
        self.guides = guides; self.schemas = schemas; self.examples = examples; self.icons = icons; self.infoPlist = infoPlist
    }

    func folder(_ folder: ResourceEntry.Folder) -> URL {
        switch folder {
        case .guides: guides
        case .schemas: schemas
        case .examples: examples
        }
    }

    /// The places inside the app bundle, for a helper at `<app>/Contents/Helpers/openorbital-mcp`; nil elsewhere.
    /// `executable` must already be a real path (`BundledFile.executablePath`).
    public static func bundle(executable: URL) -> MCPFileLocations? {
        let helpers = executable.deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        let mcp = contents.appendingPathComponent("Resources/MCP")
        guard helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
              BundledFile.isFolder(mcp.path) else { return nil }
        return MCPFileLocations(guides: mcp.appendingPathComponent("guides"), schemas: mcp.appendingPathComponent("schemas"),
                                examples: mcp.appendingPathComponent("examples"),
                                icons: contents.appendingPathComponent("Resources/lucide-icons.json"),
                                infoPlist: contents.appendingPathComponent("Info.plist"))
    }

    #if !OPENORBITAL_BUNDLED
    /// The repository's own files (development builds and tests; the packaged helper has none, see `SourceTree`).
    public static func repository(root: URL = repositoryRoot) -> MCPFileLocations {
        MCPFileLocations(guides: root.appendingPathComponent("docs/recipes"), schemas: root.appendingPathComponent("Schemas"),
                         examples: root.appendingPathComponent("Tests/Fixtures/recipes"),
                         icons: root.appendingPathComponent("Resources/lucide-icons.json"),
                         infoPlist: root.appendingPathComponent("Resources/Info.plist"))
    }

    /// The repository this file was compiled from.
    public static let repositoryRoot = SourceTree.root!
    #endif

    /// The bundle around this helper; in a debug build outside a bundle, the repository. A release build outside a
    /// bundle has no files: the offline tools that need them say so. The executable's place comes from the kernel, never
    /// from Foundation's main bundle (which follows an environment variable).
    public static func forThisProcess() -> MCPFileLocations? {
        if let path = BundledFile.executablePath(), let found = bundle(executable: URL(fileURLWithPath: path)) { return found }
        #if DEBUG
        return repository()
        #else
        return nil
        #endif
    }
}

/// Everything the helper reads, loaded once at start.
public struct MCPContent: Sendable {
    public struct Loaded: Sendable {
        public let entry: ResourceEntry
        /// What `resources/read` returns.
        public let text: String
        /// For an example recipe: the parsed file.
        public var value: JSONValue? = nil
    }

    public let resources: [Loaded]
    public let icons: IconIndex?
    public let version: String
    public let build: String
    /// Files that were expected and not found (logged on standard error).
    public let missing: [String]
    /// The Info.plist the version was read from; nil when there was none.
    public let infoPlist: URL?

    public static let empty = MCPContent(resources: [], icons: nil, version: "unknown", build: "unknown", missing: [])

    public init(resources: [Loaded], icons: IconIndex?, version: String, build: String, missing: [String], infoPlist: URL? = nil) {
        self.infoPlist = infoPlist
        self.resources = resources; self.icons = icons; self.version = version; self.build = build; self.missing = missing
    }

    /// The largest file read: a guide or schema is far smaller; the limit only bounds a damaged bundle.
    static let maxFileBytes = 4 * 1024 * 1024

    public static func load(_ locations: MCPFileLocations?) -> MCPContent {
        guard let locations else { return .empty }
        var loaded: [Loaded] = []
        var missing: [String] = []
        for entry in ResourceCatalog.entries {
            let url = locations.folder(entry.folder).appendingPathComponent(entry.file)
            if let data = read(url), let text = String(data: data, encoding: .utf8) {
                // An example recipe is a recipe like any other: its text is served as data, never as plain text. (A new
                // example file is reviewed like code.) The guides and schemas are Open Orbital's own text.
                if entry.folder == .examples {
                    guard let value = try? JSONParser.parse(text, maxDepth: 64) else { missing.append(entry.file); continue }
                    loaded.append(Loaded(entry: entry, text: ServerText.exampleLead + "\n" + UntrustedText.dataBlock(value), value: value))
                } else {
                    loaded.append(Loaded(entry: entry, text: text))
                }
            } else {
                missing.append(entry.file)
            }
        }
        let icons = read(locations.icons).flatMap(IconIndex.decode)
        if icons == nil { missing.append("lucide-icons.json") }
        let found = locations.infoPlist.flatMap(version)
        return MCPContent(resources: loaded, icons: icons, version: found?.version ?? "unknown", build: found?.build ?? "unknown", missing: missing,
                          infoPlist: found == nil ? nil : locations.infoPlist)
    }

    /// The version and build an Info.plist names; nil when it cannot be read.
    static func version(_ infoPlist: URL) -> (version: String, build: String)? {
        guard let data = read(infoPlist), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return (plist["CFBundleShortVersionString"] as? String ?? "unknown", plist["CFBundleVersion"] as? String ?? "unknown")
    }

    private static func read(_ url: URL) -> Data? { BundledFile.read(url, cap: maxFileBytes) }

    public func resource(uri: String) -> Loaded? { resources.first { $0.entry.uri == uri } }
}
