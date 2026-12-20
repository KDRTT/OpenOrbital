import AppKit
import Foundation

/// What the media screen shows about the music player.
public struct NowPlaying: Equatable, Sendable {
    public enum Availability: Sendable { case notRunning, stopped, paused, playing }
    public var availability: Availability = .notRunning
    public var title = "", artist = "", album = ""
    /// Seconds.
    public var duration = 0, position = 0
    /// 0...100, nil when unknown.
    public var volume: Int?
    /// Changes when the track (and so the cover) changes, so a redraw is cheap to detect.
    public var artworkID = 0
    /// Cover image data (PNG, JPEG, TIFF). Left out of `==`: `artworkID` stands for it.
    public var artwork: Data?

    public init() {}

    public static func == (a: NowPlaying, b: NowPlaying) -> Bool {
        a.availability == b.availability && a.title == b.title && a.artist == b.artist && a.album == b.album
            && a.duration == b.duration && a.position == b.position && a.volume == b.volume && a.artworkID == b.artworkID
    }

    public var isPlaying: Bool { availability == .playing }
}

/// A music player that can be watched and controlled. Everything may be called from the main thread and must not block it.
public protocol MediaPlayer: AnyObject, Sendable {
    var nowPlaying: NowPlaying { get }
    /// Polling on (while the media screen is showing) or off.
    func start()
    func stop()
    func playPause()
    func next()
    func previous()
    func changeVolume(by delta: Int)
    func openApp()
}

/// Apple Music through its scripting interface (`osascript`, run on a background queue with a time limit).
/// The first use makes macOS ask whether OpenOrbital may control Music (Privacy & Security › Automation);
/// only the user can allow that. Never launches Music by itself while only polling.
public final class AppleMusicPlayer: MediaPlayer, @unchecked Sendable {
    public static let bundleID = "com.apple.Music"
    private static let separator = "\u{1F}"

    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.music", qos: .userInitiated)
    private let lock = NSLock()
    private var state = NowPlaying()
    private var sampledAt = Date()
    private var timer: DispatchSourceTimer?
    private var lastTrackKey = ""
    private var artCounter = 0
    /// While the current track has no cover, the next time to ask again (Music may attach a streamed track's cover
    /// seconds after it starts, seen 2026-12-12). Each try is one short script.
    private var nextCoverTry = Date.distantPast
    /// Optional diagnostics, called on the player's queue (the app writes them to stderr when CSM_DEBUG=1).
    public var debug: ((String) -> Void)?
    /// Covers found with the iTunes Search service, by track (nil: looked up, none found). One lookup per track.
    private var searchedCovers: [String: Data?] = [:]
    private let artworkURL: URL

    public init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OpenOrbital", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        artworkURL = dir.appendingPathComponent("cover.tmp")
    }

    deinit { timer?.cancel() }

    /// The last reading; while playing, the position moves on by itself between two readings.
    public var nowPlaying: NowPlaying {
        lock.lock(); defer { lock.unlock() }
        var copy = state
        if copy.isPlaying {
            let elapsed = Int(Date().timeIntervalSince(sampledAt))
            copy.position = min(copy.position + elapsed, max(copy.duration, copy.position))
        }
        return copy
    }

    public func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: 1.0)
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
        }
    }

    public func stop() {
        queue.async { [weak self] in self?.timer?.cancel(); self?.timer = nil }
    }

    public func playPause() { command("playpause") }
    public func next() { command("next track") }
    public func previous() { command("previous track") }
    public func changeVolume(by delta: Int) {
        lock.lock(); let current = state.volume; lock.unlock()
        guard let current else { return }
        command("set sound volume to \(max(0, min(100, current + delta)))")
    }

    public func openApp() { queue.async { _ = Self.run(#"tell application "Music" to activate"#) } }

    private func command(_ line: String) {
        queue.async { [weak self] in
            _ = Self.run("tell application \"Music\" to \(line)")
            self?.poll()                                   // show the result at once
        }
    }

    // MARK: polling (on `queue`)

    /// Every field is read separately: streams and radio tracks have no duration, position or album, and one missing
    /// value must not hide the rest (seen 2026-10-25: a streaming track failed with "duration … cannot be converted to real").
    /// Whole seconds with `div 1`, never `round`: inside `tell application "Music"`, `round` asks Music to convert the
    /// value and it refuses ("cannot be converted to real", seen 2026-12-12), so duration and position read 0 and the
    /// progress bar disappears.
    static let infoScript = """
    tell application "Music"
      if player state is stopped then return "stopped"
      set sep to (ASCII character 31)
      set s to "paused"
      if player state is playing then set s to "playing"
      set tName to "" 
      set tArtist to ""
      set tAlbum to ""
      set tDuration to "0"
      set tPosition to "0"
      set tVolume to "0"
      try
        set t to current track
        try
          set tName to (name of t) as text
        end try
        try
          set tArtist to (artist of t) as text
        end try
        try
          set tAlbum to (album of t) as text
        end try
        try
          set tDuration to (((duration of t) div 1) as text)
        end try
      end try
      try
        set tPosition to (((player position) div 1) as text)
      end try
      try
        set tVolume to (sound volume as text)
      end try
      return s & sep & tName & sep & tArtist & sep & tAlbum & sep & tDuration & sep & tPosition & sep & tVolume
    end tell
    """

    private func poll() {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty else {
            publish(NowPlaying()); return
        }
        guard let output = Self.run(Self.infoScript) else { return }          // a failed or slow call keeps the old reading
        var reading = Self.parse(output) ?? NowPlaying()
        let key = reading.title + "|" + reading.artist + "|" + reading.album
        if reading.availability == .stopped || reading.title.isEmpty { lastTrackKey = ""; publish(reading); return }
        lock.lock(); let previous = state; lock.unlock()
        if key == lastTrackKey, previous.artwork != nil || Date() < nextCoverTry {
            reading.artwork = previous.artwork; reading.artworkID = previous.artworkID
        } else {
            // A new track, or one still without a cover: read it, from Music, else from the iTunes Search service.
            lastTrackKey = key
            nextCoverTry = Date().addingTimeInterval(3)
            artCounter += 1
            reading.artworkID = artCounter
            let fromMusic = loadArtwork()
            reading.artwork = fromMusic ?? searchedCover(key: key, artist: reading.artist, title: reading.title)
            debug?("cover for \"\(reading.title)\": " + (fromMusic != nil ? "from Music" : reading.artwork != nil ? "from iTunes Search" : "none yet, again in 3 s"))
        }
        publish(reading)
    }

    /// A streamed Apple Music track shows its cover in Music but scripting reports none (`artworks: 0`, seen 2026-12-12).
    /// Then the cover comes from Apple's public iTunes Search service, by artist and title (the maintainer agreed 2026-12-12 that
    /// these two go to Apple for it). Runs on `queue`; at most one lookup per track.
    private func searchedCover(key: String, artist: String, title: String) -> Data? {
        if let known = searchedCovers[key] { return known }
        // A failed request is not remembered (asked again at the next try); an answer without a match is.
        guard let url = ITunesCover.searchURL(artist: artist, title: title), let reply = Self.fetch(url) else {
            debug?("iTunes Search: no answer"); return nil
        }
        var found: Data?
        if let cover = ITunesCover.coverURL(in: reply, artist: artist, title: title) {
            guard let image = Self.fetch(cover) else { debug?("iTunes Search: cover didn't load"); return nil }
            found = image
        }
        if searchedCovers.count > 200 { searchedCovers.removeAll() }
        searchedCovers[key] = found
        return found
    }

    /// A small GET with a 5 s limit; nil on any error, and nil without asking for anything but Apple's iTunes Search and
    /// its covers over HTTPS (`ITunesCover.isAllowed`): a cover link comes from the search's reply.
    static func fetch(_ url: URL) -> Data? {
        guard ITunesCover.isAllowed(url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("OpenOrbital", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result = data }
            done.signal()
        }.resume()
        return done.wait(timeout: .now() + 6) == .success ? result : nil
    }

    private func loadArtwork() -> Data? {
        let path = artworkURL.path
        try? FileManager.default.removeItem(at: artworkURL)
        let script = """
        tell application "Music"
          try
            set d to (raw data of artwork 1 of current track)
            set f to open for access POSIX file "\(path)" with write permission
            set eof f to 0
            write d to f
            close access f
            return "ok"
          on error
            try
              close access POSIX file "\(path)"
            end try
            return "none"
          end try
        end tell
        """
        guard Self.run(script) == "ok" else { return nil }
        return try? Data(contentsOf: artworkURL)
    }

    private func publish(_ reading: NowPlaying) {
        lock.lock(); state = reading; sampledAt = Date(); lock.unlock()
    }

    /// "playing␟Title␟Artist␟Album␟211␟93␟60" (␟ = ASCII 31) → NowPlaying.
    static func parse(_ output: String) -> NowPlaying? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var reading = NowPlaying()
        if text == "stopped" { reading.availability = .stopped; return reading }
        let parts = text.components(separatedBy: separator)
        guard parts.count == 7 else { return nil }
        reading.availability = parts[0] == "playing" ? .playing : .paused
        reading.title = parts[1]; reading.artist = parts[2]; reading.album = parts[3]
        reading.duration = Int(parts[4]) ?? 0
        reading.position = Int(parts[5]) ?? 0
        reading.volume = Int(parts[6])
        return reading
    }

    /// Runs one AppleScript with `osascript`; nil on error or when it takes longer than 4 s.
    @discardableResult
    static func run(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        // The handler is set before the process starts: set after, a quick script could end first and the wait would
        // run out its 4 s and count the call as failed (a track then kept no cover).
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        let deadline = DispatchTime.now() + 4
        if done.wait(timeout: deadline) == .timedOut { process.terminate(); return nil }
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// For tests and demos.
/// Apple's public iTunes Search service, for the cover of a track that Music doesn't share (streamed tracks).
enum ITunesCover {
    static func searchURL(artist: String, title: String) -> URL? {
        let term = (artist + " " + title).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, var parts = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        parts.queryItems = [URLQueryItem(name: "term", value: term), URLQueryItem(name: "media", value: "music"),
                            URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "10")]
        return parts.url
    }

    /// HTTPS to the iTunes Search host or Apple's cover servers (`*.mzstatic.com`) only.
    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        return host == "itunes.apple.com" || host.hasSuffix(".mzstatic.com")
    }

    /// The 600 px cover of the result whose title and artist match (ignoring case and accents); nil when none does,
    /// so a wrong cover is never shown.
    static func coverURL(in reply: Data, artist: String, title: String) -> URL? {
        struct Reply: Decodable { let results: [Result] }
        struct Result: Decodable { let artistName: String?; let trackName: String?; let artworkUrl100: String? }
        func same(_ a: String?, _ b: String) -> Bool {
            guard let a else { return false }
            return a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        guard let results = try? JSONDecoder().decode(Reply.self, from: reply).results,
              let match = results.first(where: { same($0.trackName, title) && same($0.artistName, artist) }),
              let small = match.artworkUrl100 else { return nil }
        return URL(string: small.replacingOccurrences(of: "100x100bb", with: "600x600bb")).flatMap { isAllowed($0) ? $0 : nil }
    }
}

public final class FakeMediaPlayer: MediaPlayer, @unchecked Sendable {
    public var nowPlaying = NowPlaying()
    public private(set) var calls: [String] = []
    public init() {}
    public func start() { calls.append("start") }
    public func stop() { calls.append("stop") }
    public func playPause() { calls.append("playpause") }
    public func next() { calls.append("next") }
    public func previous() { calls.append("previous") }
    public func changeVolume(by delta: Int) { calls.append("volume \(delta)") }
    public func openApp() { calls.append("open") }
}
