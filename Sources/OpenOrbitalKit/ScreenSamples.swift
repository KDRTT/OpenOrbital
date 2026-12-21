import Foundation
import OpenOrbitalCore

/// Made-up states of the device's screen: what the fingerprint test draws (`ScreenFixtureTests`) and what the developer's
/// `--snapshot-screen` draws for translators (docs/history/DESIGN-languages.md, section 6). No device and no app is read.
public enum ScreenSamples {
    /// The states with a recorded fingerprint. A change here needs new fingerprints.
    public static var recorded: [(name: String, state: ScreenState)] {
        var chats = ScreenState()
        chats.showSessions = true; chats.claudeInFront = true; chats.usagePercent = 42; chats.planName = "Max"
        chats.sessions = [SessionTile(title: "Refactor the renderer", working: true), SessionTile(title: "Pie menu", needsYou: true),
                          SessionTile(title: "Release notes", current: true), SessionTile(title: "Scroll lab"),
                          SessionTile(title: "A very long chat title that has to be cut somewhere"), SessionTile(title: "Six")]
        var blinkPressed = chats; blinkPressed.blink = true; blinkPressed.pressed = [4]; blinkPressed.note = label("claude.newchat")
        var fewChats = ScreenState(); fewChats.showSessions = true; fewChats.sessions = [SessionTile(title: "Only one")]
        var commands = ScreenState(); commands.usagePercent = 95; commands.note = label("claude.search")
        var recording = ScreenState(); recording.claudeInFront = true; recording.recording = true; recording.pressed = [6]
        var locked = ScreenState(); locked.lockedAppName = "Safari"
        var playing = ScreenState(); playing.page = "music"; playing.defaultScreen = MusicScreen.layout()
        playing.media = song
        playing.media.duration = 246; playing.media.position = 80; playing.media.volume = 60
        var paused = playing; paused.media.availability = .paused; paused.chatsNeedingYou = 2; paused.pressed = [5]
        var notRunning = ScreenState(); notRunning.page = "music"; notRunning.defaultScreen = MusicScreen.layout()
        var macLocked = ScreenState(); macLocked.macLocked = true; macLocked.lockClock = 3
        return [("chats", chats), ("chats-blink-pressed", blinkPressed), ("few-chats", fewChats), ("commands", commands),
                ("recording", recording), ("locked-into-app", locked), ("music-playing", playing), ("music-paused", paused),
                ("music-not-running", notRunning), ("mac-locked", macLocked)]
            .map { ($0.0, onAScreen($0.1)) }
    }

    /// More states, for the texts the recorded ones do not show.
    public static var more: [(name: String, state: ScreenState)] {
        var weekly = ScreenState()
        weekly.usageWindow = .weekly; weekly.planName = "Max"; weekly.usagePercent = 42; weekly.lockedAppName = "Safari"
        var noPlan = weekly
        noPlan.planName = nil; noPlan.lockedAppName = nil
        var plan = noPlan
        plan.planName = "Max"; plan.usageWindow = .fiveHour
        var compact = weekly
        compact.showSessions = true; compact.sessions = [SessionTile(title: "Only one")]
        var compactNoPlan = compact
        compactNoPlan.planName = nil; compactNoPlan.lockedAppName = nil
        var fiveHours = compactNoPlan
        fiveHours.usageWindow = .fiveHour; fiveHours.claudeInFront = true
        var recipeOff = ScreenState()
        recipeOff.unavailable = Dictionary(uniqueKeysWithValues: RecipeRegistry.current.modules.map { ($0.id, $0.shownName) })
        recipeOff.layout = layout([.action(.command("claude.newchat"), key: 1), .action(.command("music.next"), key: 2),
                                   .action(.command("solidcraft.fitAll"), key: 3),
                                   .action(.open("file:///"), key: 4),          // an action no key may have
                                   .action(.system(.lockMac), key: 7), .action(.system(.sleepDisplay), key: 8), .action(.system(.handBack), key: 9)])
        var musicKeys = ScreenState()
        musicKeys.media = song
        musicKeys.layout = layout([.action(.command("music.previous"), key: 1), .action(.command("music.playpause"), key: 2),
                                   .action(.command("music.next"), key: 3), .action(.command("music.volumedown"), key: 4),
                                   .action(.command("music.volumeup"), key: 5), .action(.command("music.open"), key: 6),
                                   Block(kind: "music.nowPlaying", keys: [7, 8, 9])])
        var musicStopped = musicKeys
        musicStopped.media.availability = .stopped
        // SolidCraft in front, its own "Navigate with a device app" off: the cap moved and nothing is on the bridge. The
        // warning (W02) on the default screen, over its lower row.
        var solidCraftNotConnected = ScreenState()
        solidCraftNotConnected.note = tr("device.solidcraft.note.notConnected", "SolidCraft is not connected")
        solidCraftNotConnected.warning = .solidCraftNotConnected
        solidCraftNotConnected.warningShown = true
        // The same warning on a screen of keys of its own (as a SolidCraft screen of blocks).
        var solidCraftBlocks = ScreenState()
        solidCraftBlocks.layout = layout(["Top", "Front", "Right", "Extrude", "Fillet", "Hole", "Bottom", "Back", "Left", "Undo", "Redo", "Repeat"]
            .enumerated().map { n, name in
                var block = Block.action(.keystroke(String(name.lowercased().prefix(1)), .frontApp), key: n + 1)
                block.labels[n + 1] = name
                return block
            })
        solidCraftBlocks.note = solidCraftNotConnected.note
        solidCraftBlocks.warning = .solidCraftNotConnected
        solidCraftBlocks.warningShown = true
        // An ordinary note on that screen: the grey strip.
        var noteStrip = solidCraftBlocks
        noteStrip.warning = nil; noteStrip.warningShown = false
        noteStrip.note = tr("device.solidcraft.note.rotationLocked", "Rotation locked")
        noteStrip.noteBanner = true
        return [("usage-weekly-locked", weekly), ("usage-weekly-no-plan", noPlan), ("usage-plan", plan), ("compact-locked", compact),
                ("compact-no-plan", compactNoPlan), ("compact-five-hours", fiveHours), ("recipe-off", recipeOff),
                ("music-keys", musicKeys), ("music-keys-stopped", musicStopped), ("solidcraft-not-connected", solidCraftNotConnected),
                ("solidcraft-blocks-not-connected", solidCraftBlocks), ("blocks-note", noteStrip)]
            .map { ($0.0, onAScreen($0.1)) }
    }

    public static var all: [(name: String, state: ScreenState)] { recorded + more }

    private static var song: NowPlaying {
        var media = NowPlaying()
        (media.title, media.artist, media.album) = ("Without You", "Timecop1983", "Uncoded Memory")
        media.availability = .playing
        return media
    }

    private static func label(_ command: String) -> String { ClaudeCommands.command(withID: command)?.label ?? "" }

    private static func layout(_ blocks: [Block]) -> Layout {
        Layout(id: "sample", name: "", device: DeviceKind.spaceMouseEnterprise.settingsKey, blocks: blocks)
    }

    /// A state with no screen of its own is on the Claude screen, as own mode shows it by default.
    private static func onAScreen(_ state: ScreenState) -> ScreenState {
        guard state.page.isEmpty, state.layout == nil else { return state }
        var state = state
        state.page = ClaudeScreen.layerID
        state.defaultScreen = ClaudeScreen.layout(showSessions: state.showSessions)
        return state
    }
}
