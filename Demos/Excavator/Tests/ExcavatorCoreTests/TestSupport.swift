import Foundation
@testable import ExcavatorCore

/// An upright pod on the ground where the first pod lay before the rack: the tests of grips, landing and pushing use it.
let groundStart = Point3(0, Pod.height / 2, -9)

extension CargoTask {
    /// All three pods on the ground (the first at `groundStart`, the second at (−2, −15), the third behind the rock).
    static func onTheGround() -> CargoTask {
        var t = CargoTask()
        for (i, p) in [groundStart, Point3(-2, Pod.height / 2, -15), CargoTask.starts[2]].enumerated() {
            t.pods[i] = Pod(position: p, state: .ground)
        }
        return t
    }
}

extension Site {
    /// A site with all three pods on the ground.
    static func grounded() -> Site {
        var s = Site()
        s.replaceTask(.onTheGround())
        return s
    }
}
