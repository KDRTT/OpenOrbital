import AppKit
import Foundation
import Testing
@testable import OpenOrbitalKit

@MainActor
struct MediaTests {
    func make(_ media: FakeMediaPlayer, sent: Sent = Sent()) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(
            send: { _, _ in sent.count += 1; return true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
            media: media, settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
    }
    final class Sent { var count = 0 }

    @Test func v2ShowsTheMediaScreenAndV1GoesBack() {
        let media = FakeMediaPlayer(), c = make(media)
        #expect(c.screenState.page == "claude")
        c.handle(.key(code: 104, down: true)); c.handle(.key(code: 0, down: false))        // V2
        #expect(c.screenState.page == "music" && media.calls == ["start"])
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))        // V1
        #expect(c.screenState.page == "claude" && media.calls == ["start", "stop"])
    }

    @Test func v3DoesNothingYet() {
        let c = make(FakeMediaPlayer())
        c.handle(.key(code: 105, down: true))
        #expect(c.screenState.page == "claude")
    }

    @Test func mediaKeysControlThePlayerAndNotClaude() {
        let media = FakeMediaPlayer(), sent = Sent(), c = make(media, sent: sent)
        c.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42)
        c.handle(.key(code: 104, down: true)); c.handle(.key(code: 0, down: false))
        for code in [16, 17, 18, 22, 77, 78] { c.handle(.key(code: code, down: true)); c.handle(.key(code: 0, down: false)) }
        #expect(media.calls == ["start", "previous", "playpause", "next", "volume -10", "volume 10", "open"])
        c.handle(.key(code: 13, down: true))                                               // key 1 is not a chat key here
        #expect(sent.count == 0)
    }

    @Test func claudeKeysWorkAgainAfterV1() {
        let sent = Sent(), c = make(FakeMediaPlayer(), sent: sent)
        c.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42)
        c.handle(.key(code: 104, down: true)); c.handle(.key(code: 103, down: true))
        c.handle(.key(code: 16, down: true))                                               // key 4 = New chat
        #expect(sent.count == 1)
    }

    @Test func withoutAPlayerV2StaysOnClaude() {
        let c = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                                     settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
        c.handle(.key(code: 104, down: true))
        #expect(c.screenState.page == "claude" && c.screenState.note == "No media player")
    }

    @Test func playingStateAndPositionShowOnTheScreen() {
        let media = FakeMediaPlayer()
        var np = NowPlaying(); np.availability = .playing; np.title = "Song"; np.artist = "Band"; np.album = "Album"; np.duration = 200; np.position = 30
        media.nowPlaying = np
        let c = make(media)
        c.handle(.key(code: 104, down: true))
        c.redrawIfNeeded()
        #expect(c.screenState.media.title == "Song" && c.screenState.media.isPlaying)
        np.position = 31; media.nowPlaying = np
        c.redrawIfNeeded()
        #expect(c.screenState.media.position == 31)
    }

    @Test func parsesTheMusicReply() {
        let sep = "\u{1F}"
        let r = AppleMusicPlayer.parse(["playing", "Song, with comma", "Band", "Album", "211", "93", "60"].joined(separator: sep))
        #expect(r?.availability == .playing && r?.title == "Song, with comma" && r?.duration == 211 && r?.position == 93 && r?.volume == 60)
        #expect(AppleMusicPlayer.parse("paused" + sep + "T" + sep + "A" + sep + "B" + sep + "10" + sep + "0" + sep + "5")?.availability == .paused)
        #expect(AppleMusicPlayer.parse("stopped")?.availability == .stopped)
        #expect(AppleMusicPlayer.parse("garbage") == nil)
    }

    /// Found 2026-12-12: `round` inside the Music tell block fails, so duration and position read 0 (no progress bar).
    @Test func theInfoScriptReadsWholeSecondsWithoutRound() {
        #expect(!AppleMusicPlayer.infoScript.contains("round"))
        #expect(AppleMusicPlayer.infoScript.contains("(duration of t) div 1"))
        #expect(AppleMusicPlayer.infoScript.contains("(player position) div 1"))
    }

    /// Streamed tracks: the cover comes from the iTunes Search service, only when title and artist match exactly.
    @Test func theSearchedCoverMustMatchTheTrack() throws {
        let url = try #require(ITunesCover.searchURL(artist: "Some Band", title: "Café & Co"))
        #expect(url.absoluteString.hasPrefix("https://itunes.apple.com/search?") && url.absoluteString.contains("Caf%C3%A9%20%26%20Co"))
        #expect(ITunesCover.searchURL(artist: "Some Band", title: "") == nil)
        let reply = Data(#"""
        {"resultCount":3,"results":[
          {"artistName":"Some Band Tribute","trackName":"Cafe & Co","artworkUrl100":"https://is1-ssl.mzstatic.com/wrong/100x100bb.jpg"},
          {"artistName":"some band","trackName":"CAFE & CO","artworkUrl100":"https://is1-ssl.mzstatic.com/right/100x100bb.jpg"},
          {"artistName":"Some Band","trackName":"Café & Co (Live)","artworkUrl100":"https://is1-ssl.mzstatic.com/live/100x100bb.jpg"}]}
        """#.utf8)
        #expect(ITunesCover.coverURL(in: reply, artist: "Some Band", title: "Café & Co")?.absoluteString
                == "https://is1-ssl.mzstatic.com/right/600x600bb.jpg")
        #expect(ITunesCover.coverURL(in: reply, artist: "Other", title: "Café & Co") == nil)      // never a wrong cover
        #expect(ITunesCover.coverURL(in: Data("{}".utf8), artist: "Some Band", title: "Café & Co") == nil)
    }

    /// Code review 5: only Apple's search and cover hosts, over HTTPS, are ever asked.
    @Test func coversComeOnlyFromApple() {
        for good in ["https://itunes.apple.com/search?term=x", "https://is1-ssl.mzstatic.com/image/thumb/a/600x600bb.jpg"] {
            #expect(ITunesCover.isAllowed(URL(string: good)!), "\(good)")
        }
        for bad in ["http://is1-ssl.mzstatic.com/a.jpg", "https://example.com/a.jpg", "https://mzstatic.com.evil.net/a.jpg",
                    "https://evilmzstatic.com/a.jpg", "file:///etc/passwd", "https://user@is1.mzstatic.com/a.jpg",
                    "https://is1.mzstatic.com:8443/a.jpg", "https://itunes.apple.com.evil.net/search"] {
            #expect(!ITunesCover.isAllowed(URL(string: bad)!), "\(bad)")
        }
        let reply = Data(#"{"results":[{"artistName":"A","trackName":"T","artworkUrl100":"https://example.com/100x100bb.jpg"}]}"#.utf8)
        #expect(ITunesCover.coverURL(in: reply, artist: "A", title: "T") == nil)
        #expect(AppleMusicPlayer.fetch(URL(string: "https://example.com/")!) == nil)              // refused before any request
    }

    @Test func aStreamWithoutDurationStillParses() {
        let sep = "\u{1F}"
        let r = AppleMusicPlayer.parse(["playing", "Radio Station", "", "", "0", "12", "50"].joined(separator: sep))
        #expect(r?.title == "Radio Station" && r?.duration == 0 && r?.isPlaying == true)
    }

    @Test func mediaScreenDiffersFromTheClaudeScreenAndFillsIt() {
        var state = ScreenState()
        let claude = ScreenRenderer.render(state)
        state.page = "music"; state.defaultScreen = MusicScreen.layout()
        let idle = ScreenRenderer.render(state)
        #expect(idle != claude && idle.count == ScreenLayout.width * ScreenLayout.height && !idle.contains(0))
        state.media.availability = .playing; state.media.title = "A very long song title that has to wrap"; state.media.artist = "Artist"
        state.media.duration = 200; state.media.position = 50; state.media.volume = 40
        #expect(ScreenRenderer.render(state) != idle)
    }

    /// The cover is drawn where the ♫ placeholder would be (found on the device 2026-12-12).
    @Test func theCoverIsDrawn() throws {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                                samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0, bitsPerPixel: 0))
        let bytes = try #require(rep.bitmapData)
        for i in 0..<(rep.bytesPerRow * 64) { bytes[i] = i % 3 == 0 ? 255 : 0 }          // pure red
        let jpeg = try #require(rep.representation(using: .jpeg, properties: [:]))
        var state = ScreenState()
        state.page = "music"; state.defaultScreen = MusicScreen.layout()
        state.media.availability = .playing; state.media.title = "Song"; state.media.duration = 200
        state.media.artwork = jpeg; state.media.artworkID = 1
        let frame = ScreenRenderer.render(state)
        // The middle of the cover square: 10 px into the media panel (keys 1–9), as tall as the panel less 20 px.
        let panel = try #require(ScreenLayout.cell(forKey: 1)).union(try #require(ScreenLayout.cell(forKey: 9)))
        let x = Int(panel.minX + 10 + (panel.height - 20) / 2), y = Int(panel.midY)
        let pixel = frame[y * ScreenLayout.width + x]
        let red = Int(pixel & 0x1F), green = Int((pixel >> 5) & 0x3F), blue = Int(pixel >> 11)
        #expect(red > 20 && green < 10 && blue < 6, "cover pixel r\(red) g\(green) b\(blue)")
    }
}
