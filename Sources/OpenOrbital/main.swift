import AppKit
import ServiceManagement
import OpenOrbitalKit
import OpenOrbitalCore

// Command-line helpers: they change nothing on the device and never start the app.
//   OpenOrbital --version | --hooks-status | --install-hooks | --remove-hooks | --install-statusline
//   OpenOrbital --login-status | --login-on | --login-off
//   OpenOrbital --bridge-sim [port] [axis=value:seconds | rest:seconds | view=name …]   (developer: simulated cap)
//   OpenOrbital --snapshot-settings FILE.png cadMouse|enterprise TAB [KEY] [own|official]   (developer: a screen as a picture)
//   OpenOrbital --snapshot-screen DIR   (developer: the device's screen in made-up states as pictures; opens no device)
//   OpenOrbital --snapshot-review DIR   (developer: every review-sheet state as pictures, light and dark)
//   OpenOrbital --snapshot-add-device DIR   (developer: every step and state of "Add a Device…" with a fake device, light and dark)
//   OpenOrbital --snapshot-stream DIR   (developer: the question about a program that wants the cap, light and dark)
//   OpenOrbital --snapshot-diagnostics DIR   (developer: setup guide with SolidCraft not connected, the report window, Troubleshooting)
//   OpenOrbital --validate-recipe FILE…   (contributors: checks recipe files with the app's own validator; reads only those files; exit 0 ok, 1 refused, 2 usage or unreadable)
//   OpenOrbital --device-probe [seconds] [--hid]   (developer: which device sends which pointer event; listen-only)
//   OpenOrbital --print-stored-keys   (developer: the stored settings keys, their types and backup groups, from StoredKeys)
//   OpenOrbital --set-context BUNDLE ID[,ID…] | -   (developer: tells the running app, started with CSM_DEBUG=1, an app's mode)
if let option = CommandLine.arguments.dropFirst().first, option.hasPrefix("--") {
    switch option {
    case "--version":
        let info = Bundle.main.infoDictionary
        print("OpenOrbital \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
        print("navlib: \(NavlibKind.name)")
    case "--hooks-status":
        print("Claude Code hooks installed: \(HookInstaller.isInstalled())")
    case "--install-hooks":
        print("install hooks:", HookInstaller.install())
    case "--remove-hooks":
        print("remove hooks:", HookInstaller.uninstall())
    case "--device-probe":
        let seconds = CommandLine.arguments.dropFirst(2).first.flatMap(Double.init) ?? 60
        MainActor.assumeIsolated { DeviceProbeCommand.run(seconds: seconds) }
    case "--validate-recipe":
        let report = RecipeCheck.run(paths: Array(CommandLine.arguments.dropFirst(2))) { RecipeCheck.readRegularFile($0) }
        for line in report.lines { print(line) }
        exit(report.status)
    case "--print-stored-keys":
        for line in StoredKeys.printedTable() { print(line) }
    case "--set-context":
        switch ContextCommand.parse(Array(CommandLine.arguments.dropFirst(2))) {
        case .failure(let failure):
            print(failure.description)
            exit(2)
        case .success(let request):
            let me = ProcessInfo.processInfo.processIdentifier
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.kdrtt.openorbital").contains { $0.processIdentifier != me }
            ContextCommand.post(app: request.app, ids: request.ids)
            print(request.ids.isEmpty ? "asked to clear the context of \(request.app)"
                                      : "asked to set the context of \(request.app) to \(request.ids.joined(separator: ", "))")
            print(running ? "the running app applies it in own screen mode if it was started with CSM_DEBUG=1 (its log says so)"
                          : "Open Orbital does not seem to run: nothing will change")
        }
    case "--bridge-sim":
        MainActor.assumeIsolated { BridgeSimulatorCommand.run(arguments: Array(CommandLine.arguments.dropFirst(2)), settings: AppSettings(defaults: UserDefaults(suiteName: "com.kdrtt.openorbital") ?? .standard)) }
    case "--snapshot-settings":
        MainActor.assumeIsolated { SettingsSnapshotCommand.run(arguments: Array(CommandLine.arguments.dropFirst(2))) }
    case "--snapshot-screen":
        MainActor.assumeIsolated { ScreenSnapshotCommand.run(arguments: Array(CommandLine.arguments.dropFirst(2))) }
    case "--snapshot-review":
        MainActor.assumeIsolated { ReviewSnapshotCommand.run(arguments: Array(CommandLine.arguments.dropFirst(2))) }
    case "--snapshot-add-device":
        MainActor.assumeIsolated { AddDeviceSnapshotCommand.run(arguments: Array(CommandLine.arguments.dropFirst(2))) }
    case "--snapshot-diagnostics":
        MainActor.assumeIsolated { DiagnosticsSnapshotCommand.run(arguments: Array(CommandLine.arguments.dropFirst(2))) }
    case "--snapshot-stream":
        MainActor.assumeIsolated { StreamSnapshotCommand.run(arguments: Array(CommandLine.arguments.dropFirst(2))) }
    case "--install-statusline":
        print("install status line:", StatusLineInstaller.install())
    case "--login-status", "--login-on", "--login-off":
        let service = SMAppService.mainApp
        do {
            if option == "--login-on" { try service.register() }
            if option == "--login-off" { try service.unregister() }
        } catch { print("error: \(error.localizedDescription)") }
        print("login item status: \(service.status.rawValue) (0 not registered, 1 on, 2 needs approval, 3 not found)")
    default:
        print("unknown option \(option)")
        exit(2)
    }
    exit(0)
}

// One app for both ways of driving the SpaceMouse (see ModeController): a menu-bar item, no Dock icon.
MainActor.assumeIsolated {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let controller = AppController()
    application.delegate = controller
    // Ctrl-C, `kill`, a closed terminal (SIGHUP) and Ctrl-\ (SIGQUIT) quit the app the normal way, so the device is
    // handed back first. What no handler can catch (SIGKILL, Force Quit, a crash) is covered by the hand-back guard.
    for sig in [SIGINT, SIGTERM, SIGHUP, SIGQUIT] {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { controller.quitGracefully() } }
        source.resume()
        controller.signalSources.append(source)
    }
    application.run()
}
