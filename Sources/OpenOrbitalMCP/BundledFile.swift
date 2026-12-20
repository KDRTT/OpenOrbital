import Foundation

// How the helper finds and reads its own files (review finding F1, 2026-12-13). Never through Foundation's main bundle or
// the environment: CoreFoundation takes the main bundle's executable from an environment variable, so a caller could
// point the helper at a fake bundle (a test does exactly that). The executable's place comes from the kernel (`_NSGetExecutablePath`, then `realpath`). Every file is
// opened with O_NOFOLLOW and O_NONBLOCK (a link or a FIFO is refused, nothing can hang), must be a regular file whose
// real path is the path asked for (no link in any folder on the way), and is read up to a size cap, measured with
// `fstat` on the open descriptor.

enum BundledFile {
    /// This process's executable, as the kernel knows it, with every link resolved.
    static func executablePath() -> String? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        guard size > 0, size < 16 * 1024 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return realPath(String(decoding: bytes, as: UTF8.self))
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// True for a real folder (not a link to one).
    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    /// The file's bytes, or nil when it is missing, a link, not a regular file, reached through a link, or over `cap`.
    static func read(_ url: URL, cap: Int) -> Data? {
        let path = url.path
        guard realPath(path) == path else { return nil }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size >= 0, info.st_size <= cap else { return nil }
        var data = Data(count: Int(info.st_size))
        var offset = 0
        let complete = data.withUnsafeMutableBytes { raw -> Bool in
            while offset < raw.count {
                let count = Darwin.read(descriptor, raw.baseAddress! + offset, raw.count - offset)
                if count < 0 && errno == EINTR { continue }
                if count <= 0 { return false }
                offset += count
            }
            return true
        }
        return complete ? data : nil
    }
}
