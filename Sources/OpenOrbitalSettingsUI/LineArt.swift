import SwiftUI
import OpenOrbitalCore

// Open Orbital's line-art drawings of the devices: vector shapes (no pictures), drawn in the text colour so they are
// black on light and white on dark, with the SpaceMouse's blue ring. Every key is its own clickable shape.
// The shapes come from the device recipes' `drawings` (docs/history/DESIGN-device-recipe.md, step 7).

enum LineArtKind {
    case rect(CGRect, CGFloat)
    case ellipse(CGRect)
    case path(String)

    var path: Path {
        switch self {
        case .rect(let rect, let radius): Path(roundedRect: rect, cornerRadius: radius)
        case .ellipse(let rect): Path(ellipseIn: rect)
        case .path(let data): SVGPathData.path(data)
        }
    }

    /// Where a label goes (rectangles and ellipses only).
    var center: CGPoint? {
        switch self {
        case .rect(let rect, _), .ellipse(let rect): CGPoint(x: rect.midX, y: rect.midY)
        case .path: nil
        }
    }
}

struct LineArtDetail {
    enum Style { case line, fine, accent }
    let shape: LineArtKind
    let style: Style
    init(_ shape: LineArtKind, _ style: Style) { self.shape = shape; self.style = style }
}

struct LineArtKey: Identifiable {
    let id: String
    let name: String
    let shape: LineArtKind
    var text = ""
    var textSize: CGFloat = 8
    var textRotation: Double = 0
    /// False for a key whose outline is already part of the drawing (its shape only takes the clicks).
    var drawn = true
}

struct LineArtDrawing {
    let size: CGSize
    let outline: LineArtKind
    let details: [LineArtDetail]
    let keys: [LineArtKey]
}

extension LineArtKind {
    init(_ shape: DeviceRecipe.Shape) {
        switch shape {
        case let .rect(x, y, width, height, radius): self = .rect(CGRect(x: x, y: y, width: width, height: height), CGFloat(radius))
        case let .ellipse(x, y, width, height): self = .ellipse(CGRect(x: x, y: y, width: width, height: height))
        case let .path(data): self = .path(data)
        }
    }
}

extension LineArtDrawing {
    /// A device recipe's drawing; a key's name is the drawing's own, else the key's label. Names and printed texts as shown
    /// (`RecipeTexts`: translated when the language shown has them); the key ids stay.
    init(_ drawing: DeviceRecipe.Drawing, of recipe: DeviceRecipe) {
        size = CGSize(width: drawing.width, height: drawing.height)
        outline = LineArtKind(drawing.outline)
        details = drawing.details.map { detail in
            let style: LineArtDetail.Style = switch detail.style { case .line: .line; case .fine: .fine; case .accent: .accent }
            return LineArtDetail(LineArtKind(detail.shape), style)
        }
        keys = drawing.keys.map { key in
            LineArtKey(id: key.key, name: recipe.shownName(of: key, in: drawing) ?? recipe.shownLabel(ofKey: key.key) ?? key.key,
                       shape: LineArtKind(key.shape), text: recipe.shownText(of: key, in: drawing) ?? "", textSize: CGFloat(key.textSize), textRotation: Double(key.textRotation), drawn: key.drawn)
        }
    }

    /// The drawing `id` of a device's recipe (switched on or off); nil when the recipe or the drawing is missing.
    static func of(_ kind: DeviceKind, _ id: String = "top") -> LineArtDrawing? {
        guard let recipe = kind.recipe, let drawing = recipe.drawings.first(where: { $0.id == id }) else { return nil }
        return LineArtDrawing(drawing, of: recipe)
    }
}

/// Reads the absolute SVG path commands the drawings use: M, L, C and Z.
enum SVGPathData {
    static func path(_ data: String) -> Path {
        var path = Path()
        let tokens = data.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        var i = 0
        func number() -> CGFloat { defer { i += 1 }; return CGFloat(Double(tokens[i]) ?? 0) }
        func point() -> CGPoint { let x = number(); let y = number(); return CGPoint(x: x, y: y) }
        while i < tokens.count {
            let command = tokens[i]; i += 1
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "C": let a = point(), b = point(), c = point(); path.addCurve(to: c, control1: a, control2: b)
            case "Z": path.closeSubpath()
            default: break
            }
        }
        return path
    }
}

/// A shape of the drawing, fitted into whatever frame it is given (the drawing's own units scaled and centred).
struct DrawingShape: Shape {
    let kind: LineArtKind
    let size: CGSize

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / size.width, rect.height / size.height)
        let transform = CGAffineTransform(translationX: rect.minX + (rect.width - size.width * scale) / 2,
                                          y: rect.minY + (rect.height - size.height * scale) / 2).scaledBy(x: scale, y: scale)
        return kind.path.applying(transform)
    }
}

/// The blue of the SpaceMouse's LED ring.
let lineArtBlue = Color(red: 0.18, green: 0.48, blue: 1.0)

struct LineArtView: View {
    let drawing: LineArtDrawing
    /// The key picked now.
    var selection: String?
    /// Keys that were given a command (drawn in blue).
    var assigned: Set<String> = []
    /// Keys whose command can't be changed (drawn fainter).
    var fixed: Set<String> = []
    var onSelect: (String) -> Void
    var onHover: (String?) -> Void = { _ in }

    @State private var hovered: String?

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / drawing.size.width, geometry.size.height / drawing.size.height)
            let origin = CGPoint(x: (geometry.size.width - drawing.size.width * scale) / 2,
                                 y: (geometry.size.height - drawing.size.height * scale) / 2)
            ZStack {
                DrawingShape(kind: drawing.outline, size: drawing.size)
                    .stroke(Color.primary.opacity(0.9), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                ForEach(Array(drawing.details.enumerated()), id: \.offset) { _, detail in
                    detailView(detail)
                }
                ForEach(drawing.keys) { key in
                    keyView(key, scale: scale, origin: origin)
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { event in
                if let id = key(at: event.location, in: geometry.size) { onSelect(id) }
            })
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): setHover(key(at: point, in: geometry.size))
                case .ended: setHover(nil)
                }
            }
        }
        .aspectRatio(drawing.size, contentMode: .fit)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .animation(.easeOut(duration: 0.12), value: selection)
    }

    /// The key under a point: of the keys that contain it, the smallest wins (a wheel sits inside the left/right buttons).
    private func key(at point: CGPoint, in size: CGSize) -> String? {
        let frame = CGRect(origin: .zero, size: size)
        let hits = drawing.keys.compactMap { key -> (String, CGFloat)? in
            let path = DrawingShape(kind: key.shape, size: drawing.size).path(in: frame)
            guard path.contains(point) else { return nil }
            let box = path.boundingRect
            return (key.id, box.width * box.height)
        }
        return hits.min { $0.1 < $1.1 }?.0
    }

    private func setHover(_ id: String?) {
        guard id != hovered else { return }
        hovered = id
        onHover(id)
    }

    @ViewBuilder private func detailView(_ detail: LineArtDetail) -> some View {
        let shape = DrawingShape(kind: detail.shape, size: drawing.size)
        switch detail.style {
        case .line: shape.stroke(Color.primary.opacity(0.9), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)).allowsHitTesting(false)
        case .fine: shape.stroke(Color.primary.opacity(0.38), style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round)).allowsHitTesting(false)
        case .accent:
            if case .ellipse = detail.shape { shape.stroke(lineArtBlue, lineWidth: 3.5).allowsHitTesting(false) }
            else { shape.stroke(lineArtBlue, style: StrokeStyle(lineWidth: 2, lineCap: .round)).allowsHitTesting(false) }
        }
    }

    @ViewBuilder private func keyView(_ key: LineArtKey, scale: CGFloat, origin: CGPoint) -> some View {
        let shape = DrawingShape(kind: key.shape, size: drawing.size)
        let selected = selection == key.id
        let isHovered = hovered == key.id
        let isAssigned = assigned.contains(key.id)
        let isFixed = fixed.contains(key.id)
        let tint: Color = isAssigned || selected ? lineArtBlue : Color.primary
        ZStack {
            shape.fill(selected ? lineArtBlue.opacity(0.22) : (isAssigned ? lineArtBlue.opacity(0.12) : (isHovered ? Color.primary.opacity(0.10) : Color.clear)))
            if key.drawn || selected || isHovered {
                shape.stroke(tint.opacity(isFixed && !selected && !isHovered ? 0.5 : 0.95),
                             style: StrokeStyle(lineWidth: selected ? 2 : 1.2, lineJoin: .round))
            }
            if !key.text.isEmpty, let center = key.shape.center {
                Text(key.text)
                    .font(.system(size: key.textSize * scale, weight: .medium))
                    .foregroundStyle(tint.opacity(isFixed && !selected ? 0.55 : 0.85))
                    .rotationEffect(.degrees(key.textRotation))
                    .fixedSize()
                    .position(x: origin.x + center.x * scale, y: origin.y + center.y * scale)
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Edits what one key does: the key's name, what it does now, and a menu of commands.
struct KeyEditor: View {
    let name: String
    let detail: String
    /// Why the command can't be changed (nil when it can).
    let lockedReason: String?
    @Binding var actionText: String
    var defaultLabel = tr("settings.lineArt.default", "Default")

    @State private var editingCustom = false
    @State private var customText = ""
    private static let customTag = "__custom__"

    private var isCustom: Bool { !ButtonAction.presets.contains { $0.text == actionText } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.title3.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let lockedReason {
                Label(lockedReason, systemImage: "lock.fill").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Picker(tr("settings.lineArt.command", "Command"), selection: Binding(
                    get: { isCustom || editingCustom ? Self.customTag : actionText },
                    set: { value in
                        if value == Self.customTag { editingCustom = true; if isCustom { customText = actionText } }
                        else { editingCustom = false; actionText = value }
                    })) {
                    ForEach(ButtonAction.presets, id: \.text) { preset in
                        Text(preset.text == "default" ? defaultLabel : preset.label).tag(preset.text)
                    }
                    Divider()
                    Text(tr("settings.lineArt.customShortcut", "Custom shortcut…")).tag(Self.customTag)
                }
                .labelsHidden()
                if isCustom || editingCustom {
                    VStack(alignment: .leading, spacing: 3) {
                        TextField(tr("settings.lineArt.shortcutExample", "e.g. cmd+shift+4"), text: Binding(
                            get: { customText },
                            set: { value in customText = value; if KeyShortcut(value) != nil { actionText = value } }))
                            .textFieldStyle(.roundedBorder)
                        Text(customText.isEmpty || KeyShortcut(customText) != nil
                             ? tr("settings.lineArt.shortcutHelp", "Modifiers: cmd, shift, opt, ctrl, then a key.")
                             : tr("settings.lineArt.shortcutInvalid", "Not a shortcut yet. Example: cmd+shift+4."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onAppear { if isCustom { customText = actionText } }
    }
}
