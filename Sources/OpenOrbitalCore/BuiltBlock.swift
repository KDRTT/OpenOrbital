import Foundation

// Blocks the user builds (docs/history/PLAN-app-layouts.md, "Building your own blocks", stage 4b). Pure data, stored in users'
// settings and in exported layout files: the coding keys and the text forms never change.

/// A colour as "#RRGGBB".
public struct BlockColour: Hashable, Sendable, Codable {
    public var red: Double, green: Double, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1); self.green = min(max(green, 0), 1); self.blue = min(max(blue, 0), 1)
    }

    /// "#RRGGBB" or "RRGGBB"; nil for anything else.
    public init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    public var hex: String {
        func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        self = BlockColour(hex: text) ?? .white
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }

    // The editor's swatches (screen 11). Bright: icons, text, outlines, the pressed fill. Dark: tile backgrounds.
    public static let white = BlockColour(hex: "#FFFFFF")!
    public static let blue = BlockColour(hex: "#4C9BF5")!
    public static let green = BlockColour(hex: "#34C759")!
    public static let yellow = BlockColour(hex: "#F0A830")!
    public static let orange = BlockColour(hex: "#D97857")!       // the screen's accent (renderer's orange)
    public static let red = BlockColour(hex: "#F0475A")!
    public static let purple = BlockColour(hex: "#B48CF5")!
    public static let bright: [BlockColour] = [white, blue, green, yellow, orange, red, purple]

    public static let tileGrey = BlockColour(hex: "#333333")!     // the renderer's active key tile (0.20 white)
    public static let tileBlue = BlockColour(hex: "#12233F")!
    public static let tileGreen = BlockColour(hex: "#123322")!
    public static let tileYellow = BlockColour(hex: "#3A2C10")!
    public static let tileOrange = BlockColour(hex: "#3D2219")!
    public static let tileRed = BlockColour(hex: "#3F1419")!
    public static let tilePurple = BlockColour(hex: "#2A1F45")!
    public static let dark: [BlockColour] = [tileGrey, tileBlue, tileGreen, tileYellow, tileOrange, tileRed, tilePurple]
}

/// How thick an icon's lines are (Lucide draws at 2 on its 24 grid).
public enum LineWeight: String, Sendable, Codable, CaseIterable {
    case thin, regular, bold

    /// Line width on the 24 grid.
    public var width: Double {
        switch self { case .thin: 1.5; case .regular: 2; case .bold: 2.5 }
    }
}

/// What a built block shows as its picture.
public enum BlockIcon: Hashable, Sendable {
    case none
    /// A built-in line icon by its name (`hammer`).
    case line(String)
    /// One to three letters, drawn as text in the icon's place.
    case letters(String)

    /// The stored form: `none`, `line:<name>`, `letters:<text>`.
    public var text: String {
        switch self {
        case .none: "none"
        case .line(let name): "line:" + name
        case .letters(let letters): "letters:" + letters
        }
    }

    public init(text: String) {
        if text.hasPrefix("line:"), text.count > 5 { self = .line(String(text.dropFirst(5))) }
        else if text.hasPrefix("letters:"), text.count > 8 { self = .letters(String(text.dropFirst(8).prefix(3))) }
        else { self = .none }
    }
}

public enum TextSize: String, Sendable, Codable, CaseIterable {
    case small, medium, large
    /// Points on the device (the renderer's key label is 15).
    public var points: Double { switch self { case .small: 12; case .medium: 15; case .large: 18 } }
}

/// Where the label goes: under the icon, next to it, or alone.
public enum TextPlace: String, Sendable, Codable, CaseIterable { case below, beside, textOnly }

/// What a press looks like on the device.
public enum PressedLook: String, Sendable, Codable, CaseIterable { case fill, outline, none }

/// When the block shows as active (an outline in its text colour).
public enum ActiveWhen: String, Sendable, Codable, CaseIterable {
    case never
    /// The block's app (or, for a block for any app, the app its action goes to) is in front.
    case appInFront
    /// Music is playing.
    case musicPlaying
}

/// A block the user built in the editor: what it looks like and what it does.
public struct BuiltBlock: Hashable, Sendable, Identifiable {
    /// Stable id ("b-" and 8 letters), so a change in the library reaches the screens it is on.
    public var id: String
    /// Its name in the library.
    public var name: String
    /// The app it is for ("For" in the editor); nil for any app.
    public var app: String?
    /// Display keys it covers: 1, 2 or 3 in a row.
    public var size: Int

    public var icon: BlockIcon
    public var iconWeight: LineWeight
    /// Icon size in device pixels.
    public var iconSize: Double
    public var iconColour: BlockColour

    public var label: String
    public var textSize: TextSize
    public var textBold: Bool
    public var textPlace: TextPlace
    public var textColour: BlockColour

    public var background: BlockColour
    /// Outline width in device pixels, 0 to 3.
    public var outline: Int
    public var outlineColour: BlockColour
    /// Corner radius in device pixels, 0 to 16 (a key is 8).
    public var corners: Double
    /// The tile breathes slowly between its background and a brighter one (`tile.pulse`). With "Reduce motion" on, and in
    /// the editor's preview, the brighter one is drawn steadily. Written only when on, so a file without it is as before.
    public var pulse = false

    public var action: Action
    public var pressedLook: PressedLook
    public var activeWhen: ActiveWhen

    public static let sizes = [1, 2, 3]
    public static let iconSizes: ClosedRange<Double> = 12...44
    public static let cornerRange: ClosedRange<Double> = 0...16
    public static let labelLimit = 24
    /// How much of the icon colour the brighter background of a pulsing tile takes.
    public static let pulseGlow = 0.25

    /// The tile's background at a pulse level from 0 (its own) to 1 (the brighter one): mixed toward its icon colour.
    public func pulsedBackground(_ level: Double) -> BlockColour {
        guard pulse else { return background }
        let t = Self.pulseGlow * min(max(level.isFinite ? level : 1, 0), 1)
        return BlockColour(red: background.red + (iconColour.red - background.red) * t,
                           green: background.green + (iconColour.green - background.green) * t,
                           blue: background.blue + (iconColour.blue - background.blue) * t)
    }

    public init(id: String = BuiltBlock.newID(), name: String = tr("action.builtBlock.newName", "New block"), app: String? = nil, size: Int = 1,
                icon: BlockIcon = .line("square"), iconWeight: LineWeight = .regular, iconSize: Double = 24,
                iconColour: BlockColour = .blue, label: String = "", textSize: TextSize = .medium, textBold: Bool = true,
                textPlace: TextPlace = .below, textColour: BlockColour = .white, background: BlockColour = .tileBlue,
                outline: Int = 0, outlineColour: BlockColour = .blue, corners: Double = 8, action: Action = .nothing,
                pressedLook: PressedLook = .fill, activeWhen: ActiveWhen = .never) {
        self.id = id; self.name = name; self.app = app; self.size = size
        self.icon = icon; self.iconWeight = iconWeight; self.iconSize = iconSize; self.iconColour = iconColour
        self.label = label; self.textSize = textSize; self.textBold = textBold; self.textPlace = textPlace; self.textColour = textColour
        self.background = background; self.outline = outline; self.outlineColour = outlineColour; self.corners = corners
        self.action = action; self.pressedLook = pressedLook; self.activeWhen = activeWhen
        clamp()
    }

    /// Keeps every value in its range (a file written by hand or by a newer version can hold anything).
    public mutating func clamp() {
        if !Self.sizes.contains(size) { size = 1 }
        iconSize = min(max(iconSize.isFinite ? iconSize : 24, Self.iconSizes.lowerBound), Self.iconSizes.upperBound)
        outline = min(max(outline, 0), 3)
        corners = min(max(corners.isFinite ? corners : 8, Self.cornerRange.lowerBound), Self.cornerRange.upperBound)
        label = String(label.prefix(Self.labelLimit))
        if case .letters(let letters) = icon { icon = letters.isEmpty ? .none : .letters(String(letters.prefix(3))) }
        if action == .builtIn { action = .nothing }
    }

    public static func newID() -> String {
        let letters = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return "b-" + String((0..<8).map { _ in letters.randomElement()! })
    }

    /// The app whose being in front makes the block active (`appInFront`): its own app, else where its action goes.
    public var activeApp: String? {
        if let app { return app }
        switch action {
        case .keystroke(_, .app(let target)): return target
        case .open(let thing) where !thing.contains(":"): return thing
        default: return nil
        }
    }

    /// True when the block shows as active, given the app in front and whether music plays.
    public func isActive(frontApp: String?, musicPlaying: Bool) -> Bool {
        switch activeWhen {
        case .never: false
        case .appInFront: activeApp != nil && activeApp == frontApp
        case .musicPlaying: musicPlaying
        }
    }
}

extension BuiltBlock: Codable {
    // Grouped as the plan describes a built block: icon, text, tile, behaviour.
    enum CodingKeys: String, CodingKey { case id, name, app, size, icon, text, tile, behaviour }
    enum IconKeys: String, CodingKey { case source, weight, size, colour }
    enum TextKeys: String, CodingKey { case label, size, bold, place, colour }
    enum TileKeys: String, CodingKey { case background, outline, outlineColour, corners, pulse }
    enum BehaviourKeys: String, CodingKey { case action, pressed, active }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BuiltBlock(id: "")
        func enumValue<E: RawRepresentable>(_ raw: String?, _ fallback: E) -> E where E.RawValue == String { raw.flatMap(E.init(rawValue:)) ?? fallback }
        id = (try? c.decode(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? BuiltBlock.newID()
        name = (try? c.decode(String.self, forKey: .name)) ?? defaults.name
        app = try? c.decodeIfPresent(String.self, forKey: .app)
        size = (try? c.decode(Int.self, forKey: .size)) ?? 1

        let icon = try? c.nestedContainer(keyedBy: IconKeys.self, forKey: .icon)
        self.icon = (try? icon?.decode(String.self, forKey: .source)).map(BlockIcon.init(text:)) ?? defaults.icon
        iconWeight = enumValue(try? icon?.decode(String.self, forKey: .weight), defaults.iconWeight)
        iconSize = (try? icon?.decode(Double.self, forKey: .size)) ?? defaults.iconSize
        iconColour = (try? icon?.decode(BlockColour.self, forKey: .colour)) ?? defaults.iconColour

        let text = try? c.nestedContainer(keyedBy: TextKeys.self, forKey: .text)
        label = (try? text?.decode(String.self, forKey: .label)) ?? ""
        textSize = enumValue(try? text?.decode(String.self, forKey: .size), defaults.textSize)
        textBold = (try? text?.decode(Bool.self, forKey: .bold)) ?? defaults.textBold
        textPlace = enumValue(try? text?.decode(String.self, forKey: .place), defaults.textPlace)
        textColour = (try? text?.decode(BlockColour.self, forKey: .colour)) ?? defaults.textColour

        let tile = try? c.nestedContainer(keyedBy: TileKeys.self, forKey: .tile)
        background = (try? tile?.decode(BlockColour.self, forKey: .background)) ?? defaults.background
        outline = (try? tile?.decode(Int.self, forKey: .outline)) ?? defaults.outline
        outlineColour = (try? tile?.decode(BlockColour.self, forKey: .outlineColour)) ?? defaults.outlineColour
        corners = (try? tile?.decode(Double.self, forKey: .corners)) ?? defaults.corners
        pulse = (try? tile?.decode(Bool.self, forKey: .pulse)) ?? false

        let behaviour = try? c.nestedContainer(keyedBy: BehaviourKeys.self, forKey: .behaviour)
        action = (try? behaviour?.decode(String.self, forKey: .action)).flatMap(Action.init(text:)) ?? .nothing
        pressedLook = enumValue(try? behaviour?.decode(String.self, forKey: .pressed), defaults.pressedLook)
        activeWhen = enumValue(try? behaviour?.decode(String.self, forKey: .active), defaults.activeWhen)
        clamp()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(app, forKey: .app)
        try c.encode(size, forKey: .size)
        var icon = c.nestedContainer(keyedBy: IconKeys.self, forKey: .icon)
        try icon.encode(self.icon.text, forKey: .source)
        try icon.encode(iconWeight.rawValue, forKey: .weight)
        try icon.encode(iconSize, forKey: .size)
        try icon.encode(iconColour, forKey: .colour)
        var text = c.nestedContainer(keyedBy: TextKeys.self, forKey: .text)
        try text.encode(label, forKey: .label)
        try text.encode(textSize.rawValue, forKey: .size)
        try text.encode(textBold, forKey: .bold)
        try text.encode(textPlace.rawValue, forKey: .place)
        try text.encode(textColour, forKey: .colour)
        var tile = c.nestedContainer(keyedBy: TileKeys.self, forKey: .tile)
        try tile.encode(background, forKey: .background)
        try tile.encode(outline, forKey: .outline)
        try tile.encode(outlineColour, forKey: .outlineColour)
        try tile.encode(corners, forKey: .corners)
        if pulse { try tile.encode(true, forKey: .pulse) }
        var behaviour = c.nestedContainer(keyedBy: BehaviourKeys.self, forKey: .behaviour)
        try behaviour.encode(action.text, forKey: .action)
        try behaviour.encode(pressedLook.rawValue, forKey: .pressed)
        try behaviour.encode(activeWhen.rawValue, forKey: .active)
    }
}

/// The blocks the user built, under `blocks.built` (one JSON list). New name prefix `blocks.`; never rename it
/// (`storedSettingsKeysNeverChange`).
public enum BuiltBlockLibrary {
    public static let key = "blocks.built"

    public static func load(from defaults: UserDefaults) -> [BuiltBlock] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([BuiltBlock].self, from: $0) } ?? []
    }

    public static func save(_ blocks: [BuiltBlock], to defaults: UserDefaults) {
        if blocks.isEmpty { defaults.removeObject(forKey: key); return }
        if let data = try? JSONEncoder().encode(blocks) { defaults.set(data, forKey: key) }
    }

    /// Adds blocks (from an imported file) to a library: a block already there unchanged is skipped; one with the same id
    /// but different content comes in under a new id (or the id of the same block brought in before). The library, and
    /// the ids the incoming blocks got (old → new).
    public static func merge(_ incoming: [BuiltBlock], into library: [BuiltBlock]) -> (library: [BuiltBlock], renamed: [String: String]) {
        var out = library
        var renamed: [String: String] = [:]
        for var block in incoming {
            if let existing = out.first(where: { $0.id == block.id }) {
                if existing == block { continue }
                let old = block.id
                // Opened before: the same block is already there under another id.
                if let same = out.first(where: { var other = $0; other.id = old; return other == block }) {
                    renamed[old] = same.id
                    continue
                }
                block.id = BuiltBlock.newID()
                renamed[old] = block.id
            }
            out.append(block)
        }
        return (out, renamed)
    }
}
