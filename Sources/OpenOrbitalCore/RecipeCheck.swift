import Foundation

// `OpenOrbital --validate-recipe <file>…` (docs/CONTRIBUTING.md): runs the app's own validator on files, as a user's recipe, and
// reports. A recipe that passes is then held against the recipes that come with the app, as the app does when it loads it: one
// that clashes with a built-in recipe (its module, app, a command id, a block kind, its screen layer, settings key or device)
// is refused with the words the app's settings would show (`set-aside`). A pure function: it reads only through the closure
// it is given and the built-in recipes (`Resources/Recipes`, `Resources/Languages`), opens no device and shows nothing. The
// command in `Sources/OpenOrbital/main.swift` passes the file system and prints the lines.

public enum RecipeCheck {
    public struct Report: Equatable, Sendable {
        /// The text to print, one entry per line.
        public var lines: [String]
        /// 0 every file is ok, 1 a file is refused, 2 a usage error or a file that cannot be read (2 wins over 1).
        public var status: Int32
    }

    public static let usage = "usage: OpenOrbital --validate-recipe <file>…"

    /// The longest path the output repeats (a path comes from the command line or a folder listing: file-derived text).
    static let pathLimit = 200

    /// The recipes that come with the app, as the app loads them (the shipped recipes, then the shipped language files).
    public static func builtInRecipes() -> [ValidatedRecipe] {
        RecipeRegistry.builtInRecipes(languages: RecipeFiles.builtInLanguagesFolder).recipes
    }

    /// Checks every path. `read` returns the file's bytes, or nil when it can't be read: the command reads only a regular
    /// file, so a missing file, a symbolic link and a folder are all nil. Paths are printed cleaned and cut. `builtIns`: the
    /// recipes a passing recipe must not clash with (nil: the app's own, `builtInRecipes()`).
    public static func run(paths: [String], builtIns: [ValidatedRecipe]? = nil, read: (String) -> Data?) -> Report {
        guard !paths.isEmpty else { return Report(lines: [usage], status: 2) }
        let registry = RecipeRegistry(loader: { [builtIns = builtIns ?? builtInRecipes()] in (builtIns, []) })
        var lines: [String] = []
        var refused = false, unreadable = false
        for raw in paths {
            let path = RecipeText.excerpt(raw, limit: pathLimit)
            guard let data = read(raw) else {
                lines.append("\(path): unreadable (missing, can't be read, a symbolic link, or not a regular file)")
                unreadable = true
                continue
            }
            if let device = layoutDevice(in: data) {
                lines.append(contentsOf: checkLayout(data, device: device, path: path, refused: &refused))
                continue
            }
            do {
                let result = try RecipeValidator.read(data, source: .user)
                var replaces = ""
                switch registry.replacementTarget(of: result) {
                case .failure(let error)?:
                    lines.append("\(path): refused (code \(error.code), path \(error.path ?? "-")): \(error)")
                    refused = true
                    continue
                case .success(let target)?: replaces = ", replaces \(target.id)"
                case nil: break
                }
                if let (found, error) = registry.clash(with: result) {
                    guard let other = found else {
                        lines.append("\(path): refused (code \(error.code), path \(error.path ?? "-")): \(error)")
                        refused = true
                        continue
                    }
                    // The sentence of the app's settings for a recipe it sets aside (`RecipeProblem.setAside`).
                    let problem = RecipeProblem.setAside(id: result.id, name: result.recipe.header.name, builtIn: other.recipe.header.name,
                                                         what: RecipeProblem.what(error))
                    lines.append("\(path): refused (code \(problem.code), path \(error.path ?? "-")): \(problem)")
                    refused = true
                    continue
                }
                let points = result.sensitivePoints
                let count = points.count == 1 ? "1 sensitive point" : "\(points.count) sensitive points"
                lines.append("\(path): ok (kind \(result.recipe.header.kind), id \(result.id)\(replaces), \(count))")
                for point in points { lines.append("    \(point)") }
            } catch let error as RecipeError {
                lines.append("\(path): refused (code \(error.code), path \(error.path ?? "-")): \(error)")
                refused = true
            } catch {
                lines.append("\(path): refused (code unknown, path -): \(RecipeText.cleaned("\(error)"))")
                refused = true
            }
        }
        return Report(lines: lines, status: unreadable ? 2 : refused ? 1 : 0)
    }
}

extension RecipeCheck {
    /// The `device` of a layout file (`format` `openorbital.layout`), nil for anything else: a recipe, or a file the recipe
    /// validator will refuse with its own sentence. Only a file inside the validator's size and depth limits is parsed.
    static func layoutDevice(in data: Data) -> String? {
        guard data.count <= LayoutValidator.maxBytes, RecipeValidator.isUTF8Text(data),
              RecipeValidator.depth(of: data) <= RecipeValidator.maxDepth,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["format"] as? String) == LayoutFile.formatName else { return nil }
        return (root["device"] as? String) ?? ""
    }

    /// A layout file is checked by the layout validator, for the device the file names. The installed recipes are unknown
    /// here (the check reads no registry, no settings and no folder), so no command, screen or block kind is "unavailable".
    static func checkLayout(_ data: Data, device: String, path: String, refused: inout Bool) -> [String] {
        let known = LayoutValidator.KnownNames(commands: [], layers: [], blockKinds: [])
        do {
            let result = try LayoutValidator.readFile(data, device: device, known: known)
            let points = result.sensitivePoints
            let count = points.count == 1 ? "1 sensitive point" : "\(points.count) sensitive points"
            switch result {
            case .one:
                return ["\(path): ok (kind layout, device \(RecipeText.excerpt(device, limit: 80)), \(count))"] + points.map { "    \($0)" }
            case .set(let set):
                // Version 2: the screens, each with its points, named by its mode (the app's own screen: "own").
                let screens = set.screens.count == 1 ? "1 screen" : "\(set.screens.count) screens"
                var lines = ["\(path): ok (kind layout, version 2, device \(RecipeText.excerpt(device, limit: 80)), \(screens), \(count))"]
                for screen in set.screens {
                    lines.append("    screen \(screen.file.context ?? "own"): " + (screen.sensitivePoints.count == 1 ? "1 sensitive point" : "\(screen.sensitivePoints.count) sensitive points"))
                    lines += screen.sensitivePoints.map { "        \($0)" }
                }
                if !set.libraryPoints.isEmpty {
                    lines.append("    library: " + (set.libraryPoints.count == 1 ? "1 sensitive point" : "\(set.libraryPoints.count) sensitive points"))
                    lines += set.libraryPoints.map { "        \($0)" }
                }
                return lines
            }
        } catch let error as LayoutFile.ReadError {
            refused = true
            return ["\(path): refused (code \(error.code), path \(error.path ?? "-")): \(error)"]
        } catch let error as RecipeError {
            refused = true
            return ["\(path): refused (code \(error.code), path \(error.path ?? "-")): \(error.description(for: .layout))"]
        } catch {
            refused = true
            return ["\(path): refused (code unknown, path -): \(RecipeText.cleaned("\(error)"))"]
        }
    }

    /// The bytes of a regular file, nil for anything else: a missing file, a symbolic link (also one that points at a
    /// regular file), a folder, a device. Reads nothing but the one file.
    public static func readRegularFile(_ path: String) -> Data? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return FileManager.default.contents(atPath: path)
    }
}
