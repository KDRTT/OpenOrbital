import SwiftUI
import OpenOrbitalCore

// MARK: Pieces

struct DeviceImage: View {
    let kind: DeviceKind
    /// The drawings leave room around the device; zoom > 1 crops into that margin.
    var zoom: CGFloat = 1
    var body: some View {
        if let picture = DevicePicture.image(for: kind) {
            Image(nsImage: picture).resizable().scaledToFit().scaleEffect(zoom)
        } else if let recipe = kind.recipe, let drawing = recipe.drawings.first {
            LineArtView(drawing: LineArtDrawing(drawing, of: recipe), onSelect: { _ in }).allowsHitTesting(false).accessibilityHidden(true)
        } else {
            Image(systemName: kind == .cadMouseProWireless ? "computermouse.fill" : "rotate.3d")
                .font(.system(size: 26)).foregroundStyle(.secondary)
        }
    }
}

struct Banner: View {
    enum Kind { case warning, info }
    let kind: Kind
    let text: String
    let action: (String, () -> Void)?
    init(_ kind: Kind, _ text: String, action: (String, () -> Void)? = nil) { self.kind = kind; self.text = text; self.action = action }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: kind == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(kind == .warning ? Color.orange : Color.accentColor)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action { Button(action.0, action: action.1) }
        }
        .padding(.vertical, 2)
    }
}

struct SliderRow: View {
    let title: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let low: String, high: String
    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ low: String, _ high: String) {
        self.title = title; self.value = value; self.range = range; self.low = low; self.high = high
    }
    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text(low).font(.caption).foregroundStyle(.secondary)
                Slider(value: value, in: range).frame(width: 190)
                Text(high).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct NumberBadge: View {
    let number: Int
    var dimmed = false
    var size: CGFloat = 20
    var body: some View {
        Text("\(number)").font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(dimmed ? Color.secondary.opacity(0.5) : Color.accentColor))
    }
}

struct ButtonRow<Control: View>: View {
    let number: Int
    let title: String
    let dimmed: Bool
    @ViewBuilder let control: () -> Control
    var body: some View {
        HStack(spacing: 10) {
            NumberBadge(number: number, dimmed: dimmed)
            Text(title).foregroundStyle(dimmed ? .secondary : .primary)
            Spacer()
            control()
        }
        .padding(.vertical, 7)
    }
}

struct CheckRow: View {
    let ok: Bool
    let title: String
    let detail: String
    var action: (String, () -> Void)? = nil
    var warning = true
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : (warning ? "exclamationmark.triangle.fill" : "minus.circle.fill"))
                .foregroundStyle(ok ? Color.green : (warning ? Color.orange : Color.secondary))
            Text(title)
            Spacer()
            Text(detail).foregroundStyle(.secondary)
            if let action { Button(action.0, action: action.1) }
        }
    }
}

struct KeyGroupRow: View {
    enum Who { case openOrbital, threeDx }
    let keys: String
    let role: String
    let who: Who
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(keys)
                Text(role).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            let tint: Color = who == .openOrbital ? .accentColor : .secondary
            Text(who == .openOrbital ? tr("settings.device.shared.whoOpenOrbital", "Open Orbital") : tr("settings.device.shared.whoThreeDx", "3DxWare"))
                .font(.caption.weight(.medium)).foregroundStyle(tint)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(tint.opacity(0.18)))
        }
        .padding(.vertical, 6)
    }
}

struct ScreenRow: View {
    let key: String
    let name: String
    let detail: String
    var body: some View {
        HStack(spacing: 10) {
            Text(key).font(.caption.weight(.semibold)).frame(width: 30, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(tr("settings.device.shared.builtIn", "Built-in")).foregroundStyle(.secondary)
        }
    }
}

struct AppIcon: View {
    let bundleID: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "app.dashed").foregroundStyle(.secondary)
        }
    }
}

/// A text field that keeps to the layout validator's text rule and length (Unicode scalars), and says so in one line
/// under it when it dropped or cut what was typed (`RecipeText.fit`).
struct FittedTextField: View {
    let title: String
    let prompt: String
    let limit: Int
    @Binding var text: String
    var width: CGFloat = 200
    var onSubmit: () -> Void = {}
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(title, text: Binding(get: { text }, set: { typed in
                let fit = RecipeText.fit(typed, limit: limit)
                note = fit.note
                text = fit.text
            }), prompt: Text(prompt))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: width)
                .onSubmit(onSubmit)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

extension View {
    /// A section's note under its rows: whole (it wraps, it is never cut to one line) and from the leading edge.
    func sectionNote() -> some View {
        font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}
