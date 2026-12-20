import Testing
import Foundation
import CoreGraphics
import TDxDirect
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Stage A task A2, step 3: the three built-in device recipes say what the Swift code says. Until stage D the code still
/// reads the devices; these tests keep the two the same.
enum BuiltInDevices {
    static func recipe(_ id: String) -> DeviceRecipe {
        RecipeRegistry.builtInRecipes().recipes.first { $0.id == id }!.device!
    }
    static var enterprise: DeviceRecipe { recipe("openorbital.spacemouse-enterprise") }
    static var cadMouse: DeviceRecipe { recipe("openorbital.cadmouse-pro-wireless") }
    static var wireless: DeviceRecipe { recipe("openorbital.spacemouse-wireless") }
}

struct DeviceRecipeAgreementTests {
    typealias B = BuiltInDevices

    @Test func theBuiltInDeviceRecipesAndTheirFixtureCopiesLoad() throws {
        #expect(B.enterprise.settingsKey == DeviceKind.spaceMouseEnterprise.settingsKey)
        #expect(B.cadMouse.settingsKey == DeviceKind.cadMouseProWireless.settingsKey)
        #expect(B.wireless.settingsKey == DeviceKind.spaceMouseWireless.settingsKey)
        // The copies in Tests/Fixtures/recipes/device-1/ are what format version 1 shipped with: they keep loading.
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes/device-1")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == RecipeValidator.fileExtension }
        #expect(files.count == 3)
        for file in files {
            let recipe = try RecipeValidator.read(try Data(contentsOf: file), source: .builtIn)
            #expect(recipe.device != nil, "\(file.lastPathComponent)")
        }
    }

    /// Stored in users' settings (`device.<settingsKey>.…`, layouts, special actions): never change one. Update on purpose only.
    @Test func deviceIdentifiersNeverChange() {
        #expect([B.enterprise, B.cadMouse, B.wireless].map(\.settingsKey) == ["spaceMouseEnterprise", "cadMouseProWireless", "spaceMouseWireless"])
        #expect([B.enterprise, B.cadMouse, B.wireless].map(\.id)
                == ["openorbital.spacemouse-enterprise", "openorbital.cadmouse-pro-wireless", "openorbital.spacemouse-wireless"])
        #expect(B.enterprise.keys.map(\.id) == [
            "display1", "display2", "display3", "display4", "display5", "display6", "display7", "display8", "display9", "display10",
            "display11", "display12", "esc", "enter", "tab", "shift", "ctrl", "alt", "space", "menu", "delete", "v1", "v2", "v3", "roll",
            "topBottom", "frontBack", "rightLeft", "lock", "iso", "fit"])
        #expect(B.cadMouse.keys.map(\.id) == ["left", "right", "middle", "thumbBack", "thumbForward", "radial"])
        #expect(B.wireless.keys.map(\.id) == ["left", "right"])
    }

    // MARK: SpaceMouse Enterprise

    @Test func enterpriseKeysAgreeWithEnterpriseKeyID() {
        let recipe = B.enterprise
        #expect(recipe.keys.map(\.id) == EnterpriseKeyID.allCases.map(\.rawValue))
        // The labels the code had before they came from the recipe (step 6).
        #expect(recipe.keys.map(\.label) == (1...12).map { "Key \($0)" } + ["Esc", "Enter", "Tab", "Shift", "Ctrl", "Alt", "Space", "Menu",
                                             "Delete", "V1", "V2", "V3", "Roll", "T/B", "F/BK", "R/L", "Lock", "ISO", "Fit"])
        for (key, id) in zip(recipe.keys, EnterpriseKeyID.allCases) {
            #expect(key.label == id.label, "\(id)")
            #expect(key.assignable == id.isAssignable, "\(id)")
            #expect((key.job == .screenKey) == id.isDisplayKey && key.cell == (id.isDisplayKey ? Int(id.rawValue.dropFirst(7)) : nil), "\(id)")
            #expect(key.canHold == id.canStartPair, "\(id)")
            #expect(key.modifier == id.doesNothingAlone, "\(id)")
            let expected: Action = id.defaultShortcut.map { .keystroke($0.description, .frontApp) } ?? .builtIn
            #expect(key.defaultAction == expected, "\(id)")
            if key.job == .key { #expect(key.does == id.builtIn, "\(id)") } else { #expect(key.does == nil, "\(id)") }
        }
        #expect(recipe.keys.filter { $0.job == .showScreen }.map(\.shows) == ["V1", "V2", "V3"])
        #expect(recipe.keys.filter { $0.job == .lock }.map(\.id) == ["lock"])
    }

    @Test func enterpriseInputAgreesWithEnterpriseKey() throws {
        let input = try #require(B.enterprise.input)
        let codes = try #require(input.reports.first { $0.id == 28 }?.code)
        #expect(codes.byte == 1 && codes.release == 0)
        #expect(codes.codes.map(\.code).sorted() == EnterpriseKey.allCodes.sorted())
        for entry in codes.codes { #expect(EnterpriseKey(code: entry.code)?.id.rawValue == entry.key, "\(entry)") }
        let bits = try #require(input.reports.first { $0.id == 3 }?.bits)
        for id in EnterpriseKeyID.allCases {
            let key = EnterpriseKey(code: codes.codes.first { $0.key == id.rawValue }!.code)!
            let bit = bits.first { $0.key == id.rawValue }
            #expect(bit.map { ($0.byte, $0.bit) } ?? (-1, -1) == key.report3Bit ?? (-1, -1), "\(id)")
        }
        // The measured key map (docs/enterprise-keymap.json), matched by code.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/enterprise-keymap.json")
        let map = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let measured = map["keys"] as! [[String: Any]]
        #expect(measured.count == codes.codes.count)
        for item in measured {
            let code = item["code"] as! Int
            let key = try #require(codes.codes.first { $0.code == code }?.key, "code \(code)")
            let bitText = bits.first { $0.key == key }.map { ["\($0.byte).\($0.bit)"] } ?? []
            #expect(bitText == item["bits"] as! [String], "\(key)")
        }
        // Report 1, the cap, as TDxDirect reads it: six little-endian int16 from byte 1 (docs/enterprise-motion.json).
        let motion = try #require(input.reports.first { $0.id == 1 })
        #expect(motion.minLength == 13 && motion.axes.map(\.axis) == CapAxis.allCases)
        #expect(motion.axes.map(\.byte) == [1, 3, 5, 7, 9, 11] && motion.axes.allSatisfy { $0.size == 2 && $0.signed && $0.full == 350 })
        // Through stage D's reader (InputReportReaderTests compares it with today's parsing report by report).
        var reader = try InputReportReader(B.enterprise)
        let report: [UInt8] = [1, 0x5E, 0x01, 0xA2, 0xFE, 0, 0, 1, 0, 0xFF, 0xFF, 0x2C, 0x01]   // 350, -350, 0, 1, -1, 300
        #expect(reader.read(report) == [.axes([.init(.x, 350), .init(.y, -350), .init(.z, 0), .init(.pitch, 1), .init(.roll, -1), .init(.yaw, 300)])])
        #expect(reader.read(Array(report.prefix(12))) == [])
        // Report 3 and 28 through the reader give the same key as `EnterpriseKey`.
        #expect(Set(reader.read([3, 0b0000_0011, 0, 0, 0b0000_0100])) == [.keyDown("menu"), .keyDown("fit"), .keyDown("lock")])
        var byCode = try InputReportReader(B.enterprise)
        #expect(byCode.read([28, 27]) == [.keyDown("lock")] && byCode.read([28, 0]) == [.keyUp("lock")])
    }

    @Test func enterprisePairsAgreeWithTheDefaultSpecialActions() {
        let pairs = Dictionary(uniqueKeysWithValues: B.enterprise.pairs.map { (SpecialPair(text: $0.first + "." + $0.second)!, $0.run) })
        #expect(pairs == SpecialActions.defaultPairs)
        for pair in B.enterprise.pairs { #expect(B.enterprise.key(pair.first)?.canHold == true) }
    }

    @Test func enterpriseScreenAgreesWithScreenLayout() throws {
        let screen = try #require(B.enterprise.has.screen)
        #expect(screen.width == ScreenLayout.width && screen.height == ScreenLayout.height && screen.cellCount == 12)
        for key in 1...12 {
            let rect = try #require(screen.rect(ofCell: key))
            #expect(CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height) == ScreenLayout.cell(forKey: key), "\(key)")
        }
        // Blocks are placed by group and row: the recipe's groups give `DeviceLayouts.keys(forSize:at:)`.
        func keys(_ size: Int, at key: Int) -> [Int]? {
            guard let group = screen.groups.first(where: { $0.rows.joined().contains(key) }) else { return nil }
            if size == 6 { return group.rows.joined().sorted() }
            guard (1...3).contains(size), let row = group.rows.first(where: { $0.contains(key) }) else { return nil }
            let start = min(row.firstIndex(of: key)!, row.count - size)
            return Array(row[start..<start + size])
        }
        for size in 0...7 { for key in 0...13 { #expect(keys(size, at: key) == DeviceLayouts.keys(forSize: size, at: key), "\(size) at \(key)") } }
        // The driver provides exactly this screen and these lights.
        #expect(B.enterprise.knownDriver == DeviceDrivers.enterprise)
        #expect(DeviceDrivers.enterprise.screen! == (640, 150) && B.enterprise.has.lights == DeviceDrivers.enterprise.lights)
    }

    /// Step 5: the drivers open exactly the ids of the core's table, and each recipe's match is one its driver accepts.
    @Test func theDriversOpenTheIdsOfTheDriverTable() {
        #expect(Int(TDxDirectDevice.vendorID) == DeviceDrivers.enterprise.device.vendorID)
        #expect(Int(TDxDirectDevice.productID) == DeviceDrivers.enterprise.device.productID)
        #expect(Int(TDxLEDControl.vendorID) == DeviceDrivers.enterprise.device.vendorID)
        #expect(Int(TDxLEDControl.productID) == DeviceDrivers.enterprise.device.productID)
        #expect(DeviceDrivers.receiver.device == .init(vendorID: 0x256F, productID: 0xC652, usagePage: 0xFF00))
        #expect(DeviceDrivers.cadMouse.device == .init(vendorID: 0x256F, productID: 0xC654) && CadMouseController.vendorPage == 0xFF00)
        for recipe in [B.enterprise, B.cadMouse, B.wireless] {
            #expect(recipe.knownDriver?.accepts.contains { $0.accepts(recipe.match) } == true, "\(recipe.id)")
        }
    }

    // MARK: SpaceMouse Wireless

    @Test func wirelessAgreesWithWirelessReportAndItsButtons() throws {
        let recipe = B.wireless
        let input = try #require(recipe.input)
        #expect(recipe.match == .init(vendorID: 0x256F, productID: 0xC652, usagePage: 0xFF00))
        #expect(recipe.keys.map(\.id) == WirelessButton.allCases.map(\.rawValue))
        #expect(recipe.keys.map(\.label) == ["Left button", "Right button"] && WirelessButton.allCases.map(\.label) == ["Left button", "Right button"])
        for button in WirelessButton.allCases {
            // Users keep `view:<name>`; the recipe names the same SolidCraft command.
            guard case .view(let name) = SpaceMouseWirelessSettings.defaultAction(for: button) else { Issue.record("\(button)"); continue }
            #expect(recipe.key(button.rawValue)?.defaultAction == .command("solidcraft.view." + name))
            #expect(ModuleCatalog.solidCraft?.commands.contains { $0.id == "solidcraft.view." + name } == true)
            let bit = try #require(input.reports.first { $0.id == 3 }?.bits.first { $0.key == button.rawValue })
            #expect(bit.byte == 1 && UInt8(1 << bit.bit) == button.mask)
        }
        // Synthetic reports: the recipe's reader and `WirelessReport` agree.
        let samples: [[UInt8]] = [
            [1, 0x5E, 0x01, 0xA2, 0xFE, 0x10, 0, 0, 0, 0xF0, 0xFF, 0x2C, 0x01], [3, 0], [3, 1], [3, 2], [3, 3], [23, 86], [23, 100], [23, 101],
            [1, 0, 0], [7, 1],
        ]
        var reader = try InputReportReader(recipe), today = TodaysParsing.Wireless()
        for bytes in samples { #expect(reader.read(bytes) == today.read(bytes), "\(bytes)") }
        #expect(recipe.knownDriver == DeviceDrivers.receiver && recipe.has.battery && recipe.has.cap == CapAxis.allCases)
    }

    // MARK: CadMouse Pro Wireless

    @Test func cadMouseAgreesWithCadMouseButton() {
        let recipe = B.cadMouse
        #expect(recipe.input == nil && recipe.has.pointer && recipe.has.wheel && recipe.has.battery)
        #expect(recipe.knownDriver == DeviceDrivers.cadMouse && recipe.match == .init(vendorID: 0x256F, productID: 0xC654))
        #expect(recipe.keys.prefix(2).map(\.label) == ["Left button", "Right button"] && recipe.keys.prefix(2).allSatisfy { !$0.assignable })
        let assignable = recipe.keys.filter(\.assignable)
        #expect(assignable.map(\.id) == CadMouseButton.allCases.map(\.rawValue))
        #expect(assignable.map(\.label) == ["Middle button", "Back thumb button (◀)", "Forward thumb button (▶)", "Radial menu button"])
        for (key, button) in zip(assignable, CadMouseButton.allCases) {
            #expect(key.label == button.label, "\(button)")
            // Users' stored values stay `ButtonAction` text; the recipe's default is the layouts' form of the same thing.
            let expected: Action = switch button.defaultAction {
            case .passThrough: .builtIn
            case .shortcut(let shortcut): .keystroke(shortcut.description, .frontApp)
            default: .nothing
            }
            #expect(key.defaultAction == expected, "\(button)")
        }
    }

    // MARK: Drawings and tabs

    /// Step 7: the settings draw the recipes' drawings. Step 3 proved them equal to the generated Swift data that was
    /// deleted then; the frozen copies in Tests/Fixtures/recipes/device-1/ now hold them.
    @Test func everyDrawingEqualsItsFixtureCopyAndDrawsAsBefore() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes/device-1")
        for recipe in [B.enterprise, B.cadMouse, B.wireless] {
            let copy = try RecipeValidator.read(try Data(contentsOf: folder.appendingPathComponent(recipe.id + ".openorbital-recipe")),
                                                source: .builtIn).device
            #expect(copy?.drawings == recipe.drawings, "\(recipe.id)")
        }
        #expect(B.enterprise.drawings.map(\.id) == ["top"] && B.cadMouse.drawings.map(\.id) == ["top", "side"] && B.wireless.drawings.map(\.id) == ["top"])
        let enterprise = try #require(LineArtDrawing.of(.spaceMouseEnterprise))
        #expect(enterprise.size == CGSize(width: 420, height: 690) && Set(enterprise.keys.map(\.id)) == Set(EnterpriseKeyID.allCases.map(\.rawValue)))
        #expect(enterprise.keys.first { $0.id == "topBottom" }?.name == "Top / Bottom" && enterprise.keys.first { $0.id == "esc" }?.name == "Esc")
        let shift = try #require(enterprise.keys.first { $0.id == "shift" })
        #expect(shift.text == "SHIFT" && shift.textSize == 7 && shift.textRotation == -90)
        #expect(enterprise.details.count == 23)
        let top = try #require(LineArtDrawing.of(.cadMouseProWireless, "top")), side = try #require(LineArtDrawing.of(.cadMouseProWireless, "side"))
        #expect(top.size == CGSize(width: 400, height: 690) && side.size == CGSize(width: 860, height: 350))
        #expect(top.keys.map(\.name) == ["Left button", "Right button", "Middle button (wheel click)", "Radial menu button"])
        #expect(top.keys.map(\.drawn) == [false, false, true, true])
        #expect(side.keys.map(\.name) == ["Back thumb button", "Forward thumb button"])
        let wireless = try #require(LineArtDrawing.of(.spaceMouseWireless))
        #expect(wireless.size == CGSize(width: 400, height: 400) && wireless.keys.map(\.name) == ["Left button", "Right button"])
        // A device whose recipe is missing has no drawing (the settings then show none).
        RecipeRegistry.$override.withValue(RecipeRegistry()) { #expect(LineArtDrawing.of(.spaceMouseEnterprise) == nil) }
    }

    @Test func theTabsFollowWhatEachDeviceHas() {
        #expect(B.enterprise.tabs == ["Device", "Apps", "Screen", "Keys", "Special", "Cap", "Tools"])
        #expect(B.cadMouse.tabs == ["Device", "Scrolling", "Buttons", "Tools"])
        #expect(B.wireless.tabs == ["Device", "Cap", "Buttons"])
    }
}

/// Stage A2, step 6: the settings' key names and device list come from the device recipes.
struct DeviceRecipeSettingsTextTests {
    @Test func keyNamesComeFromTheRecipesAndFallBackToTheId() {
        #expect(EnterpriseKeyID.topBottom.label == "T/B" && EnterpriseKeyID.display11.label == "Key 11")
        #expect(EnterpriseKeyID.esc.does == "Sends the key to the app in front." && EnterpriseKeyID.v1.does == EnterpriseKeyID.v1.builtIn)
        #expect(CadMouseButton.thumbBack.label == "Back thumb button (◀)" && WirelessButton.right.label == "Right button")
        #expect(EnterpriseKeyID.sideKeys == EnterpriseKeyID.allCases.filter { !$0.isDisplayKey })
        #expect(DevicePairs(recipe: BuiltInDevices.enterprise).firstKeys.map(\.id) == EnterpriseKeyID.allCases.filter(\.canStartPair).map(\.rawValue))
        RecipeRegistry.$override.withValue(RecipeRegistry()) {
            #expect(EnterpriseKeyID.topBottom.label == "topBottom" && CadMouseButton.thumbBack.label == "thumbBack")
            #expect(WirelessButton.left.label == "left" && EnterpriseKeyID.esc.does == EnterpriseKeyID.esc.builtIn)
        }
    }

    @Test func theDevicePickerListsTheLoadedDeviceRecipesByName() {
        typealias Choice = DeviceSettingsView.DeviceChoice
        let cadMouse = Choice(rawValue: "cadMouseProWireless"), enterprise = Choice(rawValue: "spaceMouseEnterprise"), wireless = Choice(rawValue: "spaceMouseWireless")
        // Since the toolbar tabs (2026-12-19) the pop-up lists the devices only, by name; `general`, stored before, is no device.
        #expect(Choice.available == [cadMouse, enterprise, wireless])
        #expect(Choice.available.map(\.kind.displayName) == ["CadMouse Pro Wireless", "SpaceMouse Enterprise", "SpaceMouse Wireless"])
        #expect(Choice(stored: "general") == nil && Choice(stored: "") == nil)
        // `ui.device` stored before A2, and as settings keys now.
        #expect(Choice(stored: "cadMouse") == cadMouse && Choice(stored: "enterprise") == enterprise && Choice(stored: "wireless") == wireless)
        #expect(Choice(stored: "spaceMouseEnterprise") == enterprise && Choice(stored: "nope") == nil)
        let added = try! RecipeRegistry(Recipes.builtIn + [try! DeviceFixture.read(DeviceFixture.base)])
        RecipeRegistry.$override.withValue(added) {
            #expect(Choice.available.map(\.title) == ["CadMouse Pro Wireless", "Six Keys", "SpaceMouse Enterprise", "SpaceMouse Wireless"])
            #expect(Choice(stored: "exampleSixKeys")?.kind.settingsKey == "exampleSixKeys")
        }
        RecipeRegistry.$override.withValue(Recipes.registry(off: ["openorbital.spacemouse-wireless"])) {
            #expect(Choice.available.count == 3)                       // a switched-off device keeps its page (and its switch)
        }
        let without = try! RecipeRegistry(Recipes.builtIn.filter { $0.id != "openorbital.cadmouse-pro-wireless" })
        RecipeRegistry.$override.withValue(without) { #expect(Choice.available == [enterprise, wireless]) }
        RecipeRegistry.$override.withValue(RecipeRegistry()) { #expect(Choice.available.isEmpty) }
    }

    /// General and Devices (the window's toolbar tabs, the pane's segmented control): kept under `ui.section`. Settings
    /// from before the tabs open on General when `ui.device` was `general`, else on the devices.
    @MainActor @Test func theSettingsOpenOnTheSectionLeftOpen() {
        func store(_ values: [String: String]) -> (SettingsStore, UserDefaults) {
            let defaults = UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!
            for (key, value) in values { defaults.set(value, forKey: key) }
            return (SettingsStore(defaults: defaults, registry: Recipes.registry(off: []), linked: false), defaults)
        }
        #expect(store([:]).0.section == .general)
        #expect(store(["ui.device": "general"]).0.section == .general)
        #expect(store(["ui.device": "spaceMouseEnterprise"]).0.section == .devices)
        #expect(store(["ui.device": "general", SettingsStore.sectionKey: "devices"]).0.section == .devices)
        let (chosen, defaults) = store([:])
        chosen.section = .devices
        #expect(defaults.string(forKey: SettingsStore.sectionKey) == "devices")
        #expect(SettingsSection.general.title == "General" && SettingsSection.devices.title == "Devices")
    }
}
