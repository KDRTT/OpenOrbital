import Foundation

/// Where a Unix socket of Open Orbital lives: a name in a folder that only the user can open (0700), the socket itself
/// 0600 (docs/history/DESIGN-mcp.md 1.2). The folder is what keeps every other user and every web page out.
public struct SocketPlace: Hashable, Sendable {
    public let folder: URL
    public let name: String

    public init(folder: URL, name: String) { self.folder = folder; self.name = name }

    public var path: String { folder.appendingPathComponent(name, isDirectory: false).path }

    /// The longest path `sockaddr_un` takes on macOS, in bytes (104 with the closing zero).
    public static let maxPathBytes = 103
    public var fits: Bool { (1...Self.maxPathBytes).contains(path.utf8.count) && !name.contains("/") && !name.isEmpty }

    /// Why the socket cannot be served or reached here.
    public enum Problem: Error, Hashable, Sendable {
        /// The path is longer than a socket's path may be.
        case pathTooLong
        /// The folder cannot be made, is a link or a file, or belongs to another user.
        case badFolder
        /// Something that is not a socket of this user is at the path. It is never removed.
        case notASocket
        /// Another process (another copy of the app) serves this socket already.
        case inUse
        case failed(Int32)
    }

    /// `sockaddr_un` for the path, handed to `body`.
    func withAddress<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        guard fits else { throw Problem.pathTooLong }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.initializeMemory(as: UInt8.self, repeating: 0)
            raw.copyBytes(from: bytes)
        }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// A new non-blocking stream socket that raises no SIGPIPE and is not inherited by a child process.
    static func makeSocket() throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Problem.failed(errno) }
        guard prepare(descriptor) else { let code = errno; close(descriptor); throw Problem.failed(code) }
        return descriptor
    }

    static func prepare(_ descriptor: Int32) -> Bool {
        var on: Int32 = 1
        return fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 && fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0
            && setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    /// Connects to the socket. A Unix socket connects at once or not at all, so this never waits.
    public func connect() throws -> Int32 {
        let descriptor = try Self.makeSocket()
        let (result, code) = try withAddress { address, length -> (Int32, Int32) in
            let result = Darwin.connect(descriptor, address, length)
            return (result, errno)
        }
        guard result == 0 else { close(descriptor); throw Problem.failed(code) }
        return descriptor
    }

    /// Makes the folder when it is not there, and checks that it is a plain folder of this user's that nobody else can
    /// open. Returns it open; the caller closes it.
    func openFolder() throws -> Int32 {
        guard fits else { throw Problem.pathTooLong }
        var info = stat()
        if lstat(folder.path, &info) != 0 {
            try? FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            guard mkdir(folder.path, 0o700) == 0 || errno == EEXIST else { throw Problem.badFolder }
        }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw Problem.badFolder }
        guard fstat(descriptor, &info) == 0, info.st_uid == getuid(),
              info.st_mode & 0o777 == 0o700 || fchmod(descriptor, 0o700) == 0 else {
            close(descriptor)
            throw Problem.badFolder
        }
        return descriptor
    }

    /// What identifies the socket file that was bound, so that only that file is ever removed again.
    struct FileID: Hashable, Sendable { var device: Int32; var inode: UInt64 }

    func fileID() -> FileID? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK else { return nil }
        return FileID(device: info.st_dev, inode: UInt64(info.st_ino))
    }

    /// Binds and listens. Who serves a place holds the lock on `<name>.lock` beside it for as long as it serves (`lock`,
    /// given back with `unlock`), so a socket file nobody holds the lock for was left behind by a process that is gone, and is
    /// replaced. `connect` cannot tell: a live socket whose queue is full refuses too. A socket that still answers without
    /// the lock means `inUse` as well; anything else at the path is left alone (`notASocket`).
    ///
    /// The process's umask is not touched (it belongs to every thread): the folder is 0700 before the socket exists, and
    /// the socket gets 0600 right after `bind`.
    func listen(backlog: Int32 = 8) throws -> (descriptor: Int32, file: FileID, lock: Int32) {
        let folder = try openFolder()
        defer { close(folder) }
        let lock = openat(folder, name + ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Problem.failed(errno) }
        do {
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw errno == EWOULDBLOCK ? Problem.inUse : Problem.failed(errno) }
            let (descriptor, file) = try bindLocked(backlog)
            return (descriptor, file, lock)
        } catch { Self.unlock(lock); throw error }
    }

    /// Lets go of the lock. Unlocked by name, not only closed: a child process that is just being started holds a copy of
    /// every descriptor until its program runs, and would keep the lock that long.
    static func unlock(_ lock: Int32) { flock(lock, LOCK_UN); close(lock) }

    private func bindLocked(_ backlog: Int32) throws -> (Int32, FileID) {
        var info = stat()
        if lstat(path, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() else { throw Problem.notASocket }
            if let other = try? connect() { close(other); throw Problem.inUse }
            guard unlink(path) == 0 || errno == ENOENT else { throw Problem.failed(errno) }
        }
        let descriptor = try Self.makeSocket()
        let code = try withAddress { address, length -> Int32 in bind(descriptor, address, length) == 0 ? 0 : errno }
        guard code == 0 else { close(descriptor); throw code == EADDRINUSE ? Problem.inUse : Problem.failed(code) }
        guard chmod(path, 0o600) == 0, let file = fileID(), Darwin.listen(descriptor, backlog) == 0 else {
            let code = errno
            close(descriptor)
            unlink(path)
            throw Problem.failed(code)
        }
        return (descriptor, file)
    }

    /// Removes the socket file, but only the one this listener made.
    func remove(_ file: FileID) { if fileID() == file { unlink(path) } }
}
