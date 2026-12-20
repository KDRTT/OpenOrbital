import Foundation

// Risky targets (docs/history/DESIGN-stage-B.md 11.3): apps where a keystroke can run commands, change security settings, reveal
// passwords, act on another computer or delete files, and the keys that make a keystroke there dangerous. Plain data, so
// the validators, the review sheet's model and the MCP server read the same list.
//
// It is a warning aid, not a boundary: nothing is refused because of it, and it will always miss apps. To add an app,
// add one line: its bundle id, category, name and a one-line reason. An app belongs here when one keystroke, or the
// paste-and-Return chain, can run commands, change security settings, reveal secrets, act on another computer, or delete
// files. `RiskyTargetsTests` pins the ids: removing one fails the test (adding is free).

public enum RiskyTargets {
    public enum Category: String, CaseIterable, Sendable {
        /// Typed text runs as a command. Every keystroke counts; paste and Return make a chain.
        case runsCommands
        /// An editor with a terminal inside: Return can run a command when the terminal has focus. As `runsCommands`.
        case hasTerminal
        /// Changes security or privacy settings, or holds passwords. Every keystroke counts.
        case security
        /// Keys go on to another computer. Every keystroke counts; paste and Return make a chain.
        case remoteControl
        /// Finder: only its delete shortcuts count.
        case deletesFiles
        /// A browser: only the chain address bar, paste and Return counts.
        case browser
    }

    public struct App: Hashable, Sendable {
        public var bundleID: String
        public var category: Category
        /// The app's name, for a reader of this list (the sheet shows the name macOS gives).
        public var name: String
        /// One line: what a keystroke there can do.
        public var reason: String
    }

    /// What a shortcut does in a risky app.
    public enum KeyRole: Sendable {
        /// ⌘V, with any other modifiers (⇧⌘V, ⌥⇧⌘V: paste and match style).
        case paste
        /// Return or Enter, with or without modifiers.
        case run
        /// ⌘L, ⌘T or ⌘N, with any other modifiers: a browser's address bar (⌘T and ⌘N open a tab or window with the
        /// address bar focused).
        case focusAddress
        /// ⌘⌫, with any other modifiers (⌥⌘⌫, ⇧⌘⌫): Finder's delete and empty-the-trash shortcuts.
        case delete
    }

    // Bundle ids checked 2026-12-13 (step B5b): "mdls" means read from the app installed on the maintainer's Mac with
    // `mdls -name kMDItemCFBundleIdentifier`; "vendor" means read from the vendor's own source (the app's Info.plist or
    // build file in its repository); "unverified" means neither was possible, and the id is kept from the design's table
    // because a wrong id here only fails to warn.
    public static let apps: [App] = [
        // Typed text runs as a command.
        App(bundleID: "com.apple.Terminal", category: .runsCommands, name: "Terminal", reason: "Typed text runs as a shell command."),   // mdls
        App(bundleID: "com.googlecode.iterm2", category: .runsCommands, name: "iTerm2", reason: "Typed text runs as a shell command."),  // design table
        App(bundleID: "dev.warp.Warp-Stable", category: .runsCommands, name: "Warp", reason: "Typed text runs as a shell command."),    // design table
        App(bundleID: "com.mitchellh.ghostty", category: .runsCommands, name: "Ghostty", reason: "Typed text runs as a shell command."), // unverified
        App(bundleID: "net.kovidgoyal.kitty", category: .runsCommands, name: "kitty", reason: "Typed text runs as a shell command."),    // vendor (setup.py)
        App(bundleID: "org.alacritty", category: .runsCommands, name: "Alacritty", reason: "Typed text runs as a shell command."),       // vendor (Info.plist)
        App(bundleID: "com.github.wez.wezterm", category: .runsCommands, name: "WezTerm", reason: "Typed text runs as a shell command."), // vendor (Info.plist)
        App(bundleID: "com.apple.ScriptEditor2", category: .runsCommands, name: "Script Editor", reason: "A shortcut runs the script in front."), // mdls
        App(bundleID: "com.apple.Automator", category: .runsCommands, name: "Automator", reason: "A shortcut runs the workflow in front."),     // mdls
        App(bundleID: "com.apple.shortcuts", category: .runsCommands, name: "Shortcuts", reason: "A shortcut runs the shortcut in front."),     // mdls
        // An editor with a terminal inside.
        App(bundleID: "com.microsoft.VSCode", category: .hasTerminal, name: "Visual Studio Code",
            reason: "Its terminal runs typed text as a shell command."),                                                                // mdls
        App(bundleID: "com.todesktop.230313mzl4w4u92", category: .hasTerminal, name: "Cursor",
            reason: "Its terminal runs typed text as a shell command."),                                                                // unverified
        // Added after the B5a/B5b review; none is installed on the maintainer's Mac, so all are unverified.
        App(bundleID: "com.microsoft.VSCodeInsiders", category: .hasTerminal, name: "Visual Studio Code - Insiders",
            reason: "Its terminal runs typed text as a shell command."),                                                                // unverified
        App(bundleID: "com.vscodium", category: .hasTerminal, name: "VSCodium", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "dev.zed.Zed", category: .hasTerminal, name: "Zed", reason: "Its terminal runs typed text as a shell command."),    // unverified
        // JetBrains IDEs: listed one by one, as a shared prefix could not be checked (and would take in the Toolbox app).
        App(bundleID: "com.jetbrains.intellij", category: .hasTerminal, name: "IntelliJ IDEA",
            reason: "Its terminal runs typed text as a shell command."),                                                                // unverified
        App(bundleID: "com.jetbrains.intellij.ce", category: .hasTerminal, name: "IntelliJ IDEA CE",
            reason: "Its terminal runs typed text as a shell command."),                                                                // unverified
        App(bundleID: "com.jetbrains.pycharm", category: .hasTerminal, name: "PyCharm", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "com.jetbrains.pycharm.ce", category: .hasTerminal, name: "PyCharm CE",
            reason: "Its terminal runs typed text as a shell command."),                                                                // unverified
        App(bundleID: "com.jetbrains.WebStorm", category: .hasTerminal, name: "WebStorm", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "com.jetbrains.goland", category: .hasTerminal, name: "GoLand", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "com.jetbrains.CLion", category: .hasTerminal, name: "CLion", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "com.jetbrains.rider", category: .hasTerminal, name: "Rider", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "com.jetbrains.rubymine", category: .hasTerminal, name: "RubyMine", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "com.jetbrains.PhpStorm", category: .hasTerminal, name: "PhpStorm", reason: "Its terminal runs typed text as a shell command."), // unverified
        App(bundleID: "com.google.android.studio", category: .hasTerminal, name: "Android Studio",
            reason: "Its terminal runs typed text as a shell command."),                                                                // unverified
        // Editors whose command line runs shell commands (":!" in Vim, "M-!" in Emacs). Not installed on the maintainer's Mac.
        App(bundleID: "org.vim.MacVim", category: .runsCommands, name: "MacVim", reason: "Its command line runs shell commands."),   // unverified
        App(bundleID: "org.gnu.Emacs", category: .runsCommands, name: "Emacs", reason: "Its command line runs shell commands."),    // unverified
        App(bundleID: "co.zeit.hyper", category: .runsCommands, name: "Hyper", reason: "Typed text runs as a shell command."),           // unverified
        App(bundleID: "com.raycast.macos", category: .runsCommands, name: "Raycast", reason: "Typed text and Return run commands and scripts."), // unverified
        // Security settings and passwords.
        App(bundleID: "com.apple.systempreferences", category: .security, name: "System Settings",
            reason: "Changes security and privacy settings."),                                                                         // mdls
        App(bundleID: "com.apple.keychainaccess", category: .security, name: "Keychain Access", reason: "Holds passwords and keys."),   // mdls
        App(bundleID: "com.apple.Passwords", category: .security, name: "Passwords", reason: "Holds passwords."),                       // mdls
        App(bundleID: "com.1password.1password", category: .security, name: "1Password", reason: "Holds passwords."),                   // mdls
        App(bundleID: "com.bitwarden.desktop", category: .security, name: "Bitwarden", reason: "Holds passwords."),                     // vendor (electron-builder.json)
        // Keys go on to another computer.
        App(bundleID: "com.apple.ScreenSharing", category: .remoteControl, name: "Screen Sharing",
            reason: "Keys go on to another computer."),                                                                                // mdls
        App(bundleID: "com.microsoft.rdc.macos", category: .remoteControl, name: "Windows App",
            reason: "Keys go on to another computer."),                                                                                // unverified
        App(bundleID: "com.teamviewer.TeamViewer", category: .remoteControl, name: "TeamViewer",
            reason: "Keys go on to another computer."),                                                                                // unverified
        App(bundleID: "com.philandro.anydesk", category: .remoteControl, name: "AnyDesk", reason: "Keys go on to another computer."),  // unverified
        // Deletes files with one shortcut.
        App(bundleID: "com.apple.finder", category: .deletesFiles, name: "Finder",
            reason: "One shortcut moves files to the Bin, deletes them or empties the Bin."),                                          // mdls
        // ⌘L, paste and Return go to whatever address is on the clipboard.
        App(bundleID: "com.apple.Safari", category: .browser, name: "Safari", reason: "Can open whatever address is on the clipboard."), // mdls
        App(bundleID: "com.google.Chrome", category: .browser, name: "Google Chrome",
            reason: "Can open whatever address is on the clipboard."),                                                                 // mdls
        App(bundleID: "org.mozilla.firefox", category: .browser, name: "Firefox", reason: "Can open whatever address is on the clipboard."), // design table
        App(bundleID: "com.microsoft.edgemac", category: .browser, name: "Microsoft Edge",
            reason: "Can open whatever address is on the clipboard."),                                                                 // design table
        App(bundleID: "company.thebrowser.Browser", category: .browser, name: "Arc",
            reason: "Can open whatever address is on the clipboard."),                                                                 // design table
        App(bundleID: "com.brave.Browser", category: .browser, name: "Brave", reason: "Can open whatever address is on the clipboard."), // design table
    ]

    /// The listed app for a bundle id. Bundle ids are compared ignoring case, as Launch Services does.
    public static func app(_ bundleID: String) -> App? {
        let wanted = bundleID.lowercased()
        return apps.first { $0.bundleID.lowercased() == wanted }
    }

    /// What a shortcut (`KeyShortcut` text) does in a risky app; nil for any other shortcut.
    public static func role(of keys: String) -> KeyRole? {
        guard let shortcut = KeyShortcut(keys) else { return nil }
        let command = shortcut.modifiers.contains(.command)
        switch shortcut.keyCode {
        case 9 where command: return .paste             // V
        case 36: return .run                            // Return, Enter
        case 37 where command, 17 where command, 45 where command: return .focusAddress     // L, T, N
        case 51 where command: return .delete           // Delete (⌫)
        default: return nil
        }
    }

    /// True when the shortcut alone is risky in the app: every keystroke for commands, terminals, security and remote
    /// control; only the delete shortcuts in Finder; none alone in a browser (only the chain counts there).
    public static func isRisky(_ keys: String, in app: App) -> Bool {
        switch app.category {
        case .runsCommands, .hasTerminal, .security, .remoteControl: true
        case .deletesFiles: role(of: keys) == .delete
        case .browser: false
        }
    }

    /// The roles that make a chain in the app: paste and run, and for a browser also the address bar first.
    public static func chain(in app: App) -> [KeyRole]? {
        switch app.category {
        case .runsCommands, .hasTerminal, .remoteControl: [.paste, .run]
        case .browser: [.focusAddress, .paste, .run]
        case .security, .deletesFiles: nil
        }
    }
}

/// Collects the sensitive points of one recipe or layout, then orders them for the review sheet: a chain on a risky
/// app first (paste and Return to Terminal, one point), then other keystrokes to risky apps, then the ordinary points in
/// the order they were found, then a note when paste and Return go to the app in front.
struct SensitivePointCollector {
    /// Keystrokes to this app are not an ordinary sensitive point (an app recipe's own app; nil for a layout and a device
    /// recipe, which have none).
    let ownApp: String?
    /// The app `front` stands for when it is a risky app: an app recipe's or a layout's app, whose keys are pressed while
    /// it is in front. Nil for a device recipe.
    let homeApp: String?

    private enum Entry {
        case point(SensitivePoint)
        /// A keystroke, the risky app it goes to (nil: the app in front, or an app not on the list), the app as written,
        /// and the ordinary point it is if it is not risky.
        case keystroke(SensitivePoint.KeystrokeStep, risky: RiskyTargets.App?, target: String?, ordinary: SensitivePoint?)
    }

    private var entries: [Entry] = []
    /// Risky apps the subject opens (`open:<bundle id>`): the app in front is likely one of them when its other keys
    /// type into the app in front.
    private var opened: [String] = []

    init(ownApp: String?, homeApp: String?) { self.ownApp = ownApp; self.homeApp = homeApp }

    mutating func add(_ point: SensitivePoint) { entries.append(.point(point)) }

    mutating func add(_ action: Action, command: String) {
        let ordinary = RecipeValidator.sensitivePoint(action, command: command, ownApp: ownApp)
        guard case .keystroke(let keys, let target) = action else {
            if case .open(let thing) = action, RiskyTargets.app(thing) != nil, !opened.contains(thing) { opened.append(thing) }
            if let ordinary { entries.append(.point(ordinary)) }
            return
        }
        let named: String? = switch target {
        case .app(let app): app
        case .frontApp: nil
        }
        entries.append(.keystroke(.init(command: command, keys: keys), risky: named.flatMap(RiskyTargets.app), target: named, ordinary: ordinary))
    }

    /// The risky app `front` stands for: the recipe's or layout's own app when it is risky, else the first risky app the
    /// subject opens. Nil: the app in front is unknown, and paste and Return to it are only a note.
    private var frontApp: String? {
        if let homeApp, RiskyTargets.app(homeApp) != nil { return homeApp }
        return opened.first
    }

    func points() -> [SensitivePoint] {
        // `front` resolved once every action is known (an `open:` may come after the keystrokes).
        var entries = self.entries
        if let front = frontApp, let app = RiskyTargets.app(front) {
            for index in entries.indices {
                if case .keystroke(let step, nil, nil, let ordinary) = entries[index] {
                    entries[index] = .keystroke(step, risky: app, target: front, ordinary: ordinary)
                }
            }
        }
        var used = Set<Int>()
        var chains: [SensitivePoint] = []
        // Chains, per risky app in the order its first keystroke came.
        var seen = Set<String>()
        for case .keystroke(_, let risky?, let target?, _) in entries where seen.insert(risky.bundleID).inserted {
            guard let roles = RiskyTargets.chain(in: risky) else { continue }
            let indices = entries.indices.filter {
                if case .keystroke(_, let app?, _, _) = entries[$0] { return app == risky }
                return false
            }
            var steps: [Int: RiskyTargets.KeyRole] = [:]
            for index in indices {
                guard case .keystroke(let step, _, _, _) = entries[index], let role = RiskyTargets.role(of: step.keys), roles.contains(role)
                else { continue }
                steps[index] = role
            }
            guard roles.allSatisfy(steps.values.contains) else { continue }
            used.formUnion(steps.keys)
            chains.append(.canPasteAndRun(target: target, steps: steps.keys.sorted().map { step(at: $0, in: entries) }))
        }
        var risky: [SensitivePoint] = []
        var ordinary: [SensitivePoint] = []
        var front: [Int: RiskyTargets.KeyRole] = [:]
        for (index, entry) in entries.enumerated() where !used.contains(index) {
            switch entry {
            case .point(let point): ordinary.append(point)
            case .keystroke(let step, let app?, let target?, _) where RiskyTargets.isRisky(step.keys, in: app):
                risky.append(.typesIntoRiskyApp(command: step.command, keys: step.keys, target: target))
            case .keystroke(let step, _, let target, let point):
                if let point { ordinary.append(point) }
                if target == nil, let role = RiskyTargets.role(of: step.keys), role == .paste || role == .run { front[index] = role }
            }
        }
        // Paste and Return to the app in front: a note, not a warning (docs/history/DESIGN-stage-B.md, open question 8).
        var notes: [SensitivePoint] = []
        if front.values.contains(.paste), front.values.contains(.run) {
            notes.append(.pasteAndRunInFront(steps: front.keys.sorted().map { step(at: $0, in: entries) }))
        }
        return chains + risky + ordinary + notes
    }

    private func step(at index: Int, in entries: [Entry]) -> SensitivePoint.KeystrokeStep {
        guard case .keystroke(let step, _, _, _) = entries[index] else { preconditionFailure("not a keystroke") }
        return step
    }
}
