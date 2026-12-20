import Testing
import Foundation
@testable import OpenOrbitalKit

/// Stage 4, task 3: a key's own label is drawn instead of its action's text.
struct KeyLabelTests {
    func frame(_ block: Block) -> [UInt16] {
        var state = ScreenState()
        state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: [block])
        return ScreenRenderer.render(state)
    }

    @Test func aKeysOwnLabelReplacesTheActionsText() {
        let plain = Block.action(.keystroke("cmd+b", .frontApp), key: 4)
        var labelled = plain; labelled.labels = [4: "Build"]
        var same = plain; same.labels = [4: "cmd+b"]                              // the action's own text, as a label
        #expect(frame(labelled) != frame(plain))
        #expect(frame(same) == frame(plain))
    }
}
