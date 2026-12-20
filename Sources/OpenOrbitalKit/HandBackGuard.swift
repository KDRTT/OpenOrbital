import Foundation

/// Keeps the hand-back promise when the app itself cannot: after a crash, a Force Quit or a `kill -9` nothing in the app
/// runs any more, and 3DconnexionHelper's LaunchAgent does not start the helper again by itself.
///
/// - `helperReleased()`: own mode is about to quit 3DconnexionHelper. A flag file is written, and a small watchdog starts
///   (see `LiveHandBackGuard.watchdogScript`) that waits for this app to end and, if the flag is still there, opens the helper.
/// - `helperBack()`: the helper runs again (or there is none to start). The flag goes and the watchdog is ended.
/// - `isSet`: read at launch. The mode controller then starts the helper again before anything else, unless own mode is
///   about to start (which would quit it anyway).
@MainActor
public protocol HandBackGuard: AnyObject {
    var isSet: Bool { get }
    func helperReleased()
    func helperBack()
}

/// The real thing: a flag file in the app's Application Support folder and a `/bin/sh` watchdog.
@MainActor
public final class LiveHandBackGuard: HandBackGuard {
    /// The watchdog. Its only inputs are its positional arguments (`$1` the flag file, `$2` the helper's path, `$3` the
    /// `open` tool), always quoted: nothing is ever put into the script's text. Its standard input is a pipe whose write
    /// end only this app holds; `read` returns at end of file, which the kernel delivers the instant the app's last copy
    /// of that end closes, however the app ends (quit, crash, `kill -9`, Force Quit). No polling, no pid that could be
    /// reused. It ignores the hang-up and interrupt signals of a terminal the app may run in. Then, if the flag file is still
    /// there and the helper is installed, it opens the helper in the background. No network, no files written; the app ends
    /// it after a normal hand-back.
    public static let watchdogScript = """
        trap '' HUP INT QUIT
        read _
        if [ -e "$1" ] && [ -d "$2" ]; then "$3" -g "$2"; fi
        """

    /// `/bin/sh` with these arguments runs the watchdog (`$0` is its name in `ps`).
    public static func watchdogArguments(flag: URL, helper: String, opener: String = "/usr/bin/open") -> [String] {
        ["-c", watchdogScript, "openorbital-handback-watchdog", flag.path, helper, opener]
    }

    /// Starts the watchdog with a pipe on its standard input and returns it with the pipe's write end, which the caller
    /// keeps open for as long as the watchdog must wait.
    ///
    /// Descriptors: Foundation's `Process` spawns with close-on-exec as the default for every descriptor but 0, 1 and 2
    /// (checked 2026-12-20: the child sees only those), so the watchdog inherits none of the app's sockets or devices, and
    /// the parent's copy of the read end is closed after launch. The write end is marked close-on-exec here as well, so
    /// no other program the app starts by any other means can hold it open and keep the watchdog waiting after the app is
    /// gone.
    static func launchWatchdog(flag: URL, helper: String, opener: String = "/usr/bin/open") throws -> (Process, FileHandle) {
        let pipe = Pipe()
        let write = pipe.fileHandleForWriting
        _ = fcntl(write.fileDescriptor, F_SETFD, fcntl(write.fileDescriptor, F_GETFD) | FD_CLOEXEC)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = watchdogArguments(flag: flag, helper: helper, opener: opener)
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { try? write.close(); throw error }
        return (process, write)
    }

    /// The flag file's name in the app's Application Support folder.
    public static let flagName = "helper-released"

    public let flag: URL
    private let helperPath: String
    private var watchdog: Process?
    /// The write end of the watchdog's standard input: open while the app lives.
    private var watchdogInput: FileHandle?

    public init(folder: URL, helperPath: String = LiveDriverHelper.path) {
        flag = folder.appendingPathComponent(Self.flagName)
        self.helperPath = helperPath
    }

    /// The flag is there (a link in its place counts too: it is never followed, and `helperBack` removes it).
    public var isSet: Bool { var info = stat(); return lstat(flag.path, &info) == 0 }

    public func helperReleased() {
        writeFlag()
        startWatchdog()
    }

    public func helperBack() {
        try? FileManager.default.removeItem(at: flag)           // first: a watchdog that sees its input close now does nothing
        if let watchdog, watchdog.isRunning { watchdog.terminate() }
        try? watchdogInput?.close()
        watchdog = nil; watchdogInput = nil
    }

    /// The folder as the app makes its folders (0700, never a link), and the flag created new, never following a link
    /// (`O_CREAT | O_EXCL | O_NOFOLLOW`, 0600). One that is there already stays.
    private func writeFlag() {
        let folder = flag.deletingLastPathComponent()
        var info = stat()
        if lstat(folder.path, &info) != 0 {
            try? FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard mkdir(folder.path, 0o700) == 0 || errno == EEXIST, lstat(folder.path, &info) == 0 else { return }
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { NSLog("[OpenOrbital] hand-back flag: %@ is not a folder", folder.path); return }
        let fd = open(flag.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            if errno != EEXIST { NSLog("[OpenOrbital] hand-back flag not written (errno %d)", errno) }
            return
        }
        let text = Array("own mode quit 3DconnexionHelper\n".utf8)
        _ = text.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    private func startWatchdog() {
        guard watchdog?.isRunning != true else { return }
        do {
            let (process, input) = try Self.launchWatchdog(flag: flag, helper: helperPath)
            watchdog = process; watchdogInput = input
        } catch { NSLog("[OpenOrbital] hand-back watchdog did not start: %@", "\(error)") }
    }
}
