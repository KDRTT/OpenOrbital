import Foundation

/// The repository this build was compiled from: development builds (`swift run`, `swift test`) read their files there,
/// because only `scripts/build.sh` copies them into a bundle.
///
/// The packaged app has no such place: `scripts/build.sh` sets `OPENORBITAL_BUNDLED`, and this is nil. `#filePath` writes the
/// builder's folder, with the account name, into the binary, and an app on somebody's Mac must not look for files at a path
/// from another Mac. So this is the only use of `#filePath` in `Sources/` (a test checks it), and `scripts/build.sh`
/// refuses a binary that holds the builder's home folder.
public enum SourceTree {
    public static var root: URL? {
        #if OPENORBITAL_BUNDLED
        return nil
        #else
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        #endif
    }
}
