import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// The menu-bar menu's model (`StatusMenu`): what it lists for the recipes, the mode and own mode's state, and that its
/// screen and lock items go through the keys' own paths.
@MainActor
struct StatusMenuTests {
    static let enterprise = "spaceMouseEnterprise", cadMouse = "cadMouseProWireless", wireless = "spaceMouseWireless"
    static let allConnected = [enterprise: "USB", cadMouse: "Bluetooth Low Energy"]

    func input(_ mode: ModeController.State = .running(.own), registry: RecipeRegistry = Recipes.registry(),
               connected: [String: String] = allConnected, batteries: [String: Int] = [cadMouse: 82],
               controller: StandaloneController? = nil, plan: String? = nil, settings: AppSettings = AppSettings(defaults: Recipes.defaults()),
               error: String? = nil) -> StatusMenu.Input {
        StatusMenu.Input(mode: mode, lastError: error, connected: connected, batteries: batteries,
                         screens: controller?.screenChoices ?? [], shownLayer: controller?.shownLayer, lock: controller?.lockChoice,
                         plan: plan, startAtLogin: true, settings: settings, registry: registry)
    }

    func controller(_ registry: RecipeRegistry = Recipes.registry()) -> StandaloneController {
        let c = RecipeSwitchControllerTests().make(registry)
        c.start()
        return c
    }

    func item(_ sections: [[MenuItem]], _ title: String) -> MenuItem? {
        func find(_ items: [MenuItem]) -> MenuItem? {
            for item in items {
                if item.title == title { return item }
                if let found = find(item.children) { return found }
            }
            return nil
        }
        return find(sections.flatMap { $0 })
    }

    /// A top-level item (the same title can be in a submenu: "Settings…", a screen named as its app).
    func top(_ sections: [[MenuItem]], _ title: String) -> MenuItem? { sections.flatMap { $0 }.first { $0.title == title } }

    func titles(_ sections: [[MenuItem]]) -> [String] { sections.flatMap { $0 }.flatMap(\.allTitles) }

    /// Each section as its top-level titles (a text picture of the menu).
    func picture(_ sections: [[MenuItem]]) -> [[String]] { sections.map { $0.map(\.title) } }

    @Test func everyRecipeOnInOwnMode() {
        let c = controller()
        c.frontmostChanged(bundleID: "com.apple.Safari", pid: 9, name: "Safari")
        let menu = StatusMenu.build(input(controller: c))
        #expect(picture(menu) == [["SpaceMouse Enterprise · Own screen"], ["Screen", "Lock to Safari"], ["Mode"],
                                  ["SpaceMouse Enterprise", "CadMouse Pro Wireless", "Claude"],
                                  ["Add Recipe…"],
                                  ["Settings…", "Setup Guide…", "Help", "Start at Login", "About Open Orbital"], ["Quit Open Orbital"]])
        // Help: the diagnostic report and the log.
        #expect(item(menu, "Help")!.children.map(\.title) == ["Save Diagnostic Report…", "Show Log in Finder"])
        #expect(item(menu, "Help")!.children.map(\.action) == [.saveDiagnosticReport, .showLog])
        // Screen: follows the apps, then each V key's screen with its key; at the start the screen follows the apps.
        let screen = item(menu, "Screen")!.children
        #expect(screen.map(\.title) == ["Follows the Apps", "Claude", "Music"])
        #expect(screen.map(\.trailing) == [nil, "V1", "V2"])
        #expect(screen.map(\.checked) == [true, false, false])
        #expect(screen.map(\.action) == [.followApps, .showScreen(key: "V1"), .showScreen(key: "V2")])
        // Mode.
        #expect(item(menu, "Mode")!.children.map(\.title) == ["Own Screen", "3DxWare"])
        #expect(item(menu, "Own Screen")!.checked && !item(menu, "3DxWare")!.checked)
        // Devices: transport or battery at the right, their switches and Settings….
        let spaceMouse = item(menu, "SpaceMouse Enterprise")!, mouse = item(menu, "CadMouse Pro Wireless")!
        #expect(spaceMouse.trailing == "USB" && mouse.trailing == "82 %")
        #expect(spaceMouse.children.map(\.title) == ["Reverse Scroll Direction", "Settings…"])
        #expect(spaceMouse.children.last?.action == .openDeviceSettings(Self.enterprise))
        #expect(mouse.children.map(\.title) == ["Smooth Scrolling", "Settings…"])
        #expect(mouse.children.last?.action == .openDeviceSettings(Self.cadMouse))
        // Claude's switches; Music and SolidCraft have none, so no line.
        #expect(top(menu, "Claude")!.children.map(\.title) == ["Chats on the Keys", "Usage: 5-Hour Limit", "Usage: Weekly Limit", "Pulse the Ring"])
        #expect(!picture(menu)[3].contains("Music") && !picture(menu)[3].contains("SolidCraft"))
        // Keys and window items.
        #expect(top(menu, "Settings…")?.key == "," && top(menu, "Settings…")?.action == .openSettings && item(menu, "Quit Open Orbital")?.key == "q")
        #expect(item(menu, "Start at Login")!.checked)
        c.stop()
    }

    @Test func theSwitchesShowAndChangeTheSettings() {
        let settings = AppSettings(defaults: Recipes.defaults())
        settings.showSessions = true; settings.ledAttention = false; settings.scrollInverted = true; settings.usageWindow = .weekly
        var cad = settings.cadMouse; cad.smoothScrolling = false; settings.cadMouse = cad
        let menu = StatusMenu.build(input(settings: settings))
        #expect(item(menu, "Chats on the Keys")!.checked && item(menu, "Chats on the Keys")!.action == .setShowSessions(false))
        #expect(!item(menu, "Pulse the Ring")!.checked && item(menu, "Pulse the Ring")!.action == .setLEDAttention(true))
        #expect(item(menu, "Reverse Scroll Direction")!.checked && item(menu, "Reverse Scroll Direction")!.action == .setScrollInverted(false))
        #expect(!item(menu, "Smooth Scrolling")!.checked && item(menu, "Smooth Scrolling")!.action == .setCadMouseSmoothScrolling(true))
        let five = item(menu, "Usage: 5-Hour Limit")!, weekly = item(menu, "Usage: Weekly Limit")!
        #expect(!five.checked && weekly.checked && five.enabled && weekly.enabled)
        #expect(five.action == .setUsageWindow(.fiveHour) && weekly.action == .setUsageWindow(.weekly))
    }

    @Test func anUltraPlanHasNoFiveHourLimit() {
        let settings = AppSettings(defaults: Recipes.defaults())
        settings.usageWindow = .fiveHour
        let menu = StatusMenu.build(input(plan: "Ultra", settings: settings))
        let five = item(menu, "Usage: 5-Hour Limit")!, weekly = item(menu, "Usage: Weekly Limit")!
        #expect(!five.enabled && !five.checked && weekly.checked && weekly.enabled)
        // Another plan: both are there.
        let pro = StatusMenu.build(input(plan: "Pro", settings: settings))
        #expect(item(pro, "Usage: 5-Hour Limit")!.enabled && item(pro, "Usage: 5-Hour Limit")!.checked)
    }

    @Test func eachAppRecipeOffTakesItsLineAndSwitches() {
        let claudeOff = StatusMenu.build(input(registry: Recipes.registry(off: ["openorbital.claude"])))
        #expect(top(claudeOff, "Claude") == nil && item(claudeOff, "Chats on the Keys") == nil && item(claudeOff, "Pulse the Ring") == nil)
        for id in ["openorbital.music", "openorbital.solidcraft"] {
            let menu = StatusMenu.build(input(registry: Recipes.registry(off: [id])))
            #expect(top(menu, "Claude") != nil, "\(id)")
            #expect(!titles(menu).contains("Music") && !titles(menu).contains("SolidCraft"), "\(id)")
        }
    }

    @Test func theCadMouseLineNeedsItsRecipeAndTheMouse() {
        let off = StatusMenu.build(input(registry: Recipes.registry(off: ["openorbital.cadmouse-pro-wireless"])))
        #expect(item(off, "CadMouse Pro Wireless") == nil && item(off, "Smooth Scrolling") == nil)
        let away = StatusMenu.build(input(connected: [Self.enterprise: "USB"]))
        #expect(item(away, "CadMouse Pro Wireless") == nil && item(away, "Smooth Scrolling") == nil)
        // Over Bluetooth with no battery read yet: the transport.
        let noBattery = StatusMenu.build(input(batteries: [:]))
        #expect(item(noBattery, "CadMouse Pro Wireless")?.trailing == "Bluetooth")
        // The SpaceMouse Wireless has no switch, only Settings….
        let wireless = StatusMenu.build(input(connected: [Self.wireless: "USB"], batteries: [Self.wireless: 40]))
        #expect(item(wireless, "SpaceMouse Wireless")?.children.map(\.title) == ["Settings…"])
        #expect(item(wireless, "SpaceMouse Wireless")?.trailing == "40 %")
    }

    @Test func threeDxWareModeHasNoScreenAndNoLock() {
        let c = controller()
        c.frontmostChanged(bundleID: "com.apple.Safari", pid: 9, name: "Safari")
        // The app passes no screens and no lock outside own mode; even if it did, the menu leaves them out.
        let menu = StatusMenu.build(input(.running(.official), controller: c))
        #expect(item(menu, "Screen") == nil && item(menu, "Lock to Safari") == nil)
        #expect(menu[0].map(\.title) == ["SpaceMouse Enterprise · 3DxWare"])
        #expect(item(menu, "3DxWare")!.checked && !item(menu, "Own Screen")!.checked)
        #expect(item(menu, "Reverse Scroll Direction") != nil && top(menu, "Claude") != nil)
        c.stop()
    }

    @Test func stoppedNoDeviceAndAnError() {
        let stopped = StatusMenu.build(input(.stopped, error: "3DconnexionHelper is not running"))
        #expect(stopped[0].map(\.title) == ["Stopped", "⚠︎ 3DconnexionHelper is not running"])
        #expect(stopped[0].allSatisfy { !$0.enabled })
        #expect(!item(stopped, "Own Screen")!.checked && !item(stopped, "3DxWare")!.checked)
        let none = StatusMenu.build(input(.running(.official), connected: [:]))
        #expect(none[0].map(\.title) == ["No device connected"])
        #expect(item(none, "SpaceMouse Enterprise") == nil && item(none, "CadMouse Pro Wireless") == nil)
        // Only a CadMouse: it names the status line.
        let mouse = StatusMenu.build(input(.running(.official), connected: [Self.cadMouse: "Bluetooth"]))
        #expect(mouse[0].map(\.title) == ["CadMouse Pro Wireless · 3DxWare"])
        // The Enterprise's recipe off: own mode can't be chosen.
        let enterpriseOff = StatusMenu.build(input(.running(.official), registry: Recipes.registry(off: ["openorbital.spacemouse-enterprise"])))
        #expect(!item(enterpriseOff, "Own Screen")!.enabled && item(enterpriseOff, "SpaceMouse Enterprise") == nil)
    }

    @Test func theScreenFollowsTheAppsOrAReassignedKey() {
        let c = controller()
        #expect(item(StatusMenu.build(input(controller: c)), "Screen")!.children.map(\.checked) == [true, false, false])
        c.chooseScreen(key: "V1")
        // Follows the Apps does what pressing V1 on the shown Claude screen does.
        let menu = StatusMenu.build(input(controller: c))
        #expect(item(menu, "Screen")!.children.map(\.checked) == [false, true, false])
        c.followApps()
        #expect(c.shownLayer == nil && c.screenState.note == "Screen follows the apps")
        let following = StatusMenu.build(input(controller: c))
        #expect(item(following, "Screen")!.children.map(\.checked) == [true, false, false])
        c.followApps()                                                  // already following: nothing changes
        #expect(c.shownLayer == nil)
        // Choosing the Claude screen is pressing V1.
        c.chooseScreen(key: "V1")
        #expect(c.shownLayer == "claude")
        c.chooseScreen(key: "V1")                                       // chosen again: stays (a menu choice does not toggle)
        #expect(c.shownLayer == "claude")
        // V3 reassigned to Claude, V1 set to Nothing: the menu lists the screen under V3 only.
        var keys = ScreenKeys(); keys.set("V3", to: "claude"); keys.set("V1", to: "")
        c.screenKeys = keys
        let reassigned = StatusMenu.build(input(controller: c))
        let screen = item(reassigned, "Screen")!.children
        #expect(screen.map(\.title) == ["Follows the Apps", "Music", "Claude"])
        #expect(screen.map(\.trailing) == [nil, "V2", "V3"])
        #expect(screen.last?.action == .showScreen(key: "V3"))
        c.followApps()
        c.chooseScreen(key: "V3")
        #expect(c.shownLayer == "claude")
        c.chooseScreen(key: "V1")                                       // V1 shows nothing: no change
        #expect(c.shownLayer == "claude")
        c.stop()
    }

    @Test func noScreenAtAllHidesTheScreenSubmenu() {
        let registry = Recipes.registry(off: ["openorbital.claude", "openorbital.music"])
        let c = controller(registry)
        let menu = StatusMenu.build(input(registry: registry, controller: c))
        #expect(item(menu, "Screen") == nil && c.screenChoices.isEmpty)
        c.stop()
    }

    @Test func lockAndUnlockGoThroughTheLockKeysPath() {
        let c = controller()
        // Nothing in front: shown, but can't be chosen.
        #expect(c.lockChoice == .nothing)
        #expect(item(StatusMenu.build(input(controller: c)), "Lock to App in Front")?.enabled == false)
        c.frontmostChanged(bundleID: "com.apple.Safari", pid: 9, name: "Safari")
        #expect(item(StatusMenu.build(input(controller: c)), "Lock to Safari")?.action == .toggleLock)
        #expect(c.toggleLock())                                         // what the menu's action calls (through the app)
        #expect(c.lockChoice == .unlock(app: "Safari"))
        c.frontmostChanged(bundleID: "com.apple.mail", pid: 10, name: "Mail")   // locked: the lock stays on Safari
        #expect(item(StatusMenu.build(input(controller: c)), "Unlock from Safari")?.action == .toggleLock)
        c.toggleLock()
        #expect(c.lockChoice == .lock(app: "Mail"))
        // Open Orbital itself in front (its settings window): nothing to lock into.
        c.frontmostChanged(bundleID: "com.kdrtt.openorbital", pid: 11, name: "Open Orbital")
        #expect(c.lockChoice == .nothing)
        c.stop()
    }

    @Test func withSolidCraftsCapTheLockIsTheRotationLock() {
        let spy = StandaloneControllerTests.Spy()
        let c = StandaloneControllerTests().make(spy: spy, device: FakeDevice())
        let bridge = FakeBridge()
        c.solidCraft?.navBridge = bridge
        c.frontmostChanged(bundleID: ModuleCatalog.solidCraftApp, pid: 7, name: "SolidCraft")
        #expect(c.lockChoice == .module(title: "Lock Rotation"))
        #expect(item(StatusMenu.build(input(controller: c)), "Lock Rotation")?.action == .toggleLock)
        #expect(c.toggleLock() && c.rotationLocked)
        #expect(c.lockChoice == .module(title: "Unlock Rotation"))
        // No client and no rotation lock: the Lock key locks into SolidCraft, as the key does.
        c.toggleLock()
        bridge.hasClient = false
        #expect(c.lockChoice == .lock(app: "SolidCraft"))
        // Another app in front with a remembered rotation lock: the key locks into that app.
        bridge.hasClient = true
        c.toggleLock()
        #expect(c.rotationLocked)
        c.frontmostChanged(bundleID: "com.apple.Safari", pid: 9, name: "Safari")
        #expect(c.lockChoice == .lock(app: "Safari"))
    }

    @Test func noAppIsNamedWhenEveryAppRecipeIsOff() {
        let registry = Recipes.registry(off: ["openorbital.claude", "openorbital.music", "openorbital.solidcraft"])
        let c = controller(registry)
        for mode in [ModeController.State.running(.own), .running(.official), .stopped] {
            let all = titles(StatusMenu.build(input(mode, registry: registry, controller: c, error: nil)))
            for name in ["Claude", "Music", "SolidCraft"] {
                #expect(!all.contains { $0.contains(name) }, "\(name) in \(mode)")
            }
        }
        c.stop()
    }
}
