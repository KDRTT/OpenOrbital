import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Stage D: the generic report reader, driven by the built-in recipes, gives the same events in the same order as the
/// code that reads the devices today (`EnterpriseKeyTracker` with `EnterpriseKey`; `WirelessReport`), byte for byte and in
/// the same order (the Enterprise recipe's `bits` list is in report-28 code order, as the tracker reads it).
enum TodaysParsing {
    typealias Event = InputReportReader.Event

    /// The Enterprise as `TDxDirectDevice.m` (`OnReport`) and `StandaloneController.handle` read it today: report 28 when
    /// longer than 1 byte, report 3 when longer than 1 byte, report 1 when at least 13 bytes. Key changes whose code
    /// `EnterpriseKey` does not know are dropped (they name no key).
    struct Enterprise {
        var tracker = EnterpriseKeyTracker()
        /// Key changes today's code makes for codes `EnterpriseKey` does not know.
        var dropped = 0
        mutating func read(_ bytes: [UInt8]) -> [Event] {
            guard let id = bytes.first else { return [] }
            let changes: [CodeChange]
            switch id {
            case 28 where bytes.count > 1: changes = tracker.report28(code: Int(bytes[1]))
            case 3 where bytes.count > 1: changes = tracker.report3(bytes)
            case 1 where bytes.count >= 13:
                func axis(_ i: Int) -> Int { Int(Int16(bitPattern: UInt16(bytes[1 + 2 * i]) | UInt16(bytes[2 + 2 * i]) << 8)) }
                return [.axes(zip(CapAxis.allCases, (0..<6).map(axis)).map { .init($0, $1) })]
            default: return []
            }
            // Difference 2: a change with no key (an unknown code) gives no event from the reader; counted, not hidden.
            dropped += changes.filter { $0.key == nil }.count
            return changes.compactMap { change in change.key.map { change.down ? .keyDown($0.id.rawValue) : .keyUp($0.id.rawValue) } }
        }
    }

    /// The SpaceMouse Wireless as `SpaceMouseWirelessController.received` reads it: `WirelessReport`, and the button mask
    /// compared with the one before (as `WirelessCapDriver` does), each button by `WirelessButton.mask`.
    struct Wireless {
        var mask: UInt8 = 0
        mutating func read(_ bytes: [UInt8]) -> [Event] {
            switch WirelessReport(bytes) {
            case let .motion(x, y, z, pitch, roll, yaw):
                return [.axes(zip(CapAxis.allCases, [x, y, z, pitch, roll, yaw]).map { .init($0, $1) })]
            case .buttons(let new):
                let ups = WirelessButton.allCases.filter { mask & $0.mask != 0 && new & $0.mask == 0 }.map { Event.keyUp($0.rawValue) }
                let downs = WirelessButton.allCases.filter { mask & $0.mask == 0 && new & $0.mask != 0 }.map { Event.keyDown($0.rawValue) }
                mask = new
                return ups + downs
            case .battery(let percent): return [.battery(percent)]
            case nil: return []
            }
        }
    }
}

/// A fixed-seed random source (SplitMix64), so a failing run can be repeated.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func byte() -> UInt8 { UInt8(truncatingIfNeeded: next()) }
    mutating func bytes(_ count: Int) -> [UInt8] { (0..<count).map { _ in byte() } }
}

struct InputReportReaderAgreementTests {
    typealias Event = InputReportReader.Event
    typealias B = BuiltInDevices

    // Read once: `BuiltInDevices` loads the recipe files on every call.
    static let enterprise = B.enterprise
    static let wireless = B.wireless
    static let enterpriseCodes: [(key: String, code: Int)] =
        enterprise.input!.reports.first { $0.id == 28 }!.code!.codes.map { ($0.key, $0.code) }
    static let enterpriseBits: [DeviceRecipe.Input.Bit] = enterprise.input!.reports.first { $0.id == 3 }!.bits

    /// Report 3 with these keys' bits set (5 bytes: id and bytes 1-4).
    static func report3(_ keys: [String], length: Int = 5) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: max(length, 1))
        bytes[0] = 3
        for key in keys { let bit = enterpriseBits.first { $0.key == key }!; if bit.byte < bytes.count { bytes[bit.byte] |= 1 << bit.bit } }
        return bytes
    }
    static func code(_ key: String) -> UInt8 { UInt8(enterpriseCodes.first { $0.key == key }!.code) }
    static func motion(_ values: [Int], id: UInt8 = 1, extra: Int = 0) -> [UInt8] {
        [id] + values.flatMap { v -> [UInt8] in let u = UInt16(bitPattern: Int16(v)); return [UInt8(u & 0xFF), UInt8(u >> 8)] } + [UInt8](repeating: 0xAB, count: extra)
    }

    /// Feeds both readers the same reports and expects the same events, report by report.
    static func agreeOnEnterprise(_ reports: [[UInt8]], sourceLocation: SourceLocation = #_sourceLocation) throws {
        var reader = try InputReportReader(Self.enterprise), today = TodaysParsing.Enterprise()
        for (n, bytes) in reports.enumerated() {
            #expect(reader.read(bytes) == today.read(bytes), "report \(n): \(bytes)", sourceLocation: sourceLocation)
        }
        #expect(reader.heldKeys == Set(today.tracker.held.compactMap { EnterpriseKey(code: $0)?.id.rawValue }), sourceLocation: sourceLocation)
    }

    static func agreeOnWireless(_ reports: [[UInt8]], sourceLocation: SourceLocation = #_sourceLocation) throws {
        var reader = try InputReportReader(Self.wireless), today = TodaysParsing.Wireless()
        for (n, bytes) in reports.enumerated() {
            #expect(reader.read(bytes) == today.read(bytes), "report \(n): \(bytes)", sourceLocation: sourceLocation)
        }
    }

    // MARK: SpaceMouse Enterprise

    @Test func everyEnterpriseKeyByItsCodeAlone() throws {
        for (key, code) in Self.enterpriseCodes {
            try Self.agreeOnEnterprise([[28, UInt8(code)], [28, 0]])
            var reader = try InputReportReader(Self.enterprise)
            #expect(reader.read([28, UInt8(code)]) == [.keyDown(key)] && reader.read([28, 0]) == [.keyUp(key)], "\(key)")
        }
    }

    @Test func everyEnterpriseKeyByItsBitAlone() throws {
        for bit in Self.enterpriseBits {
            try Self.agreeOnEnterprise([Self.report3([bit.key]), Self.report3([])])
            var reader = try InputReportReader(Self.enterprise)
            #expect(reader.read(Self.report3([bit.key])) == [.keyDown(bit.key)] && reader.read(Self.report3([])) == [.keyUp(bit.key)])
        }
    }

    @Test func enterpriseKeysInCombinations() throws {
        let keys = Self.enterpriseBits.map(\.key)
        // Every two keys together, then one let go, then the other.
        for a in keys { for b in keys where a < b {
            try Self.agreeOnEnterprise([Self.report3([a, b]), Self.report3([b]), Self.report3([])])
            try Self.agreeOnEnterprise([Self.report3([a]), Self.report3([a, b]), Self.report3([a]), Self.report3([])])
        } }
        // All at once, then none.
        try Self.agreeOnEnterprise([Self.report3(keys), Self.report3([]), Self.report3(Array(keys.prefix(7))), Self.report3(Array(keys.suffix(9)))])
        // A key that only has a code (Enter) held while bits come and go.
        try Self.agreeOnEnterprise([Self.report3(["shift"]), [28, Self.code("enter")], Self.report3([]), [28, 0]])
        // Report 28 rolls over from one key to another, and the same code twice is a new press.
        try Self.agreeOnEnterprise([[28, Self.code("v1")], [28, Self.code("v2")], [28, Self.code("v2")], [28, 0], [28, 0]])
        // A code the map does not know releases the key held before and holds nothing.
        try Self.agreeOnEnterprise([[28, Self.code("tab")], [28, 200], [28, Self.code("tab")], [28, 4], [28, 0]])
    }

    /// A key with a bit and a code comes from its code until the first report 3, then only from its bit.
    @Test func enterprisePressesByCodeBeforeAnyBitsReportThenByBit() throws {
        for bit in Self.enterpriseBits {
            let key = bit.key, c = Self.code(key)
            try Self.agreeOnEnterprise([[28, c], [28, 0], [28, c], Self.report3([key]), [28, 0], Self.report3([]), [28, c], [28, 0],
                                        Self.report3([key]), Self.report3([])])
            try Self.agreeOnEnterprise([[28, c], Self.report3([]), [28, 0]])    // let go in report 3 first
            var reader = try InputReportReader(Self.enterprise)
            #expect(reader.read([28, c]) == [.keyDown(key)])
            #expect(reader.read(Self.report3([key])) == [])                                   // already down
            #expect(reader.read([28, 0]) == [])                                               // report 3 owns it now
            #expect(reader.read(Self.report3([])) == [.keyUp(key)])
            #expect(reader.read([28, c]) == [] && reader.heldKeys.isEmpty)
        }
    }

    @Test func enterpriseCapAxes() throws {
        var reports: [[UInt8]] = [Self.motion([0, 0, 0, 0, 0, 0])]
        for axis in 0..<6 { for value in [350, -350, 1, -1, 32767, -32768] {
            var values = [0, 0, 0, 0, 0, 0]; values[axis] = value; reports.append(Self.motion(values))
        } }
        reports += [Self.motion([350, -350, 0, 1, -1, 300]), Self.motion([-12, 47, -350, 200, 199, -3]), Self.motion([1, 2, 3, 4, 5, 6], extra: 7)]
        try Self.agreeOnEnterprise(reports)
        var reader = try InputReportReader(Self.enterprise)
        #expect(reader.read(Self.motion([350, -350, 0, 1, -1, 300])) == [.axes([.init(.x, 350), .init(.y, -350), .init(.z, 0), .init(.pitch, 1),
                                                                                 .init(.roll, -1), .init(.yaw, 300)])])
    }

    @Test func enterpriseShortLongAndUnknownReports() throws {
        let reports: [[UInt8]] = [
            [], [1], Array(Self.motion([5, 5, 5, 5, 5, 5]).prefix(12)), [3], [28],          // short: ignored by both
            Self.report3(["esc", "lock"], length: 2), Self.report3(["esc", "lock"], length: 4), Self.report3(["esc", "lock"], length: 12),
            [28, Self.code("menu"), 9, 9, 9], [28, 0, 0xFF],                                // trailing bytes
            [0, 1, 2], [2, 1, 1], [4, 0xFF], [23, 80], [255, 1, 2, 3], [27, 1], [29, 1],   // ids the recipe has no report for
            Self.motion([7, 7, 7, 7, 7, 7], extra: 40),
        ]
        try Self.agreeOnEnterprise(reports)
    }

    /// Several presses in one bits report come in the `bits` list's order. Both keys of a default pair can arrive in one
    /// report; the pair detector still sees the first key first, so Shift+Lock and Fit+Lock both lock the Mac.
    @Test func bothDefaultPairsAreDetectedWhenTheirKeysArriveInOneReport() throws {
        for pair in Self.enterprise.pairs {
            var reader = try InputReportReader(Self.enterprise), detector = PairDetector()
            let events = reader.read(Self.report3([pair.first, pair.second]))
            #expect(events == [.keyDown(pair.first), .keyDown(pair.second)], "\(pair.first)+\(pair.second)")
            var decisions: [PairDetector.Decision] = []
            for event in events {
                guard case .keyDown(let key) = event else { continue }
                decisions += detector.handle(KeyChange(key: key, down: true), at: 1)
            }
            let expected = SpecialPair(EnterpriseKeyID(rawValue: pair.first)!, EnterpriseKeyID(rawValue: pair.second)!)
            #expect(decisions.contains(.fire(expected, pair.run)), "\(pair.first)+\(pair.second): \(decisions)")
        }
        #expect(Self.enterprise.pairs.map { [$0.first, $0.second] } == [["shift", "lock"], ["fit", "lock"]])
    }

    /// The same question for every recipe with pairs or several keys in one bits report: a pair's first key is listed
    /// before its second key whenever both are in one report (the Wireless has no pairs; its left button, which wins when
    /// both go down together, is listed first).
    @Test func everyPairsFirstKeyIsListedBeforeItsSecondInOneBitsReport() throws {
        let sixKeys = try #require(try DeviceFixture.read(DeviceFixture.base).device)
        for recipe in [Self.enterprise, Self.wireless, sixKeys] {
            for pair in recipe.pairs {
                for report in recipe.input?.reports ?? [] {
                    let keys = report.bits.map(\.key)
                    guard let first = keys.firstIndex(of: pair.first), let second = keys.firstIndex(of: pair.second) else { continue }
                    #expect(first < second, "\(recipe.id): \(pair.first)+\(pair.second)")
                }
            }
        }
        #expect(Self.wireless.pairs.isEmpty && Self.wireless.input?.reports.first { $0.id == 3 }?.bits.map(\.key) == ["left", "right"])
        #expect(sixKeys.pairs.map { [$0.first, $0.second] } == [["key1", "key2"]])
        var reader = try InputReportReader(sixKeys)
        #expect(reader.read([2, 0b11]) == [.keyDown("key1"), .keyDown("key2")])
    }

    /// Noise: no bytes, an id the recipe has with a wrong length, or anything at all.
    static func noise(_ random: inout SeededRandom, ids: [UInt8]) -> [UInt8] {
        switch random.next() % 3 {
        case 0: let id = ids[Int(random.next() % UInt64(ids.count))]
                return [id] + random.bytes(random.next() % 2 == 0 ? Int(random.next() % 2) : 13 + Int(random.next() % 40))
        case 1: return []
        default: return random.bytes(1 + Int(random.next() % 70))
        }
    }

    /// Many short runs, each from a fresh reader and tracker (so the time before the first report 3, when keys come by
    /// code, is exercised hundreds of times), resets inside the runs, and noise with the recipe's own ids.
    @Test func enterpriseRandomReportsAgree() throws {
        var random = SeededRandom(seed: 0x0E_17E5_D0)
        let codes = Self.enterpriseCodes.map { UInt8($0.code) }
        let withBit = Set(Self.enterpriseBits.map(\.key))
        var compared = 0, earlyCodePresses = 0, unknownCodes = 0, resets = 0
        for run in 0..<500 {
            var reader = try InputReportReader(Self.enterprise), today = TodaysParsing.Enterprise()
            for n in 0..<(4 + Int(random.next() % 30)) {
                if random.next() % 50 == 0 { reader.reset(); unknownCodes += today.dropped; today = TodaysParsing.Enterprise(); resets += 1 }
                var bytes: [UInt8]
                switch random.next() % 100 {
                case 0..<45:
                    bytes = [28] + random.bytes(1 + Int(random.next() % 3))
                    let r = random.next() % 5
                    bytes[1] = r < 3 ? codes.randomElement(using: &random)! : r == 3 ? 0 : random.byte()
                case 45..<60:
                    bytes = [3] + random.bytes(Int(random.next() % 8)).map { $0 & random.byte() & random.byte() }   // few bits set
                case 60..<75:
                    bytes = [1] + random.bytes(12 + Int(random.next() % 6))
                default:
                    bytes = Self.noise(&random, ids: [1, 3, 28, 23, 0])
                }
                let early = !today.tracker.readsReport3
                let ours = reader.read(bytes), theirs = today.read(bytes)
                compared += 1
                if early { earlyCodePresses += ours.filter { if case .keyDown(let key) = $0 { withBit.contains(key) } else { false } }.count }
                #expect(ours == theirs, "run \(run) report \(n): \(bytes)")
                if ours != theirs { return }
            }
            #expect(reader.heldKeys == Set(today.tracker.held.compactMap { EnterpriseKey(code: $0)?.id.rawValue }), "run \(run)")
            unknownCodes += today.dropped
        }
        // The stream reached what it is for.
        #expect(compared > 5_000 && earlyCodePresses > 500 && unknownCodes > 100 && resets > 50,
                "\(compared) reports, \(earlyCodePresses) early code presses, \(unknownCodes) unknown codes, \(resets) resets")
    }

    // MARK: SpaceMouse Wireless

    @Test func wirelessButtonsAxesBatteryAndOddReports() throws {
        try Self.agreeOnWireless([[3, 1], [3, 3], [3, 2], [3, 0], [3, 2], [3, 0xFF], [3, 0], [3, 1, 0xFF, 0xFF], [3]])
        var axes: [[UInt8]] = [Self.motion([0, 0, 0, 0, 0, 0])]
        for axis in 0..<6 { for value in [350, -350, 32767, -32768] { var v = [0, 0, 0, 0, 0, 0]; v[axis] = value; axes.append(Self.motion(v)) } }
        axes += [Self.motion([350, -350, 16, 0, -16, 300]), Self.motion([3, 3, 3, 3, 3, 3], extra: 19), Array(Self.motion([1, 1, 1, 1, 1, 1]).prefix(12))]
        try Self.agreeOnWireless(axes)
        try Self.agreeOnWireless([[23, 0], [23, 86], [23, 100], [23, 101], [23, 255], [23], [23, 50, 1, 2]])
        try Self.agreeOnWireless([[], [0], [2, 1], [28, 13], [4, 4], [255], [1]])
        var reader = try InputReportReader(Self.wireless)
        #expect(reader.read([3, 3]) == [.keyDown("left"), .keyDown("right")] && reader.read([3, 2]) == [.keyUp("left")])
        #expect(reader.read([23, 86]) == [.battery(86)] && reader.read([23, 101]) == [])
    }

    @Test func wirelessRandomReportsAgree() throws {
        var random = SeededRandom(seed: 0xC652)
        var compared = 0, resets = 0
        for run in 0..<300 {
            var reader = try InputReportReader(Self.wireless), today = TodaysParsing.Wireless()
            for n in 0..<(4 + Int(random.next() % 30)) {
                if random.next() % 50 == 0 { reader.reset(); today = TodaysParsing.Wireless(); resets += 1 }
                let bytes: [UInt8] = switch random.next() % 100 {
                case 0..<35: [3] + random.bytes(1 + Int(random.next() % 3))
                case 35..<60: [1] + random.bytes(12 + Int(random.next() % 6))
                case 60..<75: [23] + random.bytes(1 + Int(random.next() % 2))
                default: Self.noise(&random, ids: [0, 1, 3, 23])
                }
                let ours = reader.read(bytes), theirs = today.read(bytes)
                compared += 1
                #expect(ours == theirs, "run \(run) report \(n): \(bytes)")
                if ours != theirs { return }
            }
        }
        #expect(compared > 3_000 && resets > 30)
    }
}

/// The reader's own rules, on recipes made for them.
struct InputReportReaderRuleTests {
    typealias Event = InputReportReader.Event

    /// A valid recipe with these keys, cap axes and reports (through the validator, as the app gets them).
    static func recipe(keys: [String] = ["a", "b", "c"], cap: [String]? = nil, battery: Bool = false, reports: [[String: Any]]) throws -> DeviceRecipe {
        var has: [String: Any] = [:]
        if let cap { has["cap"] = ["axes": cap] }
        if battery { has["battery"] = true }
        let object: [String: Any] = [
            "format": "openorbital.recipe", "kind": "device", "formatVersion": 1, "id": "com.example.reader", "name": "Reader test",
            "brand": "Example", "settingsKey": "exampleReader", "match": ["vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF00"],
            "has": has, "keys": keys.map { ["id": $0, "label": $0.uppercased()] }, "input": ["reports": reports],
        ]
        return try #require(try DeviceFixture.read(object).device)
    }

    @Test func axesInEverySizeSignAndOrderAreScaledToFullPush() throws {
        let recipe = try Self.recipe(cap: ["x", "y", "z", "pitch", "roll", "yaw"], reports: [[
            "id": 5,
            "axes": [
                ["axis": "x", "byte": 1, "size": 1, "signed": true, "full": 100],
                ["axis": "y", "byte": 2, "size": 1, "signed": false, "full": 255],
                ["axis": "z", "byte": 3, "size": 2, "signed": true, "order": "big", "full": 1000],
                ["axis": "pitch", "byte": 5, "size": 2, "signed": false, "order": "little", "full": 65535, "invert": true],
                ["axis": "roll", "byte": 7, "size": 4, "signed": true, "order": "little", "full": 999_999_999],
                ["axis": "yaw", "byte": 11, "size": 4, "signed": false, "order": "big", "full": 999_999_999, "invert": true],
            ],
        ]])
        var reader = try InputReportReader(recipe)
        let bytes: [UInt8] = [5, 0x9C /* -100 */, 0xFF /* 255 */, 0x01, 0xF4 /* 500 */, 0xFF, 0xFF /* 65535 */,
                              0x00, 0x00, 0x00, 0x80 /* -2^31 */, 0xFF, 0xFF, 0xFF, 0xFF /* 2^32-1 */]
        // Beyond full push the value goes past ±350: the reader does not clamp.
        #expect(reader.read(bytes) == [.axes([.init(.x, -350), .init(.y, 350), .init(.z, 175), .init(.pitch, -350),
                                              .init(.roll, -751), .init(.yaw, -1503)])])
        // One byte short of the last axis: the whole report is ignored.
        #expect(reader.read(Array(bytes.prefix(14))) == [])
        // Rounds toward zero.
        #expect(reader.read([5, 0x01, 0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]).first == .axes([.init(.x, 3), .init(.y, 1), .init(.z, 0),
                .init(.pitch, 0), .init(.roll, 0), .init(.yaw, 0)]))
    }

    /// `full` is 1–999,999,999 (the validator reads no number of 10⁹ or more).
    @Test func theValidatorRefusesAFullPushOfOneBillionOrMore() {
        let axis = ["axis": "x", "byte": 1, "size": 4, "signed": true] as [String: Any]
        func error(_ full: Int) -> RecipeError? {
            do { _ = try Self.recipe(cap: ["x"], reports: [["id": 1, "axes": [axis.merging(["full": full]) { $1 }]]]); return nil }
            catch { return error as? RecipeError }
        }
        #expect(error(999_999_999) == nil)
        #expect(error(1_000_000_000) == .wrongType("input.reports[0].axes[0].full"))
    }

    @Test func minLengthAndBytesPastTheEndOfABitsReport() throws {
        let recipe = try Self.recipe(reports: [["id": 2, "minLength": 3, "bits": [["key": "a", "byte": 1, "bit": 0], ["key": "b", "byte": 9, "bit": 7]]]])
        var reader = try InputReportReader(recipe)
        #expect(reader.read([2, 1]) == [])                               // shorter than minLength
        #expect(reader.read([2, 1, 0]) == [.keyDown("a")])               // byte 9 is past the end: 0
        var long = [UInt8](repeating: 0, count: 10); long[0] = 2; long[1] = 1; long[9] = 0x80
        #expect(reader.read(long) == [.keyDown("b")])
        #expect(reader.read([2, 0, 0]) == [.keyUp("a"), .keyUp("b")])   // releases in bits order
    }

    @Test func aCodeReportCarriesOneKeyAndItsReleaseValue() throws {
        let recipe = try Self.recipe(reports: [["id": 9, "minLength": 3, "code": ["byte": 2, "release": 255, "codes": [["key": "a", "code": 0], ["key": "b", "code": 7]]]]])
        var reader = try InputReportReader(recipe)
        #expect(reader.read([9, 0xEE, 0]) == [.keyDown("a")])            // code 0 is a key here
        #expect(reader.read([9, 0xEE, 7]) == [.keyUp("a"), .keyDown("b")])
        #expect(reader.read([9, 0xEE, 7]) == [.keyUp("b"), .keyDown("b")])   // the same code again: a new press
        #expect(reader.read([9, 0xEE]) == [])                            // too short for its code byte: says nothing
        #expect(reader.heldKeys == ["b"])
        #expect(reader.read([9, 0, 255]) == [.keyUp("b")])
        #expect(reader.read([9, 0, 3]) == [] && reader.heldKeys.isEmpty) // an unknown code holds nothing
    }

    @Test func batteryIsScaledAndLargerValuesAreIgnored() throws {
        let recipe = try Self.recipe(battery: true, reports: [["id": 23, "minLength": 3, "battery": ["byte": 2, "max": 200]]])
        var reader = try InputReportReader(recipe)
        #expect(reader.read([23, 9, 100]) == [.battery(50)] && reader.read([23, 9, 200]) == [.battery(100)])
        #expect(reader.read([23, 9, 201]) == [] && reader.read([23, 9]) == [])
    }

    /// With two bits reports, a key with a code is read from its bit once a report that carries its bit has arrived (the
    /// stricter reading of "once a bits report has arrived": another key's bits report does not silence its code).
    @Test func aKeyIsReadFromItsBitOnceItsOwnBitsReportHasArrived() throws {
        let recipe = try Self.recipe(reports: [
            ["id": 3, "bits": [["key": "a", "byte": 1, "bit": 0]]],
            ["id": 4, "bits": [["key": "b", "byte": 1, "bit": 0]]],
            ["id": 28, "minLength": 2, "code": ["byte": 1, "codes": [["key": "a", "code": 1], ["key": "b", "code": 2]]]],
        ])
        var reader = try InputReportReader(recipe)
        #expect(reader.read([3, 0]) == [])
        #expect(reader.read([28, 1]) == [])                              // a: from its bit now
        #expect(reader.read([28, 2]) == [.keyDown("b")])                 // b: report 4 has not arrived
        #expect(reader.read([4, 1]) == [])
        #expect(reader.read([28, 0]) == [] && reader.heldKeys == ["b"])
        #expect(reader.read([4, 0]) == [.keyUp("b")])
    }

    @Test func aDeviceWithoutReportIDsGetsAZeroInFront() throws {
        let recipe = try Self.recipe(reports: [["id": 0, "bits": [["key": "a", "byte": 1, "bit": 0]]]])
        var reader = try InputReportReader(recipe)
        #expect(reader.noReportIDs && reader.read([0, 1]) == [.keyDown("a")] && reader.read([1, 1]) == [])
        // The validator refuses report id 0 next to others (InputValidatorRuleTests); a recipe built in code is refused here.
        var mixed = recipe
        mixed.input?.reports.append(.init(id: 1, minLength: nil, axes: [], bits: [.init(key: "b", byte: 1, bit: 0)], code: nil, battery: nil))
        #expect(throws: InputReportReader.Problem.mixedReportIDs) { try InputReportReader(mixed) }
        #expect(throws: InputReportReader.Problem.noInput) { try InputReportReader(BuiltInDevices.cadMouse) }
    }

    @Test func resetForgetsHeldKeysAndTheBitsReport() throws {
        var reader = try InputReportReader(BuiltInDevices.enterprise)
        _ = reader.read([3, 0, 0, 0, 1])                                  // shift by its bit
        _ = reader.read([28, 36])                                          // enter by its code
        #expect(reader.heldKeys == ["shift", "enter"])
        reader.reset()
        #expect(reader.heldKeys.isEmpty)
        #expect(reader.read([28, 25]) == [.keyDown("shift")])             // from its code again until report 3 comes back
    }

    /// Design, "How the validator enforces the device rules", 3: the generic reader only reads. Its sources (and the
    /// descriptor check's) use no IOKit at all, so they can neither write a report nor open a device.
    @Test func theReaderAndTheCheckTouchNoDevice() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenOrbitalCore")
        for file in ["InputReportReader.swift", "HIDDescriptor.swift", "DeviceInterfaceCheck.swift"] {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            for word in ["import IOKit", "IOHIDDevice", "IOHIDManager", "SetReport", "IOUSBHost", "IOServiceOpen", "import AppKit"] {
                #expect(!text.contains(word), "\(file) mentions \(word)")
            }
        }
    }

    /// Any content and length: no crash, events only for the recipe's keys and axes, held keys always the recipe's.
    @Test func randomBytesOfAnyLengthNeverCrashTheReader() throws {
        var random = SeededRandom(seed: 42)
        let odd = try Self.recipe(cap: ["x", "yaw"], battery: true, reports: [
            ["id": 7, "minLength": 4, "axes": [["axis": "x", "byte": 60, "size": 4, "signed": true, "full": 1]],
             "bits": [["key": "a", "byte": 63, "bit": 7]]],
            ["id": 255, "minLength": 64, "axes": [["axis": "yaw", "byte": 1, "size": 1, "signed": true, "full": 1]], "battery": ["byte": 63, "max": 1]],
            ["id": 128, "minLength": 64, "code": ["byte": 63, "release": 0, "codes": [["key": "b", "code": 255], ["key": "c", "code": 1]]]],
        ])
        for recipe in [odd, BuiltInDevices.enterprise, BuiltInDevices.wireless] {
            var reader = try InputReportReader(recipe)
            let keys = Set(recipe.keys.map(\.id))
            for _ in 0..<3_000 {
                let length = random.next() % 10 == 0 ? Int(random.next() % 4_096) : Int(random.next() % 70)
                var bytes = random.bytes(length)
                if !bytes.isEmpty, random.next() % 2 == 0 { bytes[0] = [7, 255, 128, 1, 3, 28, 23][Int(random.next() % 7)] }
                for event in reader.read(bytes) {
                    switch event {
                    case .keyDown(let key), .keyUp(let key): #expect(keys.contains(key))
                    case .axes(let values): #expect(!values.isEmpty && values.count <= 6)
                    case .battery(let percent): #expect((0...100).contains(percent))
                    }
                }
                #expect(reader.heldKeys.isSubset(of: keys))
            }
        }
    }
}

/// The validator's input rules from stage D (design, "Stage D foundation").
struct InputValidatorRuleTests {
    typealias R = InputReportReaderRuleTests

    static func error(cap: [String]? = nil, battery: Bool = false, _ reports: [[String: Any]]) -> RecipeError? {
        do { _ = try R.recipe(cap: cap, battery: battery, reports: reports); return nil } catch { return error as? RecipeError }
    }

    /// Byte 0 is the report id (or the 0 a driver puts in front for a device without ids): no part reads it.
    @Test func noPartReadsByteZero() {
        #expect(Self.error(cap: ["x"], [["id": 1, "axes": [["axis": "x", "byte": 0, "size": 1, "signed": true, "full": 100]]]])
                == .badValue("input.reports[0].axes[0].byte", "0"))
        #expect(Self.error([["id": 1, "bits": [["key": "a", "byte": 0, "bit": 0]]]]) == .badValue("input.reports[0].bits[0].byte", "0"))
        #expect(Self.error([["id": 1, "code": ["byte": 0, "codes": [["key": "a", "code": 1]]]]]) == .badValue("input.reports[0].code.byte", "0"))
        #expect(Self.error(battery: true, [["id": 1, "battery": ["byte": 0]]]) == .badValue("input.reports[0].battery.byte", "0"))
        #expect(Self.error([["id": 0, "bits": [["key": "a", "byte": 1, "bit": 0]]]]) == nil)
    }

    @Test func reportIDZeroIsOnlyEverTheSingleReport() {
        let bits: [String: Any] = ["bits": [["key": "a", "byte": 1, "bit": 0]]]
        #expect(Self.error([bits.merging(["id": 0]) { $1 }]) == nil)
        #expect(Self.error([bits.merging(["id": 1]) { $1 }, bits.merging(["id": 0]) { $1 }])
                == .badDevice("input.reports[1].id", "report id 0 (a device without report ids) must be the only report"))
        #expect(Self.error([bits.merging(["id": 0]) { $1 }, bits.merging(["id": 2]) { $1 }])
                == .badDevice("input.reports[0].id", "report id 0 (a device without report ids) must be the only report"))
    }

    @Test func minLengthHoldsTheCodeAndBatteryBytes() {
        let code: [String: Any] = ["byte": 3, "codes": [["key": "a", "code": 1]]]
        #expect(Self.error([["id": 9, "code": code]]) == .badDevice("input.reports[0].minLength", "report 9 needs a minLength of at least 4 to hold its code byte"))
        #expect(Self.error([["id": 9, "minLength": 3, "code": code]]) == .badDevice("input.reports[0].minLength", "report 9 needs a minLength of at least 4 to hold its code byte"))
        #expect(Self.error([["id": 9, "minLength": 4, "code": code]]) == nil)
        #expect(Self.error(battery: true, [["id": 23, "battery": ["byte": 1]]]) == .badDevice("input.reports[0].minLength", "report 23 needs a minLength of at least 2 to hold its battery byte"))
        #expect(Self.error(battery: true, [["id": 23, "minLength": 2, "battery": ["byte": 1]]]) == nil)
        // Bits may lie past minLength (they read as 0), and axes past it make the report too short anyway.
        #expect(Self.error([["id": 2, "bits": [["key": "a", "byte": 9, "bit": 0]]]]) == nil)
        // The built-in recipes keep loading.
        #expect(BuiltInDevices.enterprise.input != nil && BuiltInDevices.wireless.input != nil)
    }
}
