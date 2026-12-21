import Foundation

/// The texts an added language file never changes (security review of stage C, finding 1): the words the user reads while
/// approving something or being warned. The review sheet promises that every sentence on it is the app's; a stranger's
/// core language file could otherwise reword a warning or swap "Add Recipe" and "Cancel" on the sheet of the next file.
/// `Strings.install` leaves these keys out of every table that did not come with the app, so no place that shows one can
/// forget: they come from a language shipped in the app, else the English.
///
/// A translator may still write them in a file; they show once the file ships with the app, and in the pictures of
/// `--snapshot-review` (docs/recipes/language.md, "What shows when").
public enum GuardedTexts {
    /// Key areas, each ending in a dot.
    static let areas: [String] = [
        // The review sheet, the import sheet, the backups and their undo, arrivals, and the assistant's proposals (same sheet).
        "review.", "import.", "backup.", "backups.", "restore.", "export.", "arrival.", "shortcut.key.", "action.media.", "action.system.",
        // Every shared button and state word.
        "common.",
        // The General page where recipes wait, are refused, switched and removed, and the AI assistant's switch.
        "general.recipes.", "general.remove.", "general.problem.", "general.trash.", "general.saveCopy.", "general.backup.", "general.ai.",
        "settings.general.assistants.",
        // The diagnostic report's window: what it holds and the promise that the app never sends it.
        "report.",
        // Why something was refused or went wrong, and the names of an app's modes (the sheet's question names them).
        "error.", "recipe.",
        // Permissions and changes to other apps' settings the setup guide asks for.
        "setup.", "menu.settings.", "menu.recipes.", "menu.proposals.",
        // The confirmations and refusals in the settings.
        "settings.newer.", "settings.configure.", "settings.apps.remove.", "settings.apps.reset.", "settings.actionPicker.link.",
        "settings.store.", "settings.field.", "action.layouts.", "action.builtBlock.",
        // "Add a Device…": what it promises before it listens, its warnings, and the reasons a device is refused.
        "settings.addDevice.",
        // What the device says when a key did not do its work, is locked, or the Mac is.
        "device.claude.note.", "device.controller.note.", "device.solidcraft.note.", "device.solidcraft.notConnected.", "device.stream.note.", "device.lock.",
        // The menu's lock, mode and state: which driver has the device, and what went wrong.
        "menu.lock.", "menu.mode.", "menu.status.", "general.startAtLogin.",
        // The motion stream's question about a program, and the list of the programs allowed.
        "menu.stream.", "settings.general.stream.",
        // An AI assistant's requests: to watch a device, to read an app's menus. The question, its warnings and its buttons.
        "assistant.",
        // The axis table an app that receives the cap has: its reset button.
        "settings.device.stream.",
    ]

    /// Single keys in areas an added file may otherwise word.
    static let keys: Set<String> = [
        // The warning banners of the device pages, and what is said about access, the driver and who runs the device.
        "settings.device.shared.notRunning", "settings.device.cadMouse.smartBanner", "settings.device.cadMouse.reservedBanner",
        "settings.device.shared.grantAccess", "settings.device.shared.turnOff", "settings.device.shared.launch",
        "settings.device.shared.modeOfficial", "settings.device.shared.modeOwn", "settings.device.shared.recipeSwitch",
        "settings.device.shared.recipeOffNote", "settings.device.shared.noRecipe", "settings.device.shared.whoOpenOrbital",
        "settings.device.shared.whoThreeDx",
        "settings.device.cadMouse.smartOpen", "settings.device.cadMouse.extraReserved", "settings.device.cadMouse.reservedReason",
        "settings.device.enterprise.accessibility", "settings.device.enterprise.accessibilityGranted", "settings.device.enterprise.accessibilityRequired",
        "settings.device.enterprise.useOwn", "settings.device.enterprise.mode", "settings.device.enterprise.modeOfficial",
        "settings.device.enterprise.modeOwn", "settings.device.enterprise.displayNoteOwn", "settings.device.enterprise.displayNoteOfficial",
        "settings.device.enterprise.officialBanner", "settings.device.enterprise.driver", "settings.device.enterprise.driverInstalled",
        "settings.device.enterprise.driverMissing", "settings.device.enterprise.statusDriver", "settings.device.enterprise.statusDriverInstalled",
        "settings.device.enterprise.statusDriverMissing", "settings.device.enterprise.profile", "settings.device.enterprise.profileAdded",
        "settings.device.enterprise.profileNotRequired",
        // Which program gets the cap: one that only calls itself SolidCraft is named with care.
        "settings.device.bridge.move", "settings.device.bridge.note", "settings.device.bridge.connected", "settings.device.bridge.connectedAs",
        "settings.device.bridge.connectedNoName", "settings.device.bridge.openNotConnected",
        "settings.device.bridge.notOpen",
        // SolidCraft not connected: the card on its page and the device's tabs.
        "settings.apps.solidcraft.notConnected.title", "settings.apps.solidcraft.notConnected.fix", "settings.apps.solidcraft.openSolidCraft",
        // Buttons that delete, reset, replace or import, and the notes that say what goes.
        "settings.blockLibrary.deleteFromLibrary", "settings.blockLibrary.shareNote", "settings.blockLibrary.openScreen",
        "settings.blockLibrary.noteKey", "settings.blockLibrary.putOnKey", "settings.blockEditor.save",
        "settings.layout.panel.removeBlock", "settings.layout.panel.clearKey", "settings.layout.panel.partOf", "settings.layout.panel.pinnedFooter",
        "settings.layout.doubled.clear", "settings.layout.useBuiltIn", "settings.layout.side.useAny",
        "settings.device.cadMouse.import", "settings.device.cadMouse.reset", "settings.device.cadMouse.restore",
        "settings.device.bridge.restore",
        "settings.specialActions.restore", "settings.specialActions.row.removeHelp", "settings.specialActions.row.removeLabel",
        "settings.specialActions.tipLocked",
        // Actions on the Mac or the device itself, wherever they are offered or drawn.
        "action.special.lockMac", "action.special.sleepDisplay", "action.special.handBack", "action.module.needsRecipe", "action.keyDoes.lock",
        "device.tile.lockMac", "device.tile.sleepDisplay", "device.tile.handBack", "device.tile.unavailable",
        "device.solidcraft.tile.locked", "device.status.locked", "device.status.pressLockAgain",
        // Who made the app, and what this build is.
        "settings.about.notAffiliated", "settings.about.stubBuild", "settings.about.developmentBuild", "settings.about.licenceMissing",
    ]

    /// True for a key only the app's own languages may word.
    public static func contains(_ key: String) -> Bool { keys.contains(key) || areas.contains(where: key.hasPrefix) }
}
