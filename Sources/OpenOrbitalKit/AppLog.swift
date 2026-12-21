import Foundation

/// The app's small, always-on log: `~/Library/Logs/OpenOrbital/OpenOrbital.log`, for the user's own troubleshooting and the
/// diagnostic report. It holds what happened to the app, never what the user did with it: app start and version, mode
/// switches, devices coming and going (model only), 3DconnexionHelper quit and started (the hand-back), the navigation
/// bridge's clients, and errors. Never a key press, never anything of Claude (chat titles, prompts, usage).
///
/// Every line passes `DiagnosticRedaction` first, so a path in the home folder is written with `~`. Writing happens on its
/// own queue and never throws into the app: a log that cannot be written is simply not written. At `maxBytes` the file
/// becomes `OpenOrbital.1.log` (the one before is dropped), so the folder never holds more than about twice that.
///
/// `shared` writes nothing until the app calls `start` (tests and the command-line helpers never do). With `CSM_DEBUG=1`
/// each line also goes to standard error, as the developer log always did.
public final class AppLog: @unchecked Sendable {
    public static let shared = AppLog()

    /// The log's folder in the user's Library.
    public static var standardFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OpenOrbital", isDirectory: true)
    }
    public static let fileName = "OpenOrbital.log"
    /// The key log (`AppSettings.keyLog`): own screen mode writes each key's timing here, from its next start. It is not
    /// this log and never goes into the diagnostic report.
    public static var keyLogURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OpenOrbital/keys.log")
    }
    public static let previousFileName = "OpenOrbital.1.log"

    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.log", qos: .utility)
    // Only touched on `queue`.
    private var folder: URL?
    private var size: Int = 0
    private var maxBytes = 512 * 1024
    private var echo = false
    private var redaction = DiagnosticRedaction.Identity.current
    private let clock: @Sendable () -> Date

    public init(clock: @escaping @Sendable () -> Date = { Date() }) { self.clock = clock }

    /// Starts writing into `folder` (made when missing). `echo`: also to standard error (`CSM_DEBUG=1`).
    public func start(folder: URL = AppLog.standardFolder, maxBytes: Int = 512 * 1024, echo: Bool = false,
                      redaction: DiagnosticRedaction.Identity = .current) {
        queue.sync {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.folder = folder
            self.maxBytes = max(1024, maxBytes)
            self.echo = echo
            self.redaction = redaction
            let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(Self.fileName).path)
            size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        }
    }

    /// Stops writing (tests).
    public func stop() { queue.sync { folder = nil } }

    /// The file being written, nil before `start`.
    public var fileURL: URL? { queue.sync { folder?.appendingPathComponent(Self.fileName) } }

    /// One line: "2026-12-21 10:04:05.120 [area] text". `area` is a short word: app, mode, device, helper, bridge, error.
    public func write(_ area: String, _ text: String) {
        let date = clock()
        queue.async { [self] in
            guard folder != nil || echo else { return }
            let line = Self.timestamp(date) + " [" + area + "] " + DiagnosticRedaction.redact(text, identity: redaction)
                .replacingOccurrences(of: "\n", with: " ") + "\n"
            if echo { FileHandle.standardError.write(Data(("[OpenOrbital] " + line).utf8)) }
            append(line)
        }
    }

    /// Waits until every line asked for so far is written (tests, and before a report reads the file).
    public func flush() { queue.sync {} }

    /// The last `count` lines of the log (the previous file first when the current one is short).
    public func tail(_ count: Int) -> [String] {
        queue.sync {
            guard let folder else { return [] }
            return Self.tail(count, folder: folder)
        }
    }

    /// The last `count` lines of the log in `folder`.
    static func tail(_ count: Int, folder: URL) -> [String] {
        func lines(_ name: String) -> [String] {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return [] }
            return String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        }
        var out = lines(fileName)
        if out.count < count { out = lines(previousFileName) + out }
        return Array(out.suffix(count))
    }

    // MARK: On the queue

    private func append(_ line: String) {
        guard let folder else { return }
        let data = Data(line.utf8)
        let file = folder.appendingPathComponent(Self.fileName)
        if size + data.count > maxBytes, size > 0 {
            let previous = folder.appendingPathComponent(Self.previousFileName)
            try? FileManager.default.removeItem(at: previous)
            try? FileManager.default.moveItem(at: file, to: previous)
            size = 0
        }
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            size = 0
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        guard (try? handle.seekToEnd()) != nil, (try? handle.write(contentsOf: data)) != nil else { return }
        size += data.count
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.string(from: date)
    }
}

/// What a log line is about.
public enum LogArea: String, Sendable { case app, mode, device, helper, bridge, error }

extension AppLog {
    /// One line in the shared log: `AppLog.log(.mode, "own mode runs")`.
    public static func log(_ area: LogArea, _ text: String) { shared.write(area.rawValue, text) }
}
