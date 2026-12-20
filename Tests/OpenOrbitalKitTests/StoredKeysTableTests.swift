import Testing
import Foundation
@testable import OpenOrbitalCore

/// `OpenOrbital --print-stored-keys`: the table it prints comes from `StoredKeys` and nothing else.
struct StoredKeysTableTests {
    @Test func theStoredKeysTableListsEveryEntry() {
        let lines = StoredKeys.printedTable()
        #expect(lines.count == StoredKeys.all.count + 1)
        #expect(lines[0].hasPrefix("pattern") && lines[0].hasSuffix("meaning"))
        for (line, entry) in zip(lines.dropFirst(), StoredKeys.all) {
            #expect(line.hasPrefix(entry.pattern + " ") && line.hasSuffix(entry.meaning) && line.contains(" \(entry.type.rawValue) "))
        }
        #expect(lines.contains { $0.hasPrefix("recipes.approved ") && $0.contains(" recipes ") })
        #expect(lines.contains { $0.hasPrefix("layout.<device>.<layout> ") && $0.contains(" device ") })
        #expect(Set(StoredKeys.all.map(StoredKeys.groupName(of:))) == ["general", "device", "blocks", "recipes"])
    }
}
