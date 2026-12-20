import Foundation
import Testing
@testable import OpenOrbitalMCP

/// The server's own JSON reader and writer: strict, bounded, exact about numbers.
@Suite struct JSONValueTests {
    @Test func readsEveryKindOfValueAndKeepsKeyOrder() throws {
        let value = try JSONParser.parse(#"{"b":[1,-2.5e3,true,false,null],"a":"x\"\\\/\n\u00e9\ud83d\ude00"}"#)
        #expect(value.objectValue?.keys == ["b", "a"])
        #expect(value["b"] == [1, .number("-2.5e3"), true, false, nil])
        #expect(value["a"] == "x\"\\/\né😀")
    }

    @Test func numbersStayAsWritten() throws {
        let value = try JSONParser.parse(#"{"n":1.0,"m":10,"e":6.4e2}"#)
        #expect(value.serialized() == #"{"n":1.0,"m":10,"e":6.4e2}"#)
        #expect(value["n"]?.intValue == 1)
        #expect(value["e"]?.intValue == 640)
        #expect(JSONValue.number("2.5").intValue == nil)
    }

    @Test func refusesWhatIsNotStrictJSON() {
        for bad in ["", " ", "{", "{\"a\":1,}", "[1,]", "01", "1.", ".5", "+1", "-", "1e", "tru", "nulls", "'a'", "{a:1}",
                    "\"\u{01}\"", "\"\\x\"", "\"\\ud800\"", "\"\\udc00\"", "\"\\ud800\\u0041\"", "[1] 2", "/*c*/1", "NaN"] {
            #expect(throws: JSONParseError.self, "\(bad.debugDescription)") { try JSONParser.parse(bad) }
        }
        #expect(throws: JSONParseError.duplicateKey) { try JSONParser.parse(#"{"a":1,"a":1}"#) }
        #expect(throws: JSONParseError.notUTF8) { try JSONParser.parse(Data([0x22, 0xC3, 0x28, 0x22])) }
    }

    @Test func nestingIsBounded() throws {
        let ok = String(repeating: "[", count: 32) + String(repeating: "]", count: 32)
        #expect(throws: Never.self) { try JSONParser.parse(ok) }
        let deep = String(repeating: "[", count: 33) + String(repeating: "]", count: 33)
        #expect(throws: JSONParseError.tooDeep) { try JSONParser.parse(deep) }
        // Far deeper than any stack would take, refused at once.
        let hostile = String(repeating: "{\"a\":", count: 200_000)
        #expect(throws: JSONParseError.tooDeep) { try JSONParser.parse(hostile) }
    }

    @Test func writesOneLineWithControlsEscaped() {
        let text = JSONValue.string("a\nb\r\tc\u{0}\u{7F}\u{2028}\u{2029}<&>").serialized()
        #expect(text == #""a\nb\r\tc\u0000\u007f\u2028\u2029<&>""#)
        #expect(!text.contains("\n"))
        #expect(JSONValue.string("<&>").serialized(escapeMarkup: true) == #""\u003c\u0026\u003e""#)
    }

    @Test func roundTripsThroughFoundation() throws {
        let value: JSONValue = ["a": [1, "two", ["three": true]], "b": nil, "c": "é<>"]
        let foundation = try JSONSerialization.jsonObject(with: value.serializedData(escapeMarkup: true)) as? [String: Any]
        #expect(foundation?["c"] as? String == "é<>")
        #expect(try JSONParser.parse(value.serializedData(escapeMarkup: true)) == value)
    }
}
