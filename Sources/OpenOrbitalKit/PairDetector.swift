import Foundation
import OpenOrbitalCore

/// Finds special actions in the key changes: hold a first key, press a second (docs/history/PLAN-app-layouts.md, stage 3b).
/// Pure: key changes with times in, decisions out.
///
/// - A key that is the first key of no pair passes at once, down and up (no added delay).
/// - A first key's press is held back until it is released or a second key of one of its pairs goes down. Released
///   alone, its press and release pass then (its own job runs on release). There is no timeout.
/// - A second key going down while a first key of its pair is held fires the pair's action at once. Neither key's own
///   job runs: the second key's release and the first key's release are swallowed.
/// - With several first keys held, the one held longest picks the action; all of them that pair with the second key
///   are used up.
/// - `reset` (the Mac was locked) forgets everything half done.
public struct PairDetector: Sendable {
    public enum Decision: Equatable, Sendable {
        /// Run the key's change now. `heldBack` is nil when it passed at once, else how long the press waited.
        case pass(KeyChange, heldBack: TimeInterval?)
        /// A first key went down: held back for now.
        case wait(KeyChange)
        /// A pair fired.
        case fire(KeyPair, Action)
        /// The change belongs to a pair that fired: nothing runs.
        case swallow(KeyChange)
    }

    /// Which pair runs which action.
    public var actions: [KeyPair: Action] { didSet { firstKeys = Set(actions.keys.map(\.first)) } }
    /// The keys that are the first key of some pair (they act on release).
    private var firstKeys: Set<String>
    /// First keys held now, oldest first.
    private var pending: [(key: String, since: TimeInterval, used: Bool)] = []
    /// Second keys of pairs that fired, still held.
    private var swallowed: Set<String> = []

    public init(actions: [KeyPair: Action]) { self.actions = actions; firstKeys = Set(actions.keys.map(\.first)) }
    public init(special: SpecialActions = SpecialActions()) { self.init(actions: Self.actions(special)) }

    /// The Enterprise's special actions, by key id.
    public static func actions(_ special: SpecialActions) -> [KeyPair: Action] {
        Dictionary(uniqueKeysWithValues: special.pairs.map { (KeyPair($0.key), $0.value) })
    }

    /// True while a first key is held back.
    public var isHoldingBack: Bool { pending.contains { !$0.used } }

    public mutating func reset() { pending = []; swallowed = [] }

    public mutating func handle(_ change: KeyChange, at time: TimeInterval) -> [Decision] {
        if change.down {
            if pending.contains(where: { $0.key == change.key }) { return [] }          // already held back
            let matches = pending.indices.filter { actions[KeyPair(pending[$0].key, change.key)] != nil }
            if let oldest = matches.first, case let pair = KeyPair(pending[oldest].key, change.key), let action = actions[pair] {
                for i in matches { pending[i].used = true }
                swallowed.insert(change.key)
                return [.fire(pair, action)]
            }
            if firstKeys.contains(change.key) {
                pending.append((change.key, time, false))
                return [.wait(change)]
            }
            return [.pass(change, heldBack: nil)]
        }
        if swallowed.remove(change.key) != nil { return [.swallow(change)] }
        if let i = pending.firstIndex(where: { $0.key == change.key }) {
            let held = pending.remove(at: i)
            if held.used { return [.swallow(change)] }
            let waited = max(0, time - held.since)
            return [.pass(KeyChange(key: change.key, down: true), heldBack: waited), .pass(change, heldBack: waited)]
        }
        return [.pass(change, heldBack: nil)]
    }
}
