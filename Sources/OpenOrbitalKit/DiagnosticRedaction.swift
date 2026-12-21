import Foundation
import SystemConfiguration

/// Takes out of a text what says who the user is: the home folder becomes `~`, another user's folder `/Users/(someone)`,
/// the computer's names `(computer)`, the user's full and short name `(user)`, and anything that looks like an email
/// address `(email)`. Used on every line of the log and once more on the whole diagnostic report. Pure: the identity is
/// passed in, so tests choose it.
public enum DiagnosticRedaction {
    public struct Identity: Sendable, Equatable {
        /// The home folder's path ("/Users/name").
        public var home: String
        /// The short user name ("name").
        public var userName: String
        /// The full name ("First Last"); empty when unknown.
        public var fullName: String
        /// The computer's names (sharing name, local host name, host name); empty ones are left out.
        public var computerNames: [String]

        public init(home: String, userName: String, fullName: String = "", computerNames: [String] = []) {
            self.home = home; self.userName = userName; self.fullName = fullName; self.computerNames = computerNames
        }

        /// This Mac's user and computer, read once. Local calls only (no network name lookup).
        public static let current: Identity = {
            var names: [String] = []
            if let name = SCDynamicStoreCopyComputerName(nil, nil) as String? { names.append(name) }
            if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { names.append(name); names.append(name + ".local") }
            var buffer = [CChar](repeating: 0, count: 256)
            if gethostname(&buffer, buffer.count) == 0 {
                let host = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                names.append(host)
            }
            return Identity(home: FileManager.default.homeDirectoryForCurrentUser.path, userName: NSUserName(), fullName: NSFullUserName(),
                            computerNames: names)
        }()
    }

    public static let user = "(user)"
    public static let computer = "(computer)"
    public static let someone = "(someone)"
    public static let email = "(email)"

    public static func redact(_ text: String, identity: Identity) -> String {
        var out = text
        // 1. Paths: the home folder (also as a file URL and with a trailing slash), then any other user's folder.
        let home = identity.home.hasSuffix("/") ? String(identity.home.dropLast()) : identity.home
        if home.count > 1 {
            out = out.replacingOccurrences(of: "file://" + home, with: "~")
            out = replace(in: out, pattern: NSRegularExpression.escapedPattern(for: home) + "(?=/|$|[^A-Za-z0-9._-])", with: "~")
        }
        out = replace(in: out, pattern: "/Users/(?!Shared(?:/|$))[^/\\s\"']+", with: "/Users/" + someone)
        // 2. Email addresses.
        out = replace(in: out, pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", with: email)
        // 3. The computer's names (they often hold the user's name), longest first.
        for name in identity.computerNames.filter({ $0.count >= 2 }).sorted(by: { $0.count > $1.count }) {
            out = replace(in: out, pattern: NSRegularExpression.escapedPattern(for: name), with: computer, caseInsensitive: true)
        }
        // 4. The user's full name, then each part of it, then the short name: whole words only.
        var names = [identity.fullName]
        names += identity.fullName.split(separator: " ").map(String.init).filter { $0.count >= 3 }
        names.append(identity.userName)
        for name in names where name.count >= 2 {
            out = replace(in: out, pattern: "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: name) + "(?![A-Za-z0-9])",
                          with: user, caseInsensitive: true)
        }
        return out
    }

    private static func replace(in text: String, pattern: String, with template: String, caseInsensitive: Bool = false) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: template))
    }
}
