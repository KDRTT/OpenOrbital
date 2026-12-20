import Testing
import Foundation
@testable import OpenOrbitalKit

/// Frames of a fixed set of screens, fingerprinted. Recorded before stage 2 task 3 changed how the screen is drawn, so
/// that change can prove it draws the same pixels. A new macOS can change text rendering: if every fingerprint changes at
/// once after an update and nothing else changed, record them again (`FIXTURE_DUMP=1 scripts/test.sh` writes the PNGs
/// and prints the new values).
struct ScreenFixtureTests {
    static func states() -> [(name: String, state: ScreenState)] { ScreenSamples.recorded }

    /// Recorded 2026-12-12 on macOS 27.2 (Apple silicon), before stage 2 task 3.
    static let recorded: [String: UInt64] = [
        "chats": 0xdd74b55707fd1e01,
        "chats-blink-pressed": 0xa4a6826dd3a80a27,
        "few-chats": 0xe8c9856ade81be4f,
        "commands": 0x7c58782f529cb69e,
        "recording": 0xaf6452cb645a43a6,
        "locked-into-app": 0x5392696b04f934ee,
        "music-playing": 0x5cd84140cb19d8a2,
        "music-paused": 0x13738e9b02701abc,
        "music-not-running": 0x4ab761fd27af5ced,
        "mac-locked": 0xe64f1b28078e489,
    ]

    /// FNV-1a over the 16-bit pixels.
    static func fingerprint(_ frame: [UInt16]) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for pixel in frame { for byte in [UInt8(pixel & 0xFF), UInt8(pixel >> 8)] { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 } }
        return hash
    }

    @Test func theScreensDrawAsRecorded() {
        var lines: [String] = []
        for (name, state) in Self.states() {
            let value = Self.fingerprint(ScreenRenderer.render(state))
            lines.append(#"        ""# + name + #"": 0x"# + String(value, radix: 16) + ",")
            if ProcessInfo.processInfo.environment["FIXTURE_DUMP"] == "1" { print("fixture " + lines.last!) }
            #expect(Self.recorded[name] == value, "\(name) changed")
        }
    }
}

extension ScreenState {
    /// The state on the Claude screen, as own mode shows it by default (tests that draw a bare state).
    func onClaudeScreen() -> ScreenState {
        var state = self
        state.page = ClaudeScreen.layerID
        state.defaultScreen = ClaudeScreen.layout(showSessions: showSessions)
        return state
    }
}
