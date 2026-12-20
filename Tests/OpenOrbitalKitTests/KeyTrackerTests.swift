import Testing
import Foundation
@testable import OpenOrbitalKit

/// Report 28 and report 3 together give one down and one up per key (docs/history/PLAN-app-layouts.md, stage 3b, task 1).
struct KeyTrackerTests {
    /// Report 3 with these keys held (report id 3 as byte 0, five bytes).
    static func report3(_ keys: EnterpriseKey...) -> [UInt8] {
        var bytes: [UInt8] = [3, 0, 0, 0, 0]
        for key in keys { if let bit = key.report3Bit { bytes[bit.byte] |= 1 << bit.bit } }
        return bytes
    }

    static let shift = 25, lock = 27, fit = 2, enter = 36, key1 = 13, key11 = 77

    @Test func bitsAgreeWithTheMeasuredKeymap() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/enterprise-keymap.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let keys = try #require(json["keys"] as? [[String: Any]])
        #expect(keys.count == EnterpriseKey.allCodes.count)
        for entry in keys {
            let code = try #require(entry["code"] as? Int)
            let bits = try #require(entry["bits"] as? [String])
            let key = try #require(EnterpriseKey(code: code))
            #expect(EnterpriseKey.allCodes.contains(code))
            if let bit = key.report3Bit { #expect(bits == ["\(bit.byte).\(bit.bit)"], "\(key)") } else { #expect(bits.isEmpty, "\(key)") }
        }
    }

    @Test func report28AloneStillWorks() {
        var t = EnterpriseKeyTracker()
        #expect(t.report28(code: Self.key1) == [CodeChange(code: Self.key1, down: true)])
        #expect(t.report28(code: 0) == [CodeChange(code: Self.key1, down: false)])      // the release names the key
        #expect(t.report28(code: 0).isEmpty)
        #expect(t.report28(code: Self.shift) == [CodeChange(code: Self.shift, down: true)])
        // The same code again is a new press (as report 28 always was here), unless report 3 has the key.
        #expect(t.report28(code: Self.shift) == [CodeChange(code: Self.shift, down: false), CodeChange(code: Self.shift, down: true)])
        // Report 28 holds one key at a time: a new code rolls over.
        #expect(t.report28(code: Self.enter) == [CodeChange(code: Self.shift, down: false), CodeChange(code: Self.enter, down: true)])
    }

    @Test func eitherOrderGivesOneDownAndOneUp() {
        // Report 28 first, then report 3 (the first press of a session).
        var a = EnterpriseKeyTracker()
        var changes = a.report28(code: Self.fit) + a.report3(Self.report3(.fit)) + a.report28(code: 0) + a.report3(Self.report3())
        #expect(changes == [CodeChange(code: Self.fit, down: true), CodeChange(code: Self.fit, down: false)])
        // Report 3 first, then report 28.
        var b = EnterpriseKeyTracker()
        changes = b.report3(Self.report3(.fit)) + b.report28(code: Self.fit) + b.report3(Self.report3()) + b.report28(code: 0)
        #expect(changes == [CodeChange(code: Self.fit, down: true), CodeChange(code: Self.fit, down: false)])
        // Mixed: report 3 first on press, report 28 first on release.
        var c = EnterpriseKeyTracker()
        changes = c.report3(Self.report3(.fit)) + c.report28(code: Self.fit) + c.report28(code: 0) + c.report3(Self.report3())
        #expect(changes == [CodeChange(code: Self.fit, down: true), CodeChange(code: Self.fit, down: false)])
        #expect(c.held.isEmpty)
    }

    @Test func twoKeysHeldTogether() {
        var t = EnterpriseKeyTracker()
        var changes = t.report3(Self.report3(.shift)) + t.report28(code: Self.shift)
        #expect(changes == [CodeChange(code: Self.shift, down: true)])
        changes = t.report3(Self.report3(.shift, .lock)) + t.report28(code: Self.lock)
        #expect(changes == [CodeChange(code: Self.lock, down: true)])
        // Shift let go first: report 28 may say 0 or repeat a code; only report 3 decides.
        changes = t.report3(Self.report3(.lock)) + t.report28(code: 0)
        #expect(changes == [CodeChange(code: Self.shift, down: false)])
        changes = t.report3(Self.report3()) + t.report28(code: 0)
        #expect(changes == [CodeChange(code: Self.lock, down: false)])
        #expect(t.held.isEmpty)
    }

    @Test func keysWithoutABitComeFromReport28() {
        var t = EnterpriseKeyTracker()
        _ = t.report3(Self.report3(.shift)); _ = t.report28(code: Self.shift)
        // Enter has no bit: report 28 alone says it went down, and its release.
        var changes = t.report28(code: Self.enter) + t.report3(Self.report3(.shift))
        #expect(changes == [CodeChange(code: Self.enter, down: true)])
        changes = t.report28(code: 0)
        #expect(changes == [CodeChange(code: Self.enter, down: false)])
        #expect(t.held == [Self.shift])                                                // Shift is still down
        // Key 11 has no bit either, and rolls over from report 28's previous key.
        changes = t.report28(code: Self.key11) + t.report28(code: Self.enter)
        #expect(changes == [CodeChange(code: Self.key11, down: true), CodeChange(code: Self.key11, down: false),
                            CodeChange(code: Self.enter, down: true)])
    }

    @Test func oneReport3CanChangeSeveralKeys() {
        var t = EnterpriseKeyTracker()
        _ = t.report3(Self.report3(.display(1)))
        #expect(t.report3(Self.report3(.display(2), .esc)) == [
            CodeChange(code: Self.key1, down: false), CodeChange(code: 14, down: true), CodeChange(code: 23, down: true)])
        #expect(t.report3([3]).count == 2)                                             // a short report: nothing held
    }
}
