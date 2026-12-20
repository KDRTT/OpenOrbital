import Foundation
import CryptoKit

/// The app's own folders under its Application Support folder (docs/history/PLAN-open-platform.md, "Stage B contract", "Folders
/// and files"). One type builds every path; tests give it a temporary root. Nothing of the user's is ever inside the app
/// bundle ("Updating the app keeps everything").
public struct AppFolders: Hashable, Sendable {
    /// `~/Library/Application Support/OpenOrbital/` (in the store build, the same path inside its container).
    public let root: URL

    public enum Folder: String, CaseIterable, Sendable {
        /// The Recipes folder: anyone may write it; nothing in it is trusted by being there. Watched.
        case recipes = "Recipes"
        /// The approved store: the exact bytes the user approved, one `<id>.openorbital-recipe` each. The app only.
        case approved = "Approved"
        /// Automatic backups. The app only.
        case backups = "Backups"
    }

    public enum FolderError: Error, Equatable, CustomStringConvertible {
        /// The root is inside an app bundle.
        case insideAppBundle(String)
        /// The folder is there but is a link, a file or something else that is not a plain folder.
        case notAFolder(String)
        case cannotMake(String, errno: Int32)

        public var description: String {
            switch self {
            case .insideAppBundle(let path): tr("error.folders.insideApp", "Open Orbital never keeps your files inside an app: {path}", ["path": path])
            case .notAFolder(let path): tr("error.folders.notAFolder", "{path} is not a folder.", ["path": path])
            case .cannotMake(let path, let code): tr("error.folders.cannotMake", "Open Orbital can't make the folder {path} ({reason}).", ["path": path, "reason": String(cString: strerror(code))])
            }
        }
    }

    /// Folders at `root`. Refuses a root inside an app bundle (a path with a component ending in `.app`).
    public init(root: URL) throws {
        let parts = root.standardizedFileURL.pathComponents
        if parts.contains(where: { $0.lowercased().hasSuffix(".app") }) { throw FolderError.insideAppBundle(root.path) }
        self.root = root.standardizedFileURL
    }

    /// The real folders: `~/Library/Application Support/OpenOrbital/`.
    public static func standard() throws -> AppFolders {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return try AppFolders(root: base.appendingPathComponent("OpenOrbital", isDirectory: true))
    }

    public func url(_ folder: Folder) -> URL { root.appendingPathComponent(folder.rawValue, isDirectory: true) }
    public var recipes: URL { url(.recipes) }
    public var approved: URL { url(.approved) }
    public var backups: URL { url(.backups) }

    /// The approved copy's file name for a recipe id.
    public static func approvedName(_ id: String) -> String { id + "." + RecipeValidator.fileExtension }

    /// Makes the folder (and the root) when it is not there, readable and writable by the user only (0700); a folder
    /// that is there gets the same permissions. Refuses a link or a file in its place: nothing is ever followed.
    @discardableResult
    public func make(_ folder: Folder) throws -> URL {
        try Self.makeFolder(root, tighten: false)
        let url = url(folder)
        try Self.makeFolder(url, tighten: true)
        return url
    }

    private static func makeFolder(_ url: URL, tighten: Bool) throws {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            let parent = url.deletingLastPathComponent()
            if stat(parent.path, &info) != 0 {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            guard mkdir(url.path, 0o700) == 0 || errno == EEXIST else { throw FolderError.cannotMake(url.path, errno: errno) }
            guard lstat(url.path, &info) == 0 else { throw FolderError.notAFolder(url.path) }
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { throw FolderError.notAFolder(url.path) }
        if tighten, info.st_mode & 0o777 != 0o700, info.st_uid == getuid() { chmod(url.path, 0o700) }
    }
}

/// One entry of a folder, as `SafeFolder` found it. Never followed: a link is reported as a link.
public struct FolderEntry: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case file, link, folder
        /// A device file, a pipe or a socket.
        case other
    }

    public var name: String
    public var kind: Kind
    /// The size from the open file (`fstat`), in bytes; for a file read past the limit, at least `limit + 1`.
    public var size: Int
    public var modified: Date
    /// The file's bytes; nil when it is not a plain file, is over the limit, was not read, or could not be read.
    public var bytes: Data?
    /// The file's inode (with `size`, `modified` and `statusChanged`, how a scan tells that a file is unchanged).
    public var inode: UInt64
    /// When the file's contents or attributes last changed (`st_ctime`: unlike `modified`, a writer can't set it back).
    public var statusChanged: Date

    public init(name: String, kind: Kind, size: Int, modified: Date, bytes: Data?, inode: UInt64 = 0, statusChanged: Date? = nil) {
        self.name = name; self.kind = kind; self.size = size; self.modified = modified; self.bytes = bytes; self.inode = inode
        self.statusChanged = statusChanged ?? modified
    }

    /// A plain file with these bytes (tests).
    public static func file(_ name: String, _ bytes: Data, modified: Date = Date(timeIntervalSince1970: 0)) -> FolderEntry {
        FolderEntry(name: name, kind: .file, size: bytes.count, modified: modified, bytes: bytes)
    }
}

/// The recipe files of a folder: names sorted, at most `cap` of them.
public struct FolderListing: Hashable, Sendable {
    public var entries: [FolderEntry]
    /// How many names passed the filter (more than `entries.count` when the cap cut the list).
    public var count: Int
    /// False when the folder is not there (or is not a plain folder).
    public var exists: Bool

    public init(entries: [FolderEntry], count: Int? = nil, exists: Bool = true) {
        self.entries = entries; self.count = count ?? entries.count; self.exists = exists
    }
}

/// Reads a folder without following links (docs/history/DESIGN-stage-B.md, section 4.2). The folder is opened with `O_NOFOLLOW`
/// and listed from that open folder; each entry is looked at with `fstatat(AT_SYMLINK_NOFOLLOW)` and only a plain file is
/// opened (`O_NOFOLLOW | O_NONBLOCK`, so nothing can hang), checked again with `fstat` on the open file (the same file,
/// still plain), and read up to the limit: a file that grows while it is read is never held past `limit + 1` bytes.
public enum SafeFolder {
    /// The most names counted in one folder (the rest are not even counted).
    static let countLimit = 100_000

    /// The entries whose names `include` accepts, sorted by name, the first `cap` of them looked at; with `read`, their
    /// bytes read too (without it, none are: a scan reads one file at a time with `entry`).
    public static func list(_ folder: URL, cap: Int, limit: Int, read: Bool = true, include: (String) -> Bool) -> FolderListing {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return FolderListing(entries: [], exists: false) }
        defer { close(descriptor) }
        var names: [String] = []
        let listing = dup(descriptor)
        guard listing >= 0, let directory = fdopendir(listing) else {
            if listing >= 0 { close(listing) }
            return FolderListing(entries: [], exists: true)
        }
        defer { closedir(directory) }
        while names.count < countLimit, let item = readdir(directory) {
            let name = withUnsafeBytes(of: item.pointee.d_name) { raw -> String in
                let bytes = raw.bindMemory(to: UInt8.self)
                let length = Int(item.pointee.d_namlen)
                return String(decoding: UnsafeBufferPointer(rebasing: bytes.prefix(length)), as: UTF8.self)
            }
            if name == "." || name == ".." { continue }
            if include(name) { names.append(name) }
        }
        names.sort()
        let entries = names.prefix(cap).map { entry(in: descriptor, name: $0, limit: limit, read: read) }
        return FolderListing(entries: entries, count: names.count, exists: true)
    }

    /// One entry of the folder by name; nil when there is none (or the folder is not a plain folder).
    public static func entry(_ folder: URL, name: String, limit: Int, read: Bool = true) -> FolderEntry? {
        guard !name.contains("/"), name != ".", name != ".." else { return nil }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return entry(in: descriptor, name: name, limit: limit, read: read)
    }

    static func entry(in folder: Int32, name: String, limit: Int, read wanted: Bool = true) -> FolderEntry {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            return FolderEntry(name: name, kind: .other, size: 0, modified: Date(timeIntervalSince1970: 0), bytes: nil)
        }
        let kind = kindOf(info.st_mode)
        var entry = FolderEntry(name: name, kind: kind, size: Int(info.st_size), modified: date(info.st_mtimespec), bytes: nil,
                                inode: UInt64(info.st_ino), statusChanged: date(info.st_ctimespec))
        guard kind == .file, wanted else { return entry }
        let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return entry }
        defer { close(file) }
        var opened = stat()
        // The same plain file that was looked at (it was not swapped for something else in between).
        guard fstat(file, &opened) == 0, kindOf(opened.st_mode) == .file, opened.st_ino == info.st_ino, opened.st_dev == info.st_dev else {
            entry.kind = fstat(file, &opened) == 0 ? kindOf(opened.st_mode) : .other
            return entry
        }
        entry.size = Int(opened.st_size)
        entry.modified = date(opened.st_mtimespec)
        entry.statusChanged = date(opened.st_ctimespec)
        guard entry.size <= limit else { return entry }
        switch read(file, limit: limit) {
        case .some(let data) where data.count <= limit: entry.bytes = data; entry.size = data.count
        case .some(let data): entry.size = data.count               // it grew past the limit while it was read
        case .none: break
        }
        return entry
    }

    /// Reads to the end, but never more than `limit + 1` bytes; nil on a read error.
    static func read(_ file: Int32, limit: Int) -> Data? {
        var data = Data()
        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        while data.count <= limit {
            let wanted = min(chunk, limit + 1 - data.count)
            let count = buffer.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress!, wanted) }
            if count < 0 { if errno == EINTR { continue }; return nil }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    static func kindOf(_ mode: mode_t) -> FolderEntry.Kind {
        switch mode & S_IFMT {
        case S_IFREG: .file
        case S_IFLNK: .link
        case S_IFDIR: .folder
        default: .other
        }
    }

    static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }

    /// Writes `data` to `name` in the folder: first to a new hidden file with a random name (`.<name>.<random>.part`,
    /// made with `O_EXCL`, user-only, never through a link; a few tries), then renamed over `name`, so a half-written
    /// file never has the real name and nothing at a fixed temporary name can block the write.
    /// `exclusive`: the last step fails when something is at `name` already, instead of replacing it.
    public static func write(_ data: Data, to folder: URL, name: String, exclusive: Bool = false) throws {
        guard !name.contains("/"), !name.hasPrefix("."), !name.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        var part = "", file: Int32 = -1, lastError: Int32 = EEXIST
        for _ in 0..<5 {
            part = "." + name + "." + UUID().uuidString.lowercased() + ".part"
            file = openat(descriptor, part, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            if file >= 0 { break }
            lastError = errno
        }
        guard file >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: lastError) ?? .EIO) }
        var failed: Int32 = 0
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(file, raw.baseAddress! + offset, raw.count - offset)
                if count < 0 { if errno == EINTR { continue }; failed = errno; return }
                offset += count
            }
        }
        if failed == 0, fsync(file) != 0 { failed = errno }
        close(file)
        guard failed == 0 else { unlinkat(descriptor, part, 0); throw POSIXError(POSIXErrorCode(rawValue: failed) ?? .EIO) }
        let renamed = exclusive ? renameatx_np(descriptor, part, descriptor, name, UInt32(RENAME_EXCL))
                                : renameat(descriptor, part, descriptor, name)
        guard renamed == 0 else {
            let code = errno
            unlinkat(descriptor, part, 0)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// Renames an entry of the folder (the entry itself, never what a link points to). `exclusive`: fails when something
    /// is at `newName` already, instead of replacing it.
    public static func rename(_ name: String, to newName: String, in folder: URL, exclusive: Bool = false) throws {
        guard !name.contains("/"), !newName.contains("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        let done = exclusive ? renameatx_np(descriptor, name, descriptor, newName, UInt32(RENAME_EXCL))
                             : renameat(descriptor, name, descriptor, newName)
        guard done == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Deletes a file of the folder (a link itself, never its target). No error when it is not there.
    public static func delete(_ name: String, in folder: URL) throws {
        guard !name.contains("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        guard unlinkat(descriptor, name, 0) == 0 || errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

public enum RecipeHash {
    /// SHA-256 of the exact bytes, 64 lower-case hex characters.
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
