import Testing
import Foundation
@testable import OpenOrbitalCore

/// "Add a Device…", the pure part: which bytes are which key and which movement, and the recipe made of it.
struct LearningDecoderTests {
    typealias E = LearningDecoder.Event
    static let typed = try! HIDDescriptor.parse(Descriptors.multiAxis), vendor = try! HIDDescriptor.parse(Descriptors.vendor)
    static let enterprise = try! HIDDescriptor.parse(MeasuredInterface.load("spacemouse-enterprise").bytes)
    func bit(_ report: Int, _ byte: Int, _ bit: Int) -> KeySource { .bit(report: report, byte: byte, bit: bit) }
    func code(_ report: Int, _ byte: Int, _ value: Int) -> KeySource { .code(report: report, byte: byte, value: value) }

    @Test func theDescriptorSaysWhereTheKeysAre() {
        let fields = Self.typed.fields
        #expect(fields.map(\.reportID) == [1, 3, 23] && fields.map(\.size) == [16, 1, 8] && fields.map(\.count) == [6, 32, 1])
        #expect(fields[0].logicalMinimum == -350 && fields[0].logicalMaximum == 350 && fields[0].usage(at: 5) == .init(page: 1, id: 0x35))
        #expect(fields[1].usage(at: 31) == .init(page: 9, id: 32))
        var decoder = LearningDecoder(Self.typed)
        #expect(decoder.read([3, 0b100, 0, 0, 0], at: 0) == [.down(bit(3, 1, 2))])
        #expect(decoder.read([3, 0b100, 0, 1, 0], at: 1) == [.down(bit(3, 3, 0))] && decoder.held.count == 2)
        #expect(decoder.read([3, 0, 0, 1, 0], at: 2) == [.up(bit(3, 1, 2))])
        #expect(decoder.read([1, 94, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], at: 3).isEmpty)            // the cap is no key
        decoder.release()
        #expect(decoder.held.isEmpty)
    }

    /// The Enterprise as it was measured: bits in report 3, six 16-bit codes in report 28 of which the first counts.
    @Test func theEnterprisesKeysAreBitsAndCodes() {
        var decoder = LearningDecoder(Self.enterprise)
        #expect(decoder.read([3, 2, 0, 0, 0], at: 0) == [.down(bit(3, 1, 1))])
        #expect(decoder.read([28, 103, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], at: 1) == [.down(code(28, 1, 103))])
        #expect(decoder.read([28, 104, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], at: 2) == [.up(code(28, 1, 103)), .down(code(28, 1, 104))])
        #expect(decoder.read([28, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], at: 3) == [.up(code(28, 1, 104))])
    }

    /// A vendor's own bytes: a key is a change that stays.
    @Test func inVendorBytesAKeyIsAChangeThatStays() {
        var decoder = LearningDecoder(Self.vendor)
        #expect(decoder.read([1, 0, 1, 0, 0, 0, 0, 0], at: 0).isEmpty)
        #expect(decoder.tick(at: 0.03).isEmpty && decoder.tick(at: 0.07) == [.down(bit(1, 2, 0))])
        #expect(decoder.read([1, 0, 3, 0, 0, 0, 0, 0], at: 1).isEmpty && decoder.tick(at: 1.1) == [.down(bit(1, 2, 1))])     // held together: bits
        #expect(decoder.read([1, 0, 0, 0, 0, 0, 0, 0], at: 2) == [.up(bit(1, 2, 0)), .up(bit(1, 2, 1))])
        #expect(decoder.read([1, 0, 4, 0, 0, 0, 0, 0], at: 3).isEmpty)                             // a quick tap still counts
        #expect(decoder.read([1, 0, 0, 0, 0, 0, 0, 0], at: 3.02) == [.down(bit(1, 2, 2)), .up(bit(1, 2, 2))])
        // Two at once, in a byte known to hold bits.
        #expect(decoder.read([1, 0, 0b11000, 0, 0, 0, 0, 0], at: 4).isEmpty && decoder.tick(at: 5) == [.down(bit(1, 2, 3)), .down(bit(1, 2, 4))])
    }

    @Test func inVendorBytesAMovementIsNoKey() {
        var decoder = LearningDecoder(Self.vendor)
        for (n, value) in [10, 30, 80, 120, 60, 0].enumerated() {
            #expect(decoder.read([1, UInt8(value), 0, 0, 0, 0, 0, 0], at: Double(n) * 0.016).isEmpty)
        }
        #expect(decoder.tick(at: 9).isEmpty)
        #expect(decoder.read([1, 5, 0, 0, 0, 0, 0, 0], at: 10).isEmpty && decoder.tick(at: 11).isEmpty)     // that byte is the cap's for good
        #expect(decoder.read([1, 0, 0, 9, 9, 9, 0, 0], at: 12).isEmpty && decoder.tick(at: 13).isEmpty)     // many bytes at once too
        #expect(decoder.read([1, 0, 0, 0, 0, 0, 0, 1], at: 14).isEmpty && decoder.tick(at: 15) == [.down(bit(1, 7, 0))])
    }

    /// Key numbers 1, 2 and 3 in a vendor byte: the third shows they are codes, not bits.
    @Test func inVendorBytesCodesShowThemselves() {
        var decoder = LearningDecoder(Self.vendor), events: [E] = []
        for (n, value) in [1, 0, 2, 0, 3, 0].enumerated() { events += decoder.read([1, UInt8(value), 0, 0, 0, 0, 0, 0], at: Double(n)); events += decoder.tick(at: Double(n) + 0.5) }
        #expect(events.prefix(4) == [.down(bit(1, 1, 0)), .up(bit(1, 1, 0)), .down(bit(1, 1, 1)), .up(bit(1, 1, 1))])
        #expect(events.contains(.renamed(bit(1, 1, 0), to: code(1, 1, 1))) && events.contains(.renamed(bit(1, 1, 1), to: code(1, 1, 2))))
        #expect(events.suffix(2) == [.down(code(1, 1, 3)), .up(code(1, 1, 3))])
    }

    @Test func oddReportsNeverCrashIt() {
        var generator = SeededRandom(seed: 9)
        for descriptor in [nil, Self.typed, Self.vendor, Self.enterprise] {
            var decoder = LearningDecoder(descriptor), teacher = CapTeacher(descriptor)
            for n in 0..<300 {
                var bytes = (0..<Int.random(in: 0...70, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }
                if !bytes.isEmpty { bytes[0] = [0, 1, 3, 28][Int(bytes[0] % 4)] }
                _ = decoder.read(bytes, at: Double(n) * 0.02)
                _ = teacher.read(bytes, for: .away, taught: [:]); _ = teacher.live()
                #expect(Set(decoder.held).count == decoder.held.count)
            }
        }
    }
}

struct CapTeacherTests {
    typealias M = CapMovement
    static let typed = LearningDecoderTests.typed
    /// A push: up to the peak and back, as reports of six 16-bit axes.
    static func push(_ axes: [Int: Int], report: UInt8 = 1) -> [[UInt8]] {
        [0.1, 0.3, 0.55, 0.8, 1, 1, 0.7, 0.4, 0.1, 0].map { share in
            var values = [0, 0, 0, 0, 0, 0]
            for (axis, peak) in axes { values[axis] = Int(Double(peak) * share) }
            var bytes = capReport(values); bytes[0] = report
            return bytes
        }
    }
    func teach(_ teacher: inout CapTeacher, _ movement: M, _ reports: [[UInt8]], _ taught: [M: TaughtAxis] = [:]) -> [CapTeacher.Outcome] {
        reports.compactMap { teacher.read($0, for: movement, taught: taught) }
    }

    @Test func eachMovementGivesBytesSignAndFullPush() {
        var teacher = CapTeacher(Self.typed), taught: [M: TaughtAxis] = [:]
        // As the Enterprise was measured: right and clockwise positive; away, up, forward and right tilt negative.
        for (n, movement) in M.allCases.enumerated() {
            let peak = [350, -300, -350, -320, -350, 340][n]
            let outcomes = teach(&teacher, movement, Self.push([n: peak]), taught)
            guard case .learned(let axis)? = outcomes.first, outcomes.count == 1 else { Issue.record("\(movement): \(outcomes)"); continue }
            #expect(axis == TaughtAxis(source: AxisSource(report: 1, byte: 1 + 2 * n, size: 2, signed: true, big: false), full: 350, invert: false), "\(movement)")
            taught[movement] = axis
        }
        #expect(taught.count == 6 && CapTeacher.settled(taught, seen: []) == taught)
        // The same axis again, for another movement.
        #expect(teach(&teacher, .away, Self.push([0: 350]), [.right: taught[.right]!]) == [.same(.right)])
        // Taught again for itself.
        #expect(teach(&teacher, .right, Self.push([0: -350]), taught).first == .learned(TaughtAxis(source: taught[.right]!.source, full: 350, invert: true)))
        #expect(taught[.away]!.push(.away, capReport([0, -350, 0, 0, 0, 0])) == 1 && taught[.right]!.push(.right, capReport([-175, 0, 0, 0, 0, 0])) == -0.5)
    }

    @Test func twoMovementsInOneAreUnclearUnlessTheDeviceNamesTheAxis() {
        var plain = Self.typed
        plain.fields[0].usages = []                                                              // a device that doesn't name its axes
        var teacher = CapTeacher(plain)
        #expect(teach(&teacher, .away, Self.push([1: -240, 3: -350])) == [.unclear])
        #expect(teach(&teacher, .away, Self.push([1: -350, 3: -150])).first.map { if case .learned(let axis) = $0 { axis.source.byte == 3 } else { false } } == true)
        // Pushing a real cap away tilts it as well (measured: -227 and -350): Y is named, so it is Y.
        var named = CapTeacher(Self.typed)
        #expect(teach(&named, .away, Self.push([1: -227, 3: -350])).first.map { if case .learned(let axis) = $0 { axis.source.byte == 3 } else { false } } == true)
        #expect(teach(&named, .away, Self.push([1: -40, 3: -350])).first.map { if case .learned(let axis) = $0 { axis.source.byte == 7 } else { false } } == true)
        // A touch is no movement.
        #expect(teach(&named, .up, Self.push([2: -60])).isEmpty && named.live() == 0)
    }

    /// A vendor's bytes: the numbers are found by how they run.
    @Test func numbersInVendorBytes() throws {
        let vendor = try HIDDescriptor.parse(Descriptors.hex("06 00 FF 09 01 A1 01 85 01 15 00 26 FF 00 75 08 95 0C 09 01 81 02 C0"))
        for big in [false, true] {
            var teacher = CapTeacher(vendor), taught: [M: TaughtAxis] = [:], seen: [[UInt8]] = []
            for (n, movement) in M.allCases.enumerated() {
                let peak = [350, -300, -90, -320, -350, 340][n]
                let reports = Self.push([n: peak]).map { bytes in big ? [bytes[0]] + stride(from: 1, to: 13, by: 2).flatMap { [bytes[$0 + 1], bytes[$0]] } : bytes }
                seen += reports
                guard case .learned(let axis)? = teach(&teacher, movement, reports, taught).first else { Issue.record("\(movement) \(big)"); continue }
                taught[movement] = axis
            }
            taught = CapTeacher.settled(taught, seen: seen)
            #expect(M.allCases.map { taught[$0]?.source } == (0..<6).map { AxisSource(report: 1, byte: 1 + 2 * $0, size: 2, signed: true, big: big) }, "\(big)")
            #expect(taught[.up]?.full == 90 && taught.values.allSatisfy { !$0.invert })
        }
        // One signed byte per axis.
        var teacher = CapTeacher(vendor)
        let reports = [10, 40, 90, 120, 60, 0].map { [1, UInt8($0), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] as [UInt8] }
        #expect(teach(&teacher, .right, reports).first == .learned(TaughtAxis(source: AxisSource(report: 1, byte: 1, size: 1, signed: true, big: false), full: 120, invert: false)))
    }
}

extension CapTeacherTests {
    /// A cap held for minutes in a vendor's bytes: a report costs the same at the end as at the start (the teacher once
    /// went over every report again for each new one, and the tests seemed to hang).
    @Test func aLongMovementCostsNoMoreAReport() throws {
        let vendor = try HIDDescriptor.parse(Descriptors.hex("06 00 FF 09 01 A1 01 85 01 15 00 26 FF 00 75 08 95 0C 09 01 81 02 C0"))
        var teacher = CapTeacher(vendor), outcomes: [CapTeacher.Outcome] = []
        let held = 40_000
        for n in 0..<held + 20 {
            let value = n < 20 ? n * 6 : n < held ? 120 : max(0, 120 - (n - held) * 8)
            if let outcome = teacher.read([1, UInt8(value)] + [UInt8](repeating: 0, count: 11), for: .right, taught: [:]) { outcomes.append(outcome) }
        }
        #expect(outcomes == [.learned(TaughtAxis(source: AxisSource(report: 1, byte: 1, size: 1, signed: true, big: false), full: 120, invert: false))])
    }
}

struct TaughtDeviceTests {
    static func six(cap: Bool = true, sketch: DeviceSketch? = nil) -> TaughtDevice {
        TaughtDevice(name: "Six Keys", brand: "Example Labs", vendorID: 0x1209, productID: 1, usagePage: 0xFF00, usage: 1,
                     keys: (1...6).map { .init(id: "key\($0)", name: "Key \($0)", source: .bit(report: 2, byte: 1, bit: $0 - 1)) },
                     cap: !cap ? [:] : Dictionary(uniqueKeysWithValues: CapMovement.allCases.enumerated().map { n, movement in
                         (movement, TaughtAxis(source: AxisSource(report: 1, byte: 1 + 2 * n, size: 2, signed: true, big: false), full: 350, invert: n == 1)) }),
                     sketch: sketch)
    }

    @Test func theRecipePassesTheValidatorAndReadsTheDevice() throws {
        var sketch = DeviceSketch()
        sketch.arrange((1...6).map { "key\($0)" }, hasCap: true)
        let made = try #require(Self.six(sketch: sketch).recipe())
        let recipe = try RecipeValidator.read(made.data, source: .user), device = try #require(recipe.device)
        #expect(device.id == made.id && made.id == "device.1209-0001" && device.settingsKey == "device-1209-0001" && made.settingsKey == device.settingsKey)
        #expect(device.match == .init(vendorID: 0x1209, productID: 1, usagePage: 0xFF00, usage: 1) && device.brand == "Example Labs")
        #expect(device.keys.map(\.label) == (1...6).map { "Key \($0)" } && device.keys.allSatisfy { $0.canHold && $0.assignable && $0.defaultAction == .builtIn })
        #expect(device.has.cap == CapAxis.allCases && device.drawings[0].keys.count == 6 && device.drawings[0].details.count == 2)
        // Nothing is sent or opened by it: its one sensitive point is that it reads the device.
        #expect(recipe.sensitivePoints.count == 1 && recipe.sensitivePoints.allSatisfy { if case .readsDevice = $0 { true } else { false } })
        var reader = try InputReportReader(device)
        #expect(reader.read([2, 0b100]) == [.keyDown("key3")])
        guard case .axes(let axes)? = reader.read(capReport([350, 350, 0, 0, 0, 0])).first else { Issue.record("no axes"); return }
        #expect(axes.prefix(2).map(\.value) == [350, -350])
        #expect(StoredKeys.isAddedDeviceKey(Substring(made.settingsKey)))
    }

    @Test func codesNamesAndIdsInUse() throws {
        var device = Self.six(cap: false)
        device.keys = [.init(id: "key1", name: "Emoji 👩‍👩‍👧‍👦 and a very long name indeed", source: .code(report: 5, byte: 2, value: 17)),
                       .init(id: "key4", name: "B\u{202E}ad", source: .code(report: 5, byte: 2, value: 18)), .init(id: "key5", name: "C", source: .bit(report: 0x10, byte: 3, bit: 7))]
        device.name = String(repeating: "n", count: 200); device.brand = "Br\u{0007}and"
        let made = try #require(device.recipe(taken: ["device.1209-0001", "device-1209-0001-2"]))
        let recipe = try #require(try RecipeValidator.read(made.data, source: .user).device)
        #expect(made.id == "device.1209-0001-3" && recipe.name.count == 80 && recipe.brand == "Brand" && recipe.has.cap == nil && recipe.drawings.isEmpty)
        #expect(recipe.keys.map(\.canHold) == [false, false, true] && recipe.keys[1].label == "Bad")
        var reader = try InputReportReader(recipe)
        #expect(reader.read([5, 0, 18]) == [.keyDown("key4")] && reader.read([0x10, 0, 0, 0x80]) == [.keyDown("key5")])
        // One byte of codes per report: a code in another byte of report 5 can't be said; in another report it can.
        #expect(!device.accepts(.code(report: 5, byte: 3, value: 1)) && device.accepts(.code(report: 5, byte: 2, value: 9))
                && device.accepts(.code(report: 6, byte: 3, value: 1)) && device.accepts(.bit(report: 5, byte: 3, bit: 0)))
        device.keys = []
        #expect(device.recipe() == nil)                                                         // a key or a movement is needed
        #expect(TaughtDevice.drawnText("Screenshot tool") == "Screenshot …" && TaughtDevice.textSize("Fit") == 11 && TaughtDevice.textSize("Screenshot …") == 6)
    }

    @Test func keysStartInRowsAndStayInsideTheOutline() {
        for outline in DeviceSketch.Outline.allCases { for hasCap in [false, true] {
            var sketch = DeviceSketch(outline: outline)
            let ids = (1...40).map { "key\($0)" }
            sketch.arrange(ids, hasCap: hasCap)
            #expect((sketch.cap != nil) == hasCap)
            let places = ids.compactMap { sketch.keys[$0] }
            #expect(places.count >= 6, "\(outline) \(hasCap)")
            #expect(places.allSatisfy { sketch.contains($0, width: DeviceSketch.keyWidth, height: DeviceSketch.keyHeight) })
            #expect(sketch.keys.keys.count == places.count && ids.prefix(places.count).allSatisfy { sketch.keys[$0] != nil })   // the first ones found
            for (n, a) in places.enumerated() { for b in places.dropFirst(n + 1) {
                #expect(abs(a.x - b.x) >= DeviceSketch.keyWidth || abs(a.y - b.y) >= DeviceSketch.keyHeight)
            } }
        } }
        var sketch = DeviceSketch()
        sketch.place("a", at: .init(20, 20)); sketch.move("a", x: -8, y: 0); sketch.move("a", x: -8, y: 0)
        #expect(sketch.keys["a"] == .init(12, 20))                                               // stops at the outline
        sketch.place("a", at: .init(-30, 20))
        #expect(sketch.keys["a"] == nil)                                                         // off the drawing: not placed
        // Every name a recipe id could have taken: one more number is always free, and the search ends.
        let taken = Set((1...500).flatMap { n in ["device.1209-0001" + (n == 1 ? "" : "-\(n)")] })
        #expect(TaughtDeviceTests.six().identifiers(taken: taken).id == "device.1209-0001-501")
        #expect(TaughtDeviceTests.six().identifiers(taken: []).id == "device.1209-0001")
        // As many keys as fit in the widest row, and no more.
        var full = DeviceSketch(outline: .wide)
        full.arrange((1...6).map { "k\($0)" }, hasCap: false)
        #expect(Set(full.keys.values.map(\.y)).count == 1)
        sketch.place("a", at: .init(300, 20)); sketch.outline = .tall
        #expect(sketch.keys["a"] == nil)
    }
}
