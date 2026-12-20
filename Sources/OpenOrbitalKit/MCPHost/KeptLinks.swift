import Foundation
import OpenOrbitalBridge

/// What the user's own keys open (docs/history/DESIGN-mcp.md 3.9, review M3, N1, N2). It can hold a secret (a token, a password, a
/// private address), so an assistant sees only what is known to be safe: an app's bundle id, or the scheme and host of a
/// plain web link. Everything else is only "hidden". Each comes with a marker that stands for the whole: `open:` and the
/// marker, as a key's action in a proposed screen, keeps what the key opens. Markers are random, for as long as the app
/// runs. They are put back into actions only, as typed values, after the file was checked: never in a name, a label or any
/// other text, because `get_layout` gives those back.
public final class KeptLinks: @unchecked Sendable {
    private static func isMarker(_ text: String) -> Bool {
        text.hasPrefix("keep-") && text.utf8.count == 21 && text.utf8.dropFirst(5).allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }
    private let lock = NSLock()
    private var byLink: [String: String] = [:]
    private var byMarker: [String: String] = [:]

    public init() {}

    private func marker(for link: String) -> String {
        lock.withLock {
            if let known = byLink[link] { return known }
            let marker = String(format: "keep-%016llx", UInt64.random(in: .min ... .max))
            byLink[link] = marker; byMarker[marker] = link
            return marker
        }
    }

    /// What of an `open:` target may be shown: an app's bundle id as it is, the scheme and host of a web link without user
    /// info; nil: nothing at all.
    static func safe(_ thing: String) -> (text: String, whole: Bool)? {
        if !isMarker(thing), thing.contains("."), LayoutValidator.isAllowedBundleID(thing) { return (thing, true) }
        // Cut by hand from the text as written, never decoded: the part up to the first "/", "?" or "#" must be a plain host,
        // with a port at most; user info ("@") or a percent sign hides the whole.
        guard let scheme = ["https://", "http://"].first(where: thing.hasPrefix) else { return nil }
        let authority = thing.dropFirst(scheme.count).prefix { !"/?#".contains($0) }.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(authority.count), authority.count == 1 || authority[1].allSatisfy({ $0.isASCII && $0.isNumber }), thing.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }),
              LayoutValidator.isAllowedBundleID(String(authority[0])) else { return nil }
        return (scheme + authority[0], false)
    }

    /// An action of the user's as the assistant sees it.
    func shown(_ action: String) -> JSONValue {
        guard action.hasPrefix("open:") else { return HostServices.action(action) }
        let thing = String(action.dropFirst("open:".count)), safe = Self.safe(thing)
        if let safe, safe.whole { return HostServices.action(action) }
        var shown: JSONObject = safe.map { ["opens": UntrustedText.wrap($0.text, limit: UntrustedText.linkLimit)] } ?? ["hidden": true]
        shown["keep"] = .string("open:" + marker(for: thing))
        return .object(shown)
    }

    /// True when a marker is anywhere in the file but in an action's place: in a name, a label, an id, a field's name.
    static func isMisplaced(in file: JSONValue) -> Bool {
        func holds(_ text: String) -> Bool { text.range(of: "keep-[0-9a-f]{16}", options: [.regularExpression, .caseInsensitive]) != nil }
        func walk(_ value: JSONValue, _ path: [String]) -> Bool {
            switch value {
            case .string(let text):
                // Actions: blocks[].actions.<n>, blocks[].built.behaviour.action, keys.<name>, builtBlocks[].behaviour.action;
                // in a version 2 file the first three also inside screens[] (the library stays at the top).
                let screen = path.count > 2 && path[0] == "screens" && path[1] == "*" ? Array(path.dropFirst(2)) : path
                let isAction = screen.count == 4 && screen[0] == "blocks" && screen[2] == "actions" || screen == ["blocks", "*", "built", "behaviour", "action"]
                    || screen.count == 2 && screen[0] == "keys" || path == ["builtBlocks", "*", "behaviour", "action"]
                return holds(text) && !(isAction && text.hasPrefix("open:") && isMarker(String(text.dropFirst("open:".count))))
            case .array(let items): return items.contains { walk($0, path + ["*"]) }
            case .object(let object): return object.pairs.contains { holds($0.key) || walk($0.value, path + [$0.key]) }
            default: return false
            }
        }
        return walk(file, [])
    }

    /// The checked file with every marker put back, in its actions only. Nil when a marker is not one of this run's. What
    /// it stands for is not judged here: the user's key has it already, and a key never runs what the rules refuse
    /// (the controller checks every action again), so the answer says nothing about it.
    func restored(_ file: LayoutFile) -> LayoutFile? { mapped(file) { link in link } }

    /// The same for a picture: the site of a web link, else one fixed word.
    func pictured(_ file: LayoutFile) -> LayoutFile { mapped(file) { link in link.flatMap(Self.safe)?.text ?? "hidden.link" } ?? file }

    /// `body` gets what a marker stands for, nil when nobody knows it.
    private func mapped(_ file: LayoutFile, _ body: (String?) -> String?) -> LayoutFile? {
        var known = true
        func action(_ action: Action) -> Action {
            guard case .open(let thing) = action, Self.isMarker(thing) else { return action }
            guard let link = body(lock.withLock { byMarker[thing] }) else { known = false; return action }
            return .open(link)
        }
        func built(_ block: BuiltBlock) -> BuiltBlock { var block = block; block.action = action(block.action); return block }
        var out = file
        out.blocks = file.blocks.map { block in
            var block = block
            block.actions = block.actions.mapValues(action)
            block.built = block.built.map(built)
            return block
        }
        out.keys = file.keys.mapValues(action)
        out.builtBlocks = file.builtBlocks.map(built)
        return known ? out : nil
    }
}
