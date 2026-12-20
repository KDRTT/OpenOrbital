import SwiftUI
import ExcavatorCore

// The window's HUD, as Demos/Excavator/DESIGN.md specifies it: sizes in points, colours from its tokens. It only shows
// `HUDModel` and calls `HUDModel.act`; it knows nothing of the stream or the machine.

enum Palette {
    static func hex(_ rgb: UInt32, _ alpha: Double = 1) -> Color {
        Color(.sRGB, red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255, opacity: alpha)
    }
    static let card = hex(0x0E0F12, 0.92)
    static let cardStrong = hex(0x0E0F12, 0.96)
    /// In the cab view the boom runs behind the panels: nearly opaque, so it never shows through their text.
    static let cardCab = hex(0x0E0F12, 0.985)
    static let scrim = hex(0x000000, 0.40)
    static let control = hex(0xFFFFFF, 0.08)
    static let key = hex(0xFFFFFF, 0.12)
    static let hairline = hex(0xFFFFFF, 0.10)
    static let textPrimary = hex(0xF2F3F5)
    static let textSecondary = hex(0xB0B4BA)
    static let textTertiary = hex(0x9A9FA6)
    static let textDisabled = hex(0x868B92)
    static let accent = hex(0xF2A93B)
    static let accentOn = hex(0x17181B)
    static let accentTint = hex(0xF2A93B, 0.16)
}

/// What one hand panel shows: the cap seen from above.
struct HandDisplay: Equatable {
    /// The device's name, or nil when the hand is on the keyboard.
    var device: String?
    /// The dot (−1…1 each), the cap seen from above: across (right +) and away (+, drawn up). Drive: steer and drive.
    /// Arm: push/pull, and across the grapple's side tilt (the cap tilted sideways: its top goes right or left, as seen
    /// from above).
    var x = 0.0, y = 0.0
    /// The twist arc, clockwise positive (−1…1): the cab's turn on the drive hand, the grapple's rotation on the arm.
    var twist = 0.0
    /// The arm's two slim bars (−1…1, up +): lift/press and tilt (in = forward, +); nil on the drive hand.
    var lift: Double?
    var tilt: Double?
    /// Beyond the dead zone: the dot is amber.
    var moving = false

    static func arm(_ input: ArmInput, device: String?) -> HandDisplay {
        HandDisplay(device: device, x: input.side, y: input.out, twist: input.rotate, lift: input.up, tilt: input.tilt, moving: !input.isZero)
    }

    static func drive(_ input: DriveInput, device: String?) -> HandDisplay {
        HandDisplay(device: device, x: input.steer, y: input.drive, twist: -input.turnCab, lift: nil, tilt: nil, moving: !input.isZero)
    }
}

enum ConnectionDisplay: Equatable {
    case off, connecting
    /// Not reached, or closed: why.
    case waiting(String)
    /// Connected; `recipe` is false when the server granted movement only (the demo's recipe is not added); `outdated` is
    /// true in movement-only mode after Open Orbital closed the connection for too many lines (the recipe is older).
    case connected(devices: Int, recipe: Bool, outdated: Bool = false)
}

enum HUDAction {
    case connect, view(ViewMode), command(ExcavatorCommand), swapDevices, toggleLabels
}

@MainActor
final class HUDModel: ObservableObject {
    @Published var connection = ConnectionDisplay.off
    /// "Arm: SpaceMouse Enterprise · Drive: SpaceMouse Wireless", when a device is connected.
    @Published var deviceLine: String?
    @Published var view = ViewMode.outside
    /// The cards' places (top left origin, in the HUD's space): a mouse press inside one belongs to the HUD, not to the camera.
    var regions: [CGRect] = []
    /// What cannot run now (the stream's `unavailable`): greys Grip or Release.
    @Published var unavailable: [String] = []
    @Published var loaded = 0
    @Published var total = 3
    @Published var holding = false
    @Published var stopped = false
    @Published var finished = false
    /// "3 pods in 1:42".
    @Published var finishTime = ""
    /// The finished run's stars (0 before the finish), whether it beat the best, and "New best!" or "Best 1:42".
    @Published var stars = 0
    @Published var newBest = false
    @Published var bestLine: String?
    /// Perfect drops this run (a small mark on the task card).
    @Published var perfect = 0
    @Published var drive = HandDisplay()
    @Published var arm = HandDisplay(lift: 0, tilt: 0)
    /// The task's hint line, the short message, the camera's hint, and each panel's limit words.
    @Published var hint: String?
    @Published var toast: String?
    @Published var cameraHint: String?
    @Published var armLimit: String?
    @Published var driveLimit: String?
    @Published var labelsHidden = false
    @Published var keyLabels: [UInt16: String] = [:]
    var act: (HUDAction) -> Void = { _ in }

    /// Sets a value only when it changed, so SwiftUI redraws only what moved.
    func update<T: Equatable>(_ path: ReferenceWritableKeyPath<HUDModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    func key(_ code: UInt16?) -> String { code.flatMap { keyLabels[$0] } ?? "" }

    var cardFill: Color { view == .cab ? Palette.cardCab : Palette.card }

    static let gripKey = "space", releaseKey = "⇧ space"
}

// MARK: - The whole HUD

struct HUDView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        ZStack {
            if model.stopped { Palette.scrim }
            VStack(spacing: 0) {
                topRow
                guidance.padding(.top, 8)
                ZStack {
                    if model.stopped {
                        BannerView(icon: "stop.circle", title: "Stopped. Press Home (\(model.key(KeyLabels.homeCode))) or click Home.", lines: [])
                    } else if model.finished {
                        BannerView(icon: "checkmark.circle", title: "Cargo loaded. Lift-off.", stars: model.stars,
                                   lines: [model.finishTime] + (model.bestLine.map { [$0] } ?? [])
                                       + ["The 3D mouse began as a control for space robot arms.", "Home (\(model.key(KeyLabels.homeCode))) to start again"],
                                   accented: model.newBest ? [0, 1] : [0])
                    }
                }
                // The finish banner sits high; the finish camera puts the lander below it (`OrbitCamera.finaleLookAbove`).
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.finished && !model.stopped ? .top : .center)
                bottomRow
            }
            .padding(20)
        }
        .coordinateSpace(name: "hud")
        .onPreferenceChange(RegionKey.self) { model.regions = $0 }
        .environment(\.colorScheme, .dark)
    }

    private var topRow: some View {
        HStack(alignment: .top, spacing: 16) {
            ConnectionCard(model: model).frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                ViewSwitch(model: model)
                if let hint = model.cameraHint {
                    Text(hint).type(12, .regular, line: 16, Palette.textTertiary)
                        .accessibilityLabel("Camera: " + hint)
                }
            }
            TaskCard(model: model).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// The hint line and, under it, the short message.
    private var guidance: some View {
        VStack(spacing: 6) {
            if let hint = model.hint {
                Text(hint).type(13, .medium, line: 20, Palette.textPrimary)
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .background(Capsule().fill(model.cardFill))
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    .accessibilityLabel("Hint: " + hint)
            }
            if let toast = model.toast {
                Text(toast).type(13, .semibold, line: 20, Palette.accentOn)
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .background(Capsule().fill(Palette.accent))
                    .accessibilityLabel(toast)
            }
        }
        .frame(height: 62, alignment: .top)
    }

    private var bottomRow: some View {
        HStack(alignment: .bottom, spacing: 0) {
            HandPanel(model: model, hand: .drive)
            Spacer(minLength: 12)
            CommandCard(model: model)
            Spacer(minLength: 12)
            HandPanel(model: model, hand: .arm)
        }
    }
}

// MARK: - Parts

struct RegionKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    /// Reports this view's place, so the window can tell a press on the HUD from one on the 3D view.
    func hudRegion() -> some View {
        background(GeometryReader { Color.clear.preference(key: RegionKey.self, value: [$0.frame(in: .named("hud"))]) })
    }
}

extension View {
    /// The card style: `hud/card` fill, a 1 pt hairline inside, radius 20.
    func card(fill: Color = Palette.card, radius: CGFloat = 20) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
    }

    /// Text in the design's size, weight and line height.
    func type(_ size: CGFloat, _ weight: Font.Weight, line: CGFloat, _ color: Color) -> some View {
        font(.system(size: size, weight: weight)).lineLimit(1).frame(height: line).foregroundColor(color)
    }
}

struct KeyCap: View {
    var text: String
    var dimmed = false

    var body: some View {
        Text(text)
            .type(12, .medium, line: 14, dimmed ? Palette.textDisabled : Palette.textPrimary)
            .padding(.horizontal, 4)
            .frame(minWidth: 20, minHeight: 20, maxHeight: 20)
            .fixedSize()
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(dimmed ? Palette.control : Palette.key))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

struct PillButton: View {
    var title: String
    var primary = false
    var small = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .type(small ? 12 : 13, .semibold, line: small ? 16 : 20, primary ? Palette.accentOn : Palette.textPrimary)
                .padding(.horizontal, small ? 10 : 12).padding(.vertical, small ? 2 : 4)
                .background(Capsule().fill(primary ? Palette.accent : Palette.key))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(title)
    }
}

struct Segment: View {
    var title: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .type(13, .semibold, line: 20, selected ? Palette.accentOn : Palette.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(Capsule().fill(selected ? Palette.accent : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(title + " view")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ConnectionCard: View {
    @ObservedObject var model: HUDModel

    private var status: String {
        switch model.connection {
        case .off: return "Not connected · keyboard only"
        case .connecting: return "Waiting for Open Orbital's answer"
        case .waiting(let why): return why.isEmpty ? "Open Orbital not reached · keyboard only" : why
        case .connected(_, _, true):
            return "Connected · movement only. The demo's recipe in Open Orbital looks out of date: add excavator.openorbital-recipe and the screens again."
        case .connected(let n, let recipe, _):
            let devices = "Connected to Open Orbital · " + (n == 0 ? "no device" : n == 1 ? "1 device" : "\(n) devices")
            return recipe ? devices : "Movement only · add the demo's recipe in Open Orbital for keys and the screen"
        }
    }

    private var devices: Int { if case .connected(let n, _, _) = model.connection { n } else { 0 } }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Moon Excavator").type(15, .semibold, line: 20, Palette.textPrimary)
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(isConnected ? Palette.accent : Palette.textDisabled).frame(width: 8, height: 8).padding(.top, 4)
                    Text(status).font(.system(size: 12)).foregroundColor(Palette.textSecondary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)      // the out-of-date text needs three
                }
                if let line = model.deviceLine {
                    // "Arm: … · Drive: …", one hand a line so no device name is broken.
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(line.components(separatedBy: " · "), id: \.self) { part in
                            Text(part).type(12, .regular, line: 16, Palette.textTertiary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if devices >= 2 {
                    PillButton(title: "Swap devices", small: true) { model.act(.swapDevices) }.padding(.top, 2)
                }
            }
            .frame(maxWidth: 300, alignment: .leading)
            PillButton(title: model.connection == .off ? "Connect" : "Disconnect", primary: model.connection == .off) { model.act(.connect) }
        }
        .padding(16)
        .card(fill: model.cardFill)
        .hudRegion()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Connection")
    }

    private var isConnected: Bool { if case .connected = model.connection { true } else { false } }
}

/// `hud.view`: Outside | Cab and the View key (C), at the top centre.
struct ViewSwitch: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        HStack(spacing: 8) {
            Segment(title: "Outside", selected: model.view == .outside) { model.act(.view(.outside)) }
            Segment(title: "Cab", selected: model.view == .cab) { model.act(.view(.cab)) }
            KeyCap(text: model.key(KeyLabels.cabCode))
        }
        .padding(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 8))
        .background(Capsule().fill(model.cardFill))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        .hudRegion()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View, key \(model.key(KeyLabels.cabCode))")
    }
}

/// The goal and the count: "Load 3 pods onto the pad", "1 / 3 loaded" and the pips.
struct TaskCard: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text("Load \(model.total) pods onto the pad").type(15, .semibold, line: 20, Palette.textPrimary)
            HStack(spacing: 8) {
                if model.perfect > 0 {
                    // A perfect drop: released low over the middle of the pad and resting there.
                    Text("★ \(model.perfect) perfect").type(12, .semibold, line: 16, Palette.accent)
                }
                Text("\(model.loaded) / \(model.total) loaded").type(12, .medium, line: 16, Palette.textSecondary)
                HStack(spacing: 4) {
                    ForEach(0..<model.total, id: \.self) { i in
                        Capsule().fill(i < model.loaded ? Palette.accent : Palette.key).frame(width: 24, height: 8)
                    }
                }
            }
        }
        .padding(16)
        .card(fill: model.cardFill)
        .hudRegion()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cargo: \(model.loaded) of \(model.total) pods loaded onto the pad"
                            + (model.perfect > 0 ? ", \(model.perfect) perfect" : ""))
    }
}

struct CommandChip: View {
    enum State { case normal, disabled, active }
    var label: String
    var key: String
    var state: State
    /// Why it cannot run now, shown on the pointer and read out.
    var why: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(label).type(13, .medium, line: 20, state == .disabled ? Palette.textDisabled : state == .active ? Palette.accentOn : Palette.textPrimary)
                KeyCap(text: key, dimmed: state == .disabled)
            }
            .padding(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 4))
            .background(Capsule().fill(state == .active ? Palette.accent : Palette.control))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(state == .disabled)
        .help(why ?? "")
        .accessibilityLabel("\(label), key \(key)" + (state == .disabled ? ", not now" + (why.map { ": " + $0 } ?? "") : ""))
    }
}

/// The command bar: one row, the same height in every state.
struct CommandCard: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        HStack(spacing: 4) {
            CommandChip(label: "Grip", key: HUDModel.gripKey, state: model.unavailable.contains("grip") ? .disabled : .normal,
                        why: model.stopped ? "Stopped: press Home first" : "A pod is held") { model.act(.command(.grip)) }
            // Greyed while the jaws rest fully open: it says so ("Jaws open") instead of looking broken.
            let open = model.unavailable.contains("release") && !model.stopped && !model.holding
            CommandChip(label: open ? "Jaws open" : "Release", key: HUDModel.releaseKey,
                        state: model.unavailable.contains("release") ? .disabled : .normal,
                        why: model.stopped ? "Stopped: press Home first" : "Nothing to release: the jaws are fully open") { model.act(.command(.release)) }
            CommandChip(label: "Home", key: model.key(KeyLabels.homeCode), state: model.stopped ? .active : .normal) { model.act(.command(.home)) }
            CommandChip(label: "Stop", key: "esc", state: .normal) { model.act(.command(.stop)) }
        }
        .padding(8)
        .card(fill: model.cardFill)
        .hudRegion()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }
}

struct SourceChip: View {
    var device: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: device == nil ? "keyboard" : "gamecontroller")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 14, height: 14)
            Text(device ?? "Keyboard").font(.system(size: 12, weight: .medium)).lineLimit(1).frame(height: 16)
        }
        .foregroundColor(device == nil ? Palette.textSecondary : Palette.accent)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(device == nil ? Palette.control : Palette.accentTint))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device.map { "On the " + $0 } ?? "On the keyboard")
    }
}

/// One row of a hand panel: the gesture (caption), what it does, and the keys on a keyboard hand.
struct HandRowView: View {
    var row: HandRow
    var keys: [String]?

    var body: some View {
        HStack(spacing: 8) {
            Text(row.gesture).type(12, .medium, line: 16, row.used ? Palette.textTertiary : Palette.textDisabled)
                .frame(width: 76, alignment: .leading)
            Text(row.text)
                .font(.system(size: 12, weight: .medium)).lineLimit(1).frame(height: 16)
                .foregroundColor(row.used ? Palette.textPrimary : Palette.textDisabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let keys, row.used {
                HStack(spacing: 4) { ForEach(Array(keys.enumerated()), id: \.offset) { KeyCap(text: $0.element) } }
            }
        }
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.gesture + ": " + row.text + (keys.map { $0.isEmpty || !row.used ? "" : ", keys " + $0.joined(separator: " and ") } ?? ""))
    }
}

/// `hand.drive`, `hand.arm`: the title, source and the labels' switch; the cap from above with the limit word and the
/// holding mark beside it; one row per gesture unless the labels are hidden.
struct HandPanel: View {
    @ObservedObject var model: HUDModel
    var hand: Hand

    var body: some View {
        let shown = hand == .arm ? model.arm : model.drive
        let keyboard = shown.device == nil
        let limit = hand == .arm ? model.armLimit : model.driveLimit
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(HandLabels.title(hand)).type(13, .semibold, line: 20, Palette.textPrimary)
                Spacer(minLength: 4)
                SourceChip(device: shown.device)
                LabelsSwitch(model: model)
            }
            HStack(alignment: .center, spacing: 6) {
                // Left: why a motion stops now; right: the holding mark (the arm). 62 + 88 + 2 × 26 + 62 and the gaps fill
                // the panel's 288 points exactly.
                // Up to three lines, a little smaller when needed: "Load against the machine" fits whole.
                Text(limit ?? "").font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.accent)
                    .lineLimit(3).minimumScaleFactor(0.8).multilineTextAlignment(.leading).frame(width: 62, alignment: .leading)
                    .accessibilityHidden(limit == nil)
                    .accessibilityLabel("Limit: " + (limit ?? ""))
                Spacer(minLength: 0)
                StickView(display: shown, hand: hand)
                if let lift = shown.lift { SlimBar(value: lift, moving: shown.moving, word: "Lift") }
                if let tilt = shown.tilt { SlimBar(value: tilt, moving: shown.moving, word: "Tilt") }
                Spacer(minLength: 0)
                Group {
                    if hand == .arm, model.holding {
                        Text("Holding").type(12, .semibold, line: 16, Palette.accentOn)
                            .padding(.horizontal, 7).padding(.vertical, 2).fixedSize()
                            .background(Capsule().fill(Palette.accent))
                            .accessibilityLabel("Holding a pod")
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
                .frame(width: 62, alignment: .trailing)
            }
            if !model.labelsHidden {
                VStack(spacing: 4) {
                    ForEach(HandLabels.rows(hand), id: \.gesture) { row in
                        HandRowView(row: row, keys: keyboard ? row.keys.map { model.key($0) } : nil)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 320)
        .card(fill: model.cardFill)
        .hudRegion()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(HandLabels.title(hand) + " hand")
    }
}

/// Hide or show the panels' labels (both panels; the T key's place).
struct LabelsSwitch: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        Button { model.act(.toggleLabels) } label: {
            Image(systemName: model.labelsHidden ? "list.bullet.rectangle" : "rectangle.compress.vertical")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Palette.textSecondary)
                .frame(width: 24, height: 22)
                .background(Capsule().fill(Palette.control))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help((model.labelsHidden ? "Show labels" : "Hide labels") + " (\(model.key(KeyLabels.labelsCode)))")
        .accessibilityLabel((model.labelsHidden ? "Show labels" : "Hide labels") + ", key \(model.key(KeyLabels.labelsCode))")
    }
}

/// The cap seen from above: ring, cross, dead zone, the twist arc and the dot (DESIGN.md, "Stick"). Pushing the cap away
/// moves the dot up.
struct StickView: View {
    var display: HandDisplay
    var hand: Hand

    var body: some View {
        ZStack {
            Circle().fill(Palette.control)
            Circle().strokeBorder(Palette.hairline, lineWidth: 1)
            Rectangle().fill(Palette.hairline).frame(width: 72, height: 1)
            Rectangle().fill(Palette.hairline).frame(width: 1, height: 72)
            Circle().strokeBorder(Palette.hairline, lineWidth: 1).frame(width: 16, height: 16)
            if display.moving, display.twist != 0 {
                TwistArc(sweep: display.twist * 90).fill(Palette.accent)
            }
            Circle()
                .fill(display.moving ? Palette.accent : Palette.textDisabled)
                .frame(width: 16, height: 16)
                .offset(x: display.moving ? display.x * 32 : 0, y: display.moving ? -display.y * 32 : 0)
        }
        .frame(width: 88, height: 88)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hand == .arm ? "Arm cap from above" : "Drive cap from above")
        .accessibilityValue(value)
    }

    private var value: String {
        func pct(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
        if hand == .arm { return "out \(pct(display.y)), side tilt \(pct(display.x)), rotate \(pct(display.twist))" }
        return "forward \(pct(display.y)), steer \(pct(display.x)), cab \(pct(-display.twist))"
    }
}

/// A slim bar beside the stick, filled from its middle: up for positive (lift; tilt in = cap tilted forward), with its
/// one word under it.
struct SlimBar: View {
    var value: Double
    var moving: Bool
    var word: String

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Capsule().fill(Palette.control)
                Capsule().strokeBorder(Palette.hairline, lineWidth: 1)
                Rectangle().fill(Palette.hairline).frame(width: 6, height: 1)
                if moving, value != 0 {
                    let length = CGFloat(min(abs(value), 1)) * 34
                    Capsule().fill(Palette.accent).frame(width: 6, height: max(length, 6))
                        .offset(y: (value > 0 ? -1 : 1) * max(length, 6) / 2)
                }
            }
            .frame(width: 8, height: 72)
            Text(word).type(12, .medium, line: 16, Palette.textTertiary)
        }
        .frame(width: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(word)
        .accessibilityValue("\(Int((value * 100).rounded())) %")
    }
}

/// A piece of the stick's outer ring, from 12 o'clock, clockwise for a positive sweep (degrees).
struct TwistArc: Shape {
    var sweep: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2, inner = outer * 0.86
        let steps = 32
        // Screen y points down, so a growing angle turns clockwise.
        func point(_ r: CGFloat, _ i: Int) -> CGPoint {
            let a = (-90 + sweep * Double(i) / Double(steps)) * .pi / 180
            return CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
        }
        var path = Path()
        path.move(to: point(outer, 0))
        for i in 1...steps { path.addLine(to: point(outer, i)) }
        for i in stride(from: steps, through: 0, by: -1) { path.addLine(to: point(inner, i)) }
        path.closeSubpath()
        return path
    }
}

struct BannerView: View {
    var icon: String
    var title: String
    /// 1–3 stars under the title (the finish); 0 for none.
    var stars = 0
    var lines: [String]
    /// The lines drawn in amber and semibold (the time; "New best!").
    var accented: Set<Int> = [0]

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 22, weight: .regular)).foregroundColor(Palette.accent).frame(width: 24, height: 24)
                Text(title).type(20, .semibold, line: 24, Palette.textPrimary)
            }
            if stars > 0 {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: i < stars ? "star.fill" : "star").font(.system(size: 20, weight: .semibold))
                            .foregroundColor(i < stars ? Palette.accent : Palette.textDisabled)
                    }
                }
                .frame(height: 28)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stars) of 3 stars")
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let strong = accented.contains(index)
                Text(line).type(strong ? 15 : 13, strong ? .semibold : .regular, line: 20, strong ? Palette.accent : Palette.textSecondary)
            }
        }
        .padding(.vertical, 18).padding(.horizontal, 24)
        .card(fill: Palette.cardStrong)
        .accessibilityElement(children: .combine)
    }
}
