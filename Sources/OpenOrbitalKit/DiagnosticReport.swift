import Foundation
import OpenOrbitalBridge
import OpenOrbitalCore

/// What the diagnostic report says about this Mac and the app. Plain values: the app gathers them
/// (`AppController.diagnosticFacts`), tests make them up. On purpose there is no field for a key press, a serial number, a
/// USB location, or anything of Claude (chat titles, prompts, usage).
public struct DiagnosticFacts: Sendable, Equatable {
    public struct Check: Sendable, Equatable {
        public var status: String
        public var title: String
        public var detail: String
        public init(status: String, title: String, detail: String) { self.status = status; self.title = title; self.detail = detail }
    }

    public var created: Date
    /// "0.9.0 (42)".
    public var appVersion: String
    public var macOS: String
    public var chip: String
    /// The mode chosen in the settings, and what runs now ("own", "official", "stopped").
    public var chosenMode: String
    public var runningMode: String
    public var lastError: String?
    /// "SpaceMouse Enterprise · USB": model and connection only.
    public var devices: [String]
    public var driverInstalled: Bool
    public var driverVersion: String?
    public var helperInstalled: Bool
    public var helperRunning: Bool
    public var helperVersion: String?
    /// "Move SolidCraft's view", the older port's switch and its number, the bridge's state ("off", "waiting", "connected").
    public var bridgeSetting: Bool
    public var oldPort: Bool
    public var port: Int
    public var bridgeState: String
    /// What the bridge's clients call themselves.
    public var bridgeClients: [String]
    public var solidCraftInstalled: Bool
    public var solidCraftRunning: Bool
    public var solidCraftVersion: String?
    public var solidCraftLink: SolidCraftLink
    /// Recipes switched off (their ids).
    public var recipesOff: [String]
    /// Apps with screens on the SpaceMouse Enterprise (bundle ids).
    public var appsWithScreens: [String]
    public var keyLogOn: Bool
    public var checks: [Check]
    /// The last lines of the app's log.
    public var log: [String]

    public init(created: Date, appVersion: String, macOS: String, chip: String, chosenMode: String, runningMode: String, lastError: String? = nil,
                devices: [String] = [], driverInstalled: Bool = false, driverVersion: String? = nil, helperInstalled: Bool = false,
                helperRunning: Bool = false, helperVersion: String? = nil, bridgeSetting: Bool = true, oldPort: Bool = true, port: Int = 8765,
                bridgeState: String = "off", bridgeClients: [String] = [], solidCraftInstalled: Bool = false, solidCraftRunning: Bool = false,
                solidCraftVersion: String? = nil, solidCraftLink: SolidCraftLink = .notNeeded, recipesOff: [String] = [],
                appsWithScreens: [String] = [], keyLogOn: Bool = false, checks: [Check] = [], log: [String] = []) {
        self.created = created; self.appVersion = appVersion; self.macOS = macOS; self.chip = chip; self.chosenMode = chosenMode
        self.runningMode = runningMode; self.lastError = lastError; self.devices = devices; self.driverInstalled = driverInstalled
        self.driverVersion = driverVersion; self.helperInstalled = helperInstalled; self.helperRunning = helperRunning
        self.helperVersion = helperVersion; self.bridgeSetting = bridgeSetting; self.oldPort = oldPort; self.port = port
        self.bridgeState = bridgeState; self.bridgeClients = bridgeClients; self.solidCraftInstalled = solidCraftInstalled
        self.solidCraftRunning = solidCraftRunning; self.solidCraftVersion = solidCraftVersion; self.solidCraftLink = solidCraftLink
        self.recipesOff = recipesOff; self.appsWithScreens = appsWithScreens; self.keyLogOn = keyLogOn; self.checks = checks; self.log = log
    }

    // MARK: Read from this Mac (no device is opened, no other app is asked)

    /// "0.9.0 (42)" from the app's bundle.
    public static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    /// "26.1 (Build 25B78)".
    public static var macOSVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString.replacingOccurrences(of: "Version ", with: "")
    }

    /// "Apple M2 Pro (arm64)".
    public static var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        let brand = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return (brand.isEmpty ? "unknown chip" : brand) + " (\(arch))"
    }

    /// "SpaceMouse Enterprise · USB" for each connected device (settings key → transport), sorted. Names come from the
    /// recipes; nothing else of the device.
    public static func deviceLines(_ transports: [String: String]) -> [String] {
        transports.map { key, transport in
            let name = DeviceKind(settingsKey: key).displayName
            return transport.isEmpty ? name : name + " · " + transport
        }.sorted()
    }

    /// The bridge's state for the log: "client connected (names)", "no client (waiting for SolidCraft)" or "off".
    public static func bridgeLine(state: String, clients: [String]) -> String {
        switch state {
        case "connected": "client connected" + (clients.isEmpty ? "" : " (" + clients.joined(separator: ", ") + ")")
        case "waiting": "no client (waiting for SolidCraft)"
        default: "off"
        }
    }

    /// A bundle's short version ("10.9.3"), nil when it is not there.
    public static func bundleVersion(at path: String) -> String? {
        Bundle(path: path)?.infoDictionary?["CFBundleShortVersionString"] as? String
    }
}

/// The diagnostic report: one plain-text file the user reads before saving (Help › Save Diagnostic Report…). It is in
/// English on purpose: it goes to whoever helps, and its words must not change with the app's language. The app never
/// sends it anywhere.
public enum DiagnosticReport {
    /// How many lines of the log go in.
    public static let logLines = 300

    /// The report's text, redacted (`DiagnosticRedaction`) as a whole once more.
    public static func text(_ facts: DiagnosticFacts, identity: DiagnosticRedaction.Identity = .current, timeZone: TimeZone = .current) -> String {
        DiagnosticRedaction.redact(render(facts, timeZone: timeZone), identity: identity)
    }

    /// The report before redaction.
    static func render(_ f: DiagnosticFacts, timeZone: TimeZone = .current) -> String {
        func yes(_ value: Bool) -> String { value ? "yes" : "no" }
        func version(_ value: String?) -> String { value.map { " (version " + $0 + ")" } ?? "" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate, .withSpaceBetweenDateAndTime]
        formatter.timeZone = timeZone
        var lines: [String] = [
            "Open Orbital diagnostic report",
            "Made " + formatter.string(from: f.created),
            "This file stays on your Mac until you send it yourself.",
            "It holds no key presses, no serial numbers and nothing of Claude. Your home folder is written as ~.",
            "",
            "== App ==",
            "Open Orbital: " + f.appVersion,
            "macOS: " + f.macOS,
            "Chip: " + f.chip,
            "Mode chosen: " + f.chosenMode,
            "Mode running: " + f.runningMode,
            "Last problem: " + (f.lastError ?? "none"),
            "Key log: " + (f.keyLogOn ? "on" : "off"),
            "",
            "== Devices ==",
        ]
        lines += f.devices.isEmpty ? ["none found"] : f.devices
        lines += [
            "",
            "== 3DxWare ==",
            "Driver (Navlib framework) installed: " + yes(f.driverInstalled) + version(f.driverVersion),
            "3DconnexionHelper installed: " + yes(f.helperInstalled) + version(f.helperVersion),
            "3DconnexionHelper running: " + yes(f.helperRunning),
            "",
            "== SolidCraft navigation ==",
            "Move SolidCraft's view: " + (f.bridgeSetting ? "on" : "off"),
            "Port " + String(f.port) + " for older versions: " + (f.oldPort ? "on" : "off"),
            "Bridge: " + f.bridgeState,
            "Clients: " + (f.bridgeClients.isEmpty ? "none" : f.bridgeClients.joined(separator: ", ")),
            "SolidCraft installed: " + yes(f.solidCraftInstalled) + version(f.solidCraftVersion),
            "SolidCraft open: " + yes(f.solidCraftRunning),
            "SolidCraft connected: " + yes(f.solidCraftLink == .connected) + " (" + f.solidCraftLink.rawValue + ")",
            "",
            "== Apps with screens ==",
        ]
        lines += f.appsWithScreens.isEmpty ? ["none"] : f.appsWithScreens
        lines += ["", "== Recipes switched off =="]
        lines += f.recipesOff.isEmpty ? ["none"] : f.recipesOff
        lines += ["", "== Setup checks =="]
        lines += f.checks.map { "[" + $0.status + "] " + $0.title + ": " + $0.detail }
        lines += ["", "== Log (last \(f.log.count) lines) =="]
        lines += f.log.isEmpty ? ["(empty)"] : f.log
        return lines.joined(separator: "\n") + "\n"
    }

    /// The answer to an assistant's `get_diagnostics` (docs/history/DESIGN-mcp.md): the same redacted report, one line each as
    /// `{"untrusted": …}` (log lines and names in it can come from recipes and other apps), and a few facts in the app's
    /// own words.
    public static func mcpAnswer(_ facts: DiagnosticFacts, identity: DiagnosticRedaction.Identity = .current, timeZone: TimeZone = .current) -> JSONValue {
        let lines = text(facts, identity: identity, timeZone: timeZone).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        return [
            "report": .array(lines.map { UntrustedText.wrap(String($0), limit: UntrustedText.reportLineLimit) }),
            "logLines": .int(facts.log.count),
            "logFile": "~/Library/Logs/OpenOrbital/OpenOrbital.log",
            "runningMode": .string(["own", "official"].contains(facts.runningMode) ? facts.runningMode : "stopped"),
            "solidCraftLink": .string(facts.solidCraftLink.rawValue),
        ]
    }

    /// The file name the save panel proposes: "Open Orbital report 2026-12-21.txt".
    public static func fileName(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "Open Orbital report " + formatter.string(from: date) + ".txt"
    }
}

extension DiagnosticFacts {
    /// A made-up Mac for tests and pictures: own screen mode, SolidCraft open but not connected (the first outside report).
    /// Its log names the made-up user's home folder and computer, so the redaction shows.
    public static let sample = DiagnosticFacts(
        created: Date(timeIntervalSince1970: 1_797_843_600),   // 2026-12-21 09:00 UTC
        appVersion: "0.9.0 (90)", macOS: "26.1 (Build 25B78)", chip: "Apple M2 Pro (arm64)",
        chosenMode: "own", runningMode: "own", lastError: nil,
        devices: ["SpaceMouse Enterprise · USB"],
        driverInstalled: true, driverVersion: "1.3.2", helperInstalled: true, helperRunning: false, helperVersion: "10.9.3",
        bridgeSetting: true, oldPort: true, port: 8765, bridgeState: "waiting", bridgeClients: [],
        solidCraftInstalled: true, solidCraftRunning: true, solidCraftVersion: "0.71.0", solidCraftLink: .notConnected,
        recipesOff: [], appsWithScreens: ["com.anthropic.claudefordesktop", "com.apple.Music", "io.tangencylabs.solidcraft"],
        keyLogOn: false,
        checks: [
            Check(status: "ok", title: "3DxWare driver", detail: "Installed."),
            Check(status: "ok", title: "SpaceMouse Enterprise", detail: "Connected."),
            Check(status: "ok", title: "Accessibility permission", detail: "Allowed. Keys can press shortcuts in Claude."),
            Check(status: "todo", title: "SolidCraft navigation", detail: "SolidCraft is open but not connected, so the cap does not move its view. In SolidCraft, turn on Navigate with a device app on this computer (Preferences › 3D mouse › Advanced)."),
        ],
        log: [
            "2026-12-21 08:58:01.204 [app] Open Orbital 0.9.0 (90) started on macOS 26.1 (Build 25B78), Apple M2 Pro (arm64)",
            "2026-12-21 08:58:01.913 [device] connected: SpaceMouse Enterprise · USB",
            "2026-12-21 08:58:02.020 [mode] switching to own (was stopped)",
            "2026-12-21 08:58:02.650 [helper] 3DconnexionHelper quit (own screen mode takes the device)",
            "2026-12-21 08:58:03.101 [bridge] navigation bridge: listening on 127.0.0.1:8765",
            "2026-12-21 08:58:03.102 [bridge] no client (waiting for SolidCraft)",
            "2026-12-21 08:58:03.180 [mode] own mode runs",
            "2026-12-21 08:59:12.400 [app] SolidCraft is open",
            "2026-12-21 08:59:40.002 [error] recipe folder /Users/alex/Library/Application Support/OpenOrbital/Recipes on Alexs-MacBook-Pro.local: alex@example.com",
        ])

    /// The made-up user of `sample`.
    public static let sampleIdentity = DiagnosticRedaction.Identity(home: "/Users/alex", userName: "alex", fullName: "Alex Example",
                                                                   computerNames: ["Alex’s MacBook Pro", "Alexs-MacBook-Pro", "Alexs-MacBook-Pro.local"])
}
