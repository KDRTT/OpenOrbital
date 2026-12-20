// swift-tools-version:6.0
// The Moon Excavator demo: two SpaceMice drive a simulated excavator. Self-contained: no dependency on Open Orbital's package.
import PackageDescription

let package = Package(
    name: "Excavator",
    platforms: [.macOS(.v13)],
    targets: [
        // Everything that can be tested without a window: the stream client, the hands, the machine and the task.
        .target(name: "ExcavatorCore"),
        // The Mac app: window, 3D scene, HUD and keyboard.
        .executableTarget(name: "Excavator", dependencies: ["ExcavatorCore"]),
        .testTarget(name: "ExcavatorCoreTests", dependencies: ["ExcavatorCore"]),
    ]
)
