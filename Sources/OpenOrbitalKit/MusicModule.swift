import Foundation
import OpenOrbitalCore
import OpenOrbitalProviders

/// The Music screen as a layout (its recipe puts it on V2 by default): now playing on keys 1–3 and 7–9, the transport and
/// volume keys on the right. The command ids are stored in users' layouts: never rename one.
enum MusicScreen {
    static let layerID = "music"
    static var commands: [(key: Int, id: String)] { ProviderScreens.musicCommands }

    static func layout(device: String = DeviceKind.spaceMouseEnterprise.settingsKey) -> Layout {
        ProviderScreens.music(layer: layerID, device: device)
    }
}

/// The Apple Music screen (V2 key): cover, title, progress, and the transport and volume keys.
@MainActor
final class MusicModule: OwnModule {
    static let provider = BuiltInProvider.music.rawValue
    var provider: String? { Self.provider }
    private unowned let host: StandaloneController
    private let media: MediaPlayer?

    init(host: StandaloneController, media: MediaPlayer?) {
        self.host = host; self.media = media
    }

    var defaultScreen: Layout? { MusicScreen.layout() }
    var layerID: String? { MusicScreen.layerID }
    var appBundleID: String? { AppleMusicPlayer.bundleID }

    /// The player is read while something of Music's is on the screen (its block or one of its commands, on any screen).
    private var reading = false

    func stop() { media?.stop(); reading = false }

    func canShow(layer id: String) -> Bool {
        guard id == MusicScreen.layerID, media == nil else { return true }
        host.state.note = tr("device.music.note.noPlayer", "No media player")
        return false
    }

    func pageChanged(to layer: String) { syncReading() }

    /// True when the layout shows something that needs the player.
    static func needsPlayer(_ layout: Layout) -> Bool {
        layout.blocks.contains { block in
            block.kind.hasPrefix("music.") || block.keys.contains { if case .command(let id) = block.action(for: $0) { id.hasPrefix("music.") } else { false } }
        }
    }

    func run(command id: String) -> Bool {
        guard id.hasPrefix("music.") else { return false }
        guard let media else { return true }
        switch id {
        case "music.previous": media.previous(); host.state.confirm(tr("device.music.note.previous", "Previous"))
        case "music.playpause": media.playPause(); host.state.confirm(host.state.media.isPlaying ? tr("device.music.note.pause", "Pause") : tr("device.music.note.play", "Play"))
        case "music.next": media.next(); host.state.confirm(tr("device.music.note.next", "Next"))
        case "music.volumedown": media.changeVolume(by: -10); host.state.confirm(tr("device.music.note.volumeDown", "Volume down"))
        case "music.volumeup": media.changeVolume(by: 10); host.state.confirm(tr("device.music.note.volumeUp", "Volume up"))
        case "music.open": media.openApp(); host.state.confirm(tr("device.music.note.music", "Music"))
        default: break
        }
        return true
    }

    func beforeRedraw() { syncReading() }

    /// Starts or stops reading the player as the screen needs it, and brings the screen's copy up to date.
    private func syncReading() {
        guard let media else { return }
        let needed = Self.needsPlayer(host.state.screenLayout)
        if needed != reading {
            reading = needed
            if needed { media.start() } else { media.stop() }
        }
        if needed { host.state.media = media.nowPlaying }
    }
}
