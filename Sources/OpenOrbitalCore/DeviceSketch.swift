import Foundation

/// The drawing made in "Add a Device…": an outline, the keys the user put on it, and the cap. Whole numbers only, in the
/// drawing's own units, as a recipe's drawing wants them. Pure.
public struct DeviceSketch: Hashable, Sendable {
    public enum Outline: String, CaseIterable, Hashable, Sendable { case wide, tall, round }

    /// The top left corner of a key or the cap.
    public struct Place: Hashable, Sendable {
        public var x: Int
        public var y: Int
        public init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
    }

    public var outline: Outline { didSet { if outline != oldValue { keepInside() } } }
    /// Key id → where it is; a key that is not in here is not placed.
    public private(set) var keys: [String: Place] = [:]
    /// Nil: the device has no cap, or it is not on the drawing.
    public private(set) var cap: Place?

    public init(outline: Outline = .wide) { self.outline = outline }

    /// The whole drawing, and the outline in it (a margin around it keeps its line whole).
    public var width: Int { outlineWidth + 2 * Self.margin }
    public var height: Int { outlineHeight + 2 * Self.margin }
    public static let margin = 8
    var outlineWidth: Int { switch outline { case .wide: 344; case .tall: 204; case .round: 284 } }
    var outlineHeight: Int { switch outline { case .wide: 184; case .tall: 344; case .round: 284 } }
    public static let radius = 18

    public static let keyWidth = 50, keyHeight = 26, capSize = 88
    /// One arrow key, and with Shift.
    public static let step = 1, bigStep = 8
    static let gap = 6

    /// True when a box lies inside the outline.
    public func contains(_ place: Place, width w: Int, height h: Int) -> Bool {
        let left = Self.margin, top = Self.margin
        guard place.x >= left, place.y >= top, place.x + w <= left + outlineWidth, place.y + h <= top + outlineHeight else { return false }
        guard outline == .round else { return true }
        // Every corner inside the circle.
        let r = outlineWidth / 2, cx = left + r, cy = top + r
        return [(place.x, place.y), (place.x + w, place.y), (place.x, place.y + h), (place.x + w, place.y + h)]
            .allSatisfy { ($0.0 - cx) * ($0.0 - cx) + ($0.1 - cy) * ($0.1 - cy) <= r * r }
    }

    /// Puts a key somewhere; outside the outline takes it off the drawing.
    public mutating func place(_ key: String, at place: Place) { keys[key] = contains(place, width: Self.keyWidth, height: Self.keyHeight) ? place : nil }
    public mutating func placeCap(at place: Place) { if contains(place, width: Self.capSize, height: Self.capSize) { cap = place } }

    /// The arrow keys: moves a placed key and stops at the outline.
    public mutating func move(_ key: String, x: Int, y: Int) {
        guard let old = keys[key] else { return }
        let new = Place(old.x + x, old.y + y)
        if contains(new, width: Self.keyWidth, height: Self.keyHeight) { keys[key] = new }
    }
    public mutating func moveCap(x: Int, y: Int) { if let old = cap { placeCap(at: Place(old.x + x, old.y + y)) } }

    public mutating func remove(_ key: String) { keys[key] = nil }

    /// Puts the keys in rows in this order, the cap above them. Keys there is no room for stay off the drawing.
    public mutating func arrange(_ order: [String], hasCap: Bool) {
        keys = [:]; cap = nil
        if hasCap { cap = firstCapPlace }
        var left = order[...]
        // Rows from below the cap (from the top without one), each as wide as the outline is there.
        var y = hasCap ? cap!.y + Self.capSize + Self.gap : Self.margin + 2 * Self.gap
        while !left.isEmpty, y + Self.keyHeight <= Self.margin + outlineHeight {
            let room = spots(y)
            let row = left.prefix(room)
            if !row.isEmpty {
                let total = row.count * Self.keyWidth + (row.count - 1) * Self.gap
                var x = (width - total) / 2
                for key in row { keys[key] = Place(x, y); x += Self.keyWidth + Self.gap }
                left = left.dropFirst(row.count)
            }
            y += Self.keyHeight + Self.gap
        }
    }

    private var firstCapPlace: Place { Place((width - Self.capSize) / 2, Self.margin + (outline == .round ? 22 : 10)) }

    /// How many keys fit beside each other at this height.
    private func spots(_ y: Int) -> Int {
        // No row is wider than the outline: that bounds the count.
        let most = (outlineWidth + Self.gap) / (Self.keyWidth + Self.gap)
        for count in 0..<most {
            let total = (count + 1) * Self.keyWidth + count * Self.gap
            guard contains(Place((width - total) / 2, y), width: total, height: Self.keyHeight) else { return count }
        }
        return most
    }

    /// Another outline: what lies outside it now comes off.
    private mutating func keepInside() {
        keys = keys.filter { contains($0.value, width: Self.keyWidth, height: Self.keyHeight) }
        if let old = cap, !contains(old, width: Self.capSize, height: Self.capSize) { cap = firstCapPlace }
    }
}
