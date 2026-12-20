import Foundation
import Testing
@testable import OpenOrbitalBridge

@Suite struct LineFramerTests {
    private func lines(_ chunks: [String], max: Int) -> (lines: [String], whole: Bool) {
        var framer = LineFramer(maxLine: max), out: [String] = [], whole = true
        for chunk in chunks { whole = framer.feed(Data(chunk.utf8)) { out.append(String(decoding: $0, as: UTF8.self)) } && whole }
        return (out, whole)
    }

    @Test func linesAreCutWhereverTheChunksEnd() {
        #expect(lines(["a\nb", "c\n\n", "d"], max: 10) == (["a", "bc"], true))
        let text = "first\nsecond line\nthird\n"
        for cut in 0...text.utf8.count {
            let head = String(decoding: Data(text.utf8).prefix(cut), as: UTF8.self), tail = String(decoding: Data(text.utf8).dropFirst(cut), as: UTF8.self)
            #expect(lines([head, tail], max: 11) == (["first", "second line", "third"], true), "\(cut)")
        }
    }

    @Test func aLineMayBeExactlyTheLimitAndNotOneByteMore() {
        #expect(lines(["12345\n"], max: 5) == (["12345"], true))
        #expect(lines(["ok\n123456\nnever\n"], max: 5) == (["ok"], false))
        #expect(lines(["123", "456"], max: 5) == ([], false), "a line is refused while it grows, not when it ends")
    }

    @Test func afterATooLongLineNothingIsTakenOrHeld() {
        var framer = LineFramer(maxLine: 4)
        #expect(!framer.feed(Data("12345".utf8)) { _ in Issue.record("no line") })
        #expect(framer.overflowed && framer.pendingBytes == 0)
        #expect(!framer.feed(Data("\nok\n".utf8)) { _ in Issue.record("no line") })
    }
}
