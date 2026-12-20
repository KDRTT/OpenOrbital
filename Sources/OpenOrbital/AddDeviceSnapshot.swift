import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// `OpenOrbital --snapshot-add-device DIR` (developer): draws every step and state of "Add a Device…" (the FigCraft frames
/// AD01–AD19), light and dark, from made-up devices behind a fake `LearningAccess`: nothing is opened, nothing listens,
/// no device is read. AD20 is a system alert and is not drawn.
@MainActor
enum AddDeviceSnapshotCommand {
    @MainActor final class Access: LearningAccess {
        final class Listener: HIDListener { var closed = 0; func close() { closed += 1 } }
        var present: [HIDInterface]
        var permission: InputMonitoring = .granted
        var refuses = false
        var changed: (() -> Void)?
        var listeners: [Listener] = []
        init(_ present: [HIDInterface]) { self.present = present }
        func allInterfaces() -> [HIDInterface] { present }
        func watch(changed: @escaping () -> Void) { self.changed = changed }
        func stopWatching() { changed = nil }
        func inputMonitoring() -> InputMonitoring { permission }
        func askInputMonitoring() -> Bool { permission == .granted }
        func listen(to interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) -> HIDListener? {
            if refuses { return nil }
            let listener = Listener(); listeners.append(listener); onReports = onReport
            return listener
        }
        var onReports: (([UInt8]) -> Void)?
        func report(_ bytes: [UInt8]) { onReports?(bytes) }
        func set(_ interfaces: [HIDInterface]) { present = interfaces; changed?() }
    }

    /// The made-up data (`scripts/dev/snapshot-samples.json`), read from the source tree: nothing here is shown by the app.
    struct Samples: Decodable {
        struct Device: Decodable { var id: UInt64; var kind: String; var vendor: Int?; var product: Int?; var name: String; var transport: String?; var vendorSource: Int?; var location: Int }
        struct Program: Decodable { var scene: String; var identifier: String; var path: String; var name: String; var team: String?; var recipe: String?
            var keys: Int?; var blocks: Int?; var modes: Int? }
        var devices: [Device]
        var descriptors: [String: String]
        var maker: String
        var keyNames: [String]
        var streamPrograms: [Program]

        static func load() -> Samples {
            // A packaged app has no sources: the pictures are a developer's command.
            guard let repo = SourceTree.root, let data = try? Data(contentsOf: repo.appendingPathComponent("scripts/dev/snapshot-samples.json")),
                  let samples = try? JSONDecoder().decode(Samples.self, from: data) else { print("scripts/dev/snapshot-samples.json cannot be read"); exit(1) }
            return samples
        }
    }
    static let samples = Samples.load()
    /// The report descriptors of the made-up devices: a six-axis controller and a boot keyboard.
    static func descriptor(_ name: String) -> [UInt8] { (samples.descriptors[name] ?? "").split(separator: " ").compactMap { UInt8($0, radix: 16) } }
    static var multiAxis: [UInt8] { descriptor("multiAxis") }
    static var bootKeyboard: [UInt8] { descriptor("bootKeyboard") }

    /// What step 1 lists: two that can be added, three that can't.
    static func sampleDevices() -> [HIDInterface] {
        samples.devices.map { device in
            switch device.kind {
            case "keyboard":
                return HIDInterface(registryID: device.id, vendorID: device.vendor ?? 0, productID: device.product ?? 0, locationID: device.location,
                                    product: device.name, manufacturer: samples.maker, primaryUsagePage: 1, primaryUsage: 6, descriptor: bootKeyboard)
            case "apple":
                return HIDInterface(registryID: device.id, vendorID: 0x05AC, productID: 9, locationID: device.location, product: device.name,
                                    primaryUsagePage: 0xFF00, primaryUsage: 1, descriptor: [])
            default:
                return HIDInterface(registryID: device.id, vendorID: 0x1209, productID: device.product ?? 0, vendorIDSource: device.vendorSource,
                                    transport: device.transport ?? "", locationID: device.location, product: device.name, manufacturer: samples.maker,
                                    primaryUsagePage: 1, primaryUsage: 8, descriptor: multiAxis)
            }
        }
    }
    /// A keyboard part at the same place as the first device (AD18).
    static func keyboardPart(of interface: HIDInterface) -> HIDInterface {
        HIDInterface(registryID: 99, vendorID: interface.vendorID, productID: interface.productID, locationID: interface.locationID, product: interface.product,
                     primaryUsagePage: 1, primaryUsage: 6, descriptor: bootKeyboard)
    }

    static func report(_ axes: [Int]) -> [UInt8] {
        [1] + axes.flatMap { value -> [UInt8] in let raw = UInt16(bitPattern: Int16(value)); return [UInt8(raw & 0xFF), UInt8(raw >> 8)] }
    }
    static func push(_ axes: [Int: Int]) -> [[UInt8]] {
        [0.1, 0.3, 0.55, 0.8, 1, 1, 0.7, 0.4, 0.1, 0].map { share in
            var values = [0, 0, 0, 0, 0, 0]
            for (axis, peak) in axes { values[axis] = Int(Double(peak) * share) }
            return report(values)
        }
    }

    /// One scene: a model driven the way a person would, until the state to draw.
    @MainActor struct Scene {
        let access: Access
        let model: AddDeviceModel
        var time: TimeInterval { get { clockBox.value } nonmutating set { clockBox.value = newValue } }
        let clockBox: ClockBox
        final class ClockBox { var value: TimeInterval = 1000 }

        init(devices: [HIDInterface] = sampleDevices()) {
            let access = Access(devices), box = ClockBox()
            let model = AddDeviceModel(access: access, known: { _, product in product == 0xC633 ? .supported : nil }, taken: { [] },
                                       now: { box.value }, review: { _, _ in false })
            model.defaultName = { tr("settings.addDevice.keys.defaultName", "Key {n}", ["n": "\($0)"]) }
            self.access = access; self.model = model; self.clockBox = box
            model.refreshDevices()
        }
        func keys(_ bytes: [UInt8]) { access.report([3] + bytes) }
        /// Step 3, listening.
        func listen() { model.goOn(); model.start() }
        func press(_ bytes: [UInt8], name: String? = nil) {
            keys(bytes)
            if let name, let id = model.naming { model.rename(id, to: name) }
            keys([0, 0, 0, 0])
        }
        var names: [String] { AddDeviceSnapshotCommand.samples.keyNames }
        func teachKeys() { press([0b1, 0, 0, 0], name: names[0]); press([0b10, 0, 0, 0], name: names[1]); press([0, 0b1, 0, 0], name: names[2]) }
        func first() { press([0b1, 0, 0, 0], name: names[0]) }
        func teachCap(upTo count: Int = 6, unclearAt: CapMovement? = nil) {
            let peaks = [350, -300, -350, -320, -350, 340]
            for (n, movement) in CapMovement.allCases.enumerated() {
                if n >= count { break }
                if movement == unclearAt { for bytes in AddDeviceSnapshotCommand.push([0: 340, 1: -330]) { access.report(bytes) }; return }
                for bytes in AddDeviceSnapshotCommand.push([n: peaks[n]]) { access.report(bytes) }
            }
        }
    }

    /// The frames by their number in the designs (AD01…AD19).
    enum Frame: CaseIterable { case ad01, ad11, ad02, ad17, ad18, ad19, ad03a, ad03b, ad03c, ad12, ad13, ad14, ad15, ad16, ad04a, ad04b, ad04c, ad05, ad06 }

    static func scenes() -> [(Frame, () -> Scene)] {
        func after(_ steps: @escaping (Scene) -> Void, devices: [HIDInterface] = sampleDevices()) -> () -> Scene {
            { let scene = Scene(devices: devices); steps(scene); scene.model.tick(); return scene }
        }
        return [
            (.ad01, after { _ in }),
            (.ad11, after({ _ in }, devices: [])),
            (.ad02, after { $0.model.goOn() }),
            (.ad17, after { $0.access.permission = .denied; $0.model.goOn(); $0.model.start() }),
            (.ad18, after { s in s.model.goOn(); s.access.present.append(keyboardPart(of: s.access.present[0])); s.model.start() }),
            (.ad19, after { $0.access.refuses = true; $0.model.goOn(); $0.model.start() }),
            (.ad03a, after { $0.listen() }),
            (.ad03b, after { s in s.listen(); s.first(); s.press([0b10, 0, 0, 0], name: s.names[1]); s.keys([0, 0b1, 0, 0]) }),
            (.ad03c, after { s in s.listen(); s.teachKeys(); s.keys([0b1, 0, 0, 0]) }),
            (.ad12, after { s in s.listen(); s.time += 20 }),
            (.ad13, after { s in s.listen(); s.first(); s.time += 490; s.keys([0, 0, 0b11, 0]) }),
            (.ad14, after { s in s.listen(); s.first(); s.access.set([]) }),
            (.ad15, after { s in s.listen(); s.first(); s.time += 601 }),
            (.ad16, after { s in s.listen(); s.first(); s.model.stop() }),
            (.ad04a, after { s in s.listen(); s.teachKeys(); s.model.goOn() }),
            (.ad04b, after { s in s.listen(); s.teachKeys(); s.model.goOn(); s.teachCap(upTo: 4, unclearAt: .tiltAway) }),
            (.ad04c, after { s in s.listen(); s.teachKeys(); s.model.goOn(); s.teachCap() }),
            (.ad05, after { s in s.listen(); s.teachKeys(); s.model.goOn(); s.teachCap(); s.model.goOn() }),
            (.ad06, after { s in s.listen(); s.teachKeys(); s.model.goOn(); s.teachCap(); s.model.goOn(); s.model.goOn() }),
        ]
    }

    static func run(arguments: [String]) -> Never {
        guard let dir = arguments.first else { print("usage: --snapshot-add-device DIR"); exit(2) }
        _ = NSApplication.shared
        SnapshotPicture.language = SettingsSnapshotCommand.chooseLanguage(ProcessInfo.processInfo.environment)
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (frame, make) in scenes() {
            let name = "\(frame)".uppercased()
            for light in [true, false] {
                let scene = make()
                let view = AddDeviceView(model: scene.model, cancel: {}).guardedLanguageRoot()
                let file = folder.appendingPathComponent("\(name)-\(light ? "Light" : "Dark").png")
                SnapshotPicture.write(view, width: 600, height: 680, light: light, to: file)
                print("wrote \(file.path)")
            }
        }
        exit(0)
    }
}

/// `OpenOrbital --snapshot-stream DIR` (developer): the question about a program that wants the cap, for an unknown program
/// and for one that claims to be an app with a recipe, light and dark. Made-up programs; nothing connects.
@MainActor
enum StreamSnapshotCommand {
    /// One offer for each made-up program (`scripts/dev/snapshot-samples.json`): a program that claims an app has its recipe's keys, blocks and modes.
    static func offers() -> [(String, StreamOffer)] {
        AddDeviceSnapshotCommand.samples.streamPrograms.enumerated().map { number, sample in
            let program = StreamProgram(pid: pid_t(number + 1), identifier: sample.identifier, path: sample.path,
                                        codeHash: String(repeating: number == 0 ? "ab" : "cd", count: 20), team: sample.team)
            let claims = sample.recipe != nil
            return ("stream-\(sample.scene)", StreamOffer(program: program, name: sample.name, claimedApp: claims ? sample.identifier : nil, recipeName: sample.recipe,
                                                         movement: true, background: !claims, keys: sample.keys ?? 0, blocks: sample.blocks ?? 0, modes: sample.modes ?? 0))
        }
    }

    static func run(arguments: [String]) -> Never {
        guard let dir = arguments.first else { print("usage: --snapshot-stream DIR"); exit(2) }
        _ = NSApplication.shared
        SnapshotPicture.language = SettingsSnapshotCommand.chooseLanguage(ProcessInfo.processInfo.environment)
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let samples: [(String, StreamOffer)] = Self.offers()
        for (name, offer) in samples {
            for light in [true, false] {
                let question = StreamQuestion(offer, shownAt: 0)
                let file = folder.appendingPathComponent("\(name)-\(light ? "Light" : "Dark").png")
                SnapshotPicture.write(StreamQuestionView(question: question) { _ in }.guardedLanguageRoot(), width: 440, height: nil, light: light, to: file)
                print("wrote \(file.path)")
            }
        }
        exit(0)
    }
}
