import Foundation
import OpenOrbitalCore

/// SolidCraft's navigation bridge: while SolidCraft has the cap (it is in front or locked into, or the cap is kept on it)
/// and a client is connected, the cap moves SolidCraft's view, the view keys pick its standard views and the Lock key
/// locks rotation. Since task A6 a connected client alone changes nothing: any local program can connect to the bridge,
/// so a connection must not take the Lock key or the cap from the other apps.
@MainActor
final class SolidCraftModule: OwnModule {
    static let provider = BuiltInProvider.solidcraft.rawValue
    var provider: String? { Self.provider }
    private unowned let host: StandaloneController
    var navBridge: NavBridgeLink?
    private var bridgeMapper = CapBridgeMapper()
    /// Each added device's cap has its own axes, speed and clock.
    private var addedMappers: [String: CapBridgeMapper] = [:]
    private func resetMappers() { bridgeMapper.reset(); addedMappers = [:] }
    /// Which cap axis drives which movement of the SolidCraft bridge (from the settings).
    func setBridgeAxes(_ axes: BridgeAxes, speed: Double = 1) { bridgeMapper.axes = axes; bridgeMapper.speed = speed }
    /// Timing of cap reports, logged with CSM_DEBUG=1 (to find what delays the cap).
    private var lastMotionAt: TimeInterval?
    private var motionGaps: [Double] = []
    private var axisRange = Array(repeating: (min: 0, max: 0), count: 6)
    /// The bridge has the cap: SolidCraft is the cap's app and a client is connected (and no other module took the cap).
    private var bridgeActive: Bool { (navBridge?.hasClient ?? false) && host.solidCraftHasCap && !host.capTakenByModule }
    /// The bridge uses the cap now (the motion stream's apps then get nothing).
    var hasCap: Bool { bridgeActive }
    /// A view key held down, waiting to see whether it becomes a long press.
    private var pendingViewKey: (key: EnterpriseKeyID, timer: Timer)?
    /// The rotation lock for the bridge (the Lock key while SolidCraft has the cap). Remembered while another app has the
    /// cap, but it counts as a lock (the LED, `isLocked`) only while SolidCraft has the cap (A6 review, B1).
    private(set) var rotationLocked = false
    var holdsLock: Bool { rotationLocked && host.solidCraftHasCap }

    init(host: StandaloneController) { self.host = host }

    /// Own mode ends or the SolidCraft recipe goes: the rotation lock goes with it (the screen and the lock LED follow).
    func stop() {
        pendingViewKey?.timer.invalidate(); pendingViewKey = nil
        guard rotationLocked else { return }
        setRotationLocked(false)
    }

    /// The rotation lock for the bridge, the screen and the lock key's face.
    private func setRotationLocked(_ value: Bool) {
        rotationLocked = value
        bridgeMapper.rotationLocked = value
        host.state.rotationLocked = value
        host.refreshRecipeKeys()
    }

    // MARK: The recipe's keys

    /// The module colour on the device (FigCraft `screen/solidcraft` #5BBFA8) and the active tint (`solidcraft-tint`).
    static let green = BlockColour(hex: "#5BBFA8")!
    static let tint = BlockColour(hex: "#1D3A34")!

    /// SolidCraft's keystroke commands and blocks are the recipe module's, as for every recipe; its views and rotation lock
    /// (`provider:` commands) are drawn from the recipe too, and this module runs them and gives the keys their look.
    var recipeDrawsProviderCommands: Bool { true }

    /// The keys in the module's green; the rotation lock's key shows whether rotation is locked.
    func styleRecipeKey(_ command: AppRecipe.Command, _ key: inout RecipeKey) {
        key.face.iconColour = Self.green
        key.face.outlineColour = Self.green
        guard command.run == .provider(verb: Self.rotationLockVerb) else { return }
        if rotationLocked {
            key.face.label = tr("device.solidcraft.tile.locked", "Locked")
            key.face.background = Self.tint
            key.face.outline = 2
        } else {
            key.face.icon = .line("lock-open")
        }
    }

    /// The verbs of SolidCraft's `provider:` commands: `view.<name>` and `rotationlock`.
    static let rotationLockVerb = "rotationlock"
    static let viewVerbPrefix = "view."
    /// The standard views SolidCraft's bridge knows (`{"t":"view","name":…}`); a recipe can ask for no other.
    static let views: Set<String> = ["top", "front", "right", "bottom", "back", "left", "iso", "fit"]

    /// The verb of a `provider:` command of a recipe in use that names this provider.
    private func verb(of id: String) -> String? {
        let command = host.registry.apps.lazy.filter { $0.provider == Self.provider }.compactMap { $0.commands.first { $0.id == id } }.first
        guard case .provider(let verb?)? = command?.run else { return nil }
        return verb
    }

    /// While SolidCraft has the cap the Lock key is the rotation lock, as on 3DxWare: it locks with a client connected,
    /// and unlocks a remembered rotation lock also when the client has gone. While another app has the cap it does its
    /// own job (lock into that app); the rotation lock is kept for when SolidCraft has the cap again.
    private var takesLockKey: Bool { host.solidCraftHasCap && (bridgeActive || rotationLocked) }

    var lockKeyTitle: String? { takesLockKey ? (rotationLocked ? tr("menu.lock.unlockRotation", "Unlock Rotation") : tr("menu.lock.lockRotation", "Lock Rotation")) : nil }

    func toggleLock() -> Bool? {
        guard takesLockKey else { return nil }
        setRotationLocked(!rotationLocked)
        host.state.note = rotationLocked ? tr("device.solidcraft.note.rotationLocked", "Rotation locked") : tr("device.solidcraft.note.rotationFree", "Rotation free")
        host.onLockChanged?(rotationLocked)
        return rotationLocked
    }

    /// A view through the bridge or the rotation lock: one of the SolidCraft recipe's `provider:` commands. Its other
    /// commands (keystrokes to SolidCraft) and its blocks are the recipe module's.
    func run(command id: String) -> Bool {
        guard let verb = verb(of: id) else { return false }
        if verb == Self.rotationLockVerb {
            guard (navBridge?.hasClient ?? false) || rotationLocked else { notConnected(); return true }
            setRotationLocked(!rotationLocked)
            host.state.note = rotationLocked ? tr("device.solidcraft.note.rotationLocked", "Rotation locked") : tr("device.solidcraft.note.rotationFree", "Rotation free")
            host.onLockChanged?(host.isLocked)                  // the LED shows it only while SolidCraft has the cap
        } else if verb.hasPrefix(Self.viewVerbPrefix), case let view = String(verb.dropFirst(Self.viewVerbPrefix.count)),
                  Self.views.contains(view) {
            guard navBridge?.hasClient ?? false else { notConnected(); return true }
            navBridge?.send([CapBridgeMapper.viewLine(view)])
        } else {
            return false
        }
        return true
    }

    func macLockChanged() {
        pendingViewKey?.timer.invalidate(); pendingViewKey = nil
        resetMappers()
    }

    /// Another app has the cap now: a view key held down sends nothing, and motion starts afresh (A6 review, B2).
    func capLeft() {
        pendingViewKey?.timer.invalidate(); pendingViewKey = nil
        resetMappers()
    }

    /// The long-press time of a view key held now has passed (its timer, or a test that does not wait for it).
    func longPressElapsed() { pendingViewKey?.timer.fire() }

    func keyEvent(_ key: EnterpriseKeyID, down: Bool) -> Bool {
        if !down, let pending = pendingViewKey, key == pending.key {
            // This key released before the long-press time: the short press's view, if SolidCraft still has the cap.
            pending.timer.invalidate(); pendingViewKey = nil
            if bridgeActive, let view = CapBridgeMapper.view(for: pending.key) { navBridge?.send([CapBridgeMapper.viewLine(view)]) }
        }
        if down, bridgeActive, let view = CapBridgeMapper.view(for: key) {
            if CapBridgeMapper.hasLongPress(key) {
                pendingViewKey?.timer.invalidate()
                let timer = Timer.scheduledTimer(withTimeInterval: CapBridgeMapper.longPress, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let pending = self.pendingViewKey, pending.key == key else { return }
                        self.pendingViewKey = nil
                        guard self.bridgeActive else { return }
                        if let long = CapBridgeMapper.view(for: key, long: true) { self.navBridge?.send([CapBridgeMapper.viewLine(long)]) }
                    }
                }
                pendingViewKey = (key, timer)
            } else {
                navBridge?.send([CapBridgeMapper.viewLine(view)])
            }
            return true
        }
        return false
    }

    /// When the cap last showed "SolidCraft is not connected" (`hooks.now`), nil before. Rate-limited so the screen does
    /// not flicker while the cap moves.
    private var lastCapHint: TimeInterval?
    /// At most one hint for the cap in this many seconds.
    static let capHintInterval: TimeInterval = 8
    /// A push smaller than this on every axis is the cap at rest, not the user (no hint for it).
    static let capHintThreshold = 40

    /// The cap moves while SolidCraft has it, the bridge runs ("Move SolidCraft's view" on) and nothing is connected:
    /// SolidCraft's own switch is off. The screen says so, as it does for the view keys (first outside report, 2026-12-21).
    private func hintNotConnected(_ axes: [Int]) {
        guard let navBridge, !navBridge.hasClient, host.solidCraftHasCap, !host.capTakenByModule,
              axes.contains(where: { abs($0) >= Self.capHintThreshold }) else { return }
        let now = host.hooks.now()
        if let last = lastCapHint, now - last < Self.capHintInterval { return }
        lastCapHint = now
        notConnected()
    }

    /// SolidCraft is not on the bridge: the screen's warning (W02, with the fix) and the note (the key log, the status
    /// tile afterwards).
    private func notConnected() {
        host.state.note = tr("device.solidcraft.note.notConnected", "SolidCraft is not connected")
        host.state.warning = .solidCraftNotConnected
    }

    func motion(x: Int, y: Int, z: Int, pitch: Int, roll: Int, yaw: Int) -> Bool {
        guard bridgeActive else { resetMappers(); hintNotConnected([x, y, z, pitch, roll, yaw]); return false }
        let now = host.hooks.now()
        if let source = host.capSource {
            var mapper = addedMappers[source.device] ?? CapBridgeMapper()
            let cap = source.settings(forApp: ModuleCatalog.solidCraftApp)
            mapper.axes = cap.axes; mapper.speed = cap.speed; mapper.rotationLocked = rotationLocked
            let lines = mapper.lines(x: x, y: y, z: z, pitch: pitch, roll: roll, yaw: yaw, now: now)
            addedMappers[source.device] = mapper
            navBridge?.send(lines)
            return true
        }
        if host.debug != nil {
            for (i, v) in [x, y, z, pitch, roll, yaw].enumerated() {
                axisRange[i] = (Swift.min(axisRange[i].min, v), Swift.max(axisRange[i].max, v))
            }
        }
        if let debug = host.debug, let last = lastMotionAt {
            motionGaps.append(now - last)
            if motionGaps.count == 300 {
                let sorted = motionGaps.sorted()
                let redraws = host.redrawTimes.sorted()
                debug(String(format: "cap reports: median gap %.1f ms, p95 %.1f ms, max %.1f ms; redraws: %d, median %.1f ms, max %.1f ms",
                             sorted[150] * 1000, sorted[285] * 1000, sorted[299] * 1000,
                             redraws.count, (redraws.isEmpty ? 0 : redraws[redraws.count / 2]) * 1000, (redraws.last ?? 0) * 1000))
                let names = ["x", "y", "z", "pitch", "roll", "yaw"]
                debug("cap ranges: " + zip(names, axisRange).map { "\($0) \($1.min)…\($1.max)" }.joined(separator: ", "))
                motionGaps = []; host.redrawTimes = []; axisRange = Array(repeating: (min: 0, max: 0), count: 6)
            }
        }
        lastMotionAt = now
        navBridge?.send(bridgeMapper.lines(x: x, y: y, z: z, pitch: pitch, roll: roll, yaw: yaw, now: now))
        return true
    }
}
