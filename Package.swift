// swift-tools-version: 6.3
import Foundation
import PackageDescription

// The 3Dconnexion Navlib framework is installed by the 3DxWare driver in
// /Library/Frameworks. It is weak-linked and never bundled (SDK rule).
let navlibFlags: [String] = ["-F/Library/Frameworks"]
// The driver bridge is a stub ONLY when OPENORBITAL_NO_NAVLIB is exactly 1 (CI, or a contributor without the driver:
// `OPENORBITAL_NO_NAVLIB=1 scripts/test.sh`). It is never chosen by looking at the Mac: a Mac without the driver and
// without the variable fails to build, and a release can't become a stub by accident. scripts/build.sh checks the
// finished binary and refuses a stub. Any other value (0, empty) is a real build. A test pins this rule.
let hasNavlib = ProcessInfo.processInfo.environment["OPENORBITAL_NO_NAVLIB"] != "1"

let package = Package(
    name: "OpenOrbital",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "OpenOrbital", targets: ["OpenOrbital"]),
        // The System Settings pane's code; scripts/build.sh wraps it into OpenOrbital.prefPane.
        .library(name: "OpenOrbitalPane", type: .dynamic, targets: ["OpenOrbitalPane"]),
        // The MCP helper; scripts/build.sh puts it in OpenOrbital.app/Contents/Helpers.
        .executable(name: "openorbital-mcp", targets: ["OpenOrbitalMCPHelper"]),
    ],
    targets: [
        // Objective-C++ bridge: the only code that includes 3Dconnexion headers.
        .target(
            name: "TDxNavlib",
            path: "Sources/TDxNavlib",
            publicHeadersPath: "include",
            cxxSettings: [.unsafeFlags(navlibFlags + ["-std=c++17"])] + (hasNavlib ? [] : [.define("OPENORBITAL_NO_NAVLIB")]),
            linkerSettings: [
                .unsafeFlags(hasNavlib ? navlibFlags + ["-Xlinker", "-weak_framework", "-Xlinker", "3DconnexionNavlib"] : []),
                .linkedFramework("Cocoa"),
            ]
        ),
        // Direct access to the device for own mode: screen over Apple's IOUSBHost, keys and cap over raw HID. No libusb.
        .target(
            name: "TDxDirect",
            path: "Sources/TDxDirect",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedFramework("IOKit"),
                .linkedFramework("IOUSBHost"),
                .linkedFramework("Foundation"),
            ]
        ),
        // Plain settings and device types, no device access: shared by the app and the System Settings pane.
        .target(
            name: "OpenOrbitalCore",
            path: "Sources/OpenOrbitalCore"
        ),
        // Drawing shared by the device screen and the settings (AppKit, no device): the built-in icon set (Lucide,
        // Resources/lucide-icons.json) and the built blocks, so the editor's preview is drawn by the device's code.
        .target(
            name: "OpenOrbitalDrawing",
            dependencies: ["OpenOrbitalCore"],
            path: "Sources/OpenOrbitalDrawing"
        ),
        // What the core providers supply as data (their default screens), for own mode and the settings alike.
        .target(
            name: "OpenOrbitalProviders",
            dependencies: ["OpenOrbitalCore"],
            path: "Sources/OpenOrbitalProviders"
        ),
        // The settings screens (SwiftUI), shown in the app's own window and in the System Settings pane.
        .target(
            name: "OpenOrbitalSettingsUI",
            dependencies: ["OpenOrbitalCore", "OpenOrbitalDrawing", "OpenOrbitalProviders"],
            path: "Sources/OpenOrbitalSettingsUI"
        ),
        // The System Settings pane (NSPreferencePane). UI only: it never touches a device.
        .target(
            name: "OpenOrbitalPane",
            dependencies: ["OpenOrbitalSettingsUI"],
            path: "Sources/OpenOrbitalPane",
            linkerSettings: [.linkedFramework("PreferencePanes")]
        ),
        // All logic: command catalogue, focus policy, session control, both routes, mode switching, setup checks.
        .target(
            name: "OpenOrbitalKit",
            dependencies: ["OpenOrbitalCore", "OpenOrbitalDrawing", "OpenOrbitalProviders", "OpenOrbitalBridge", "TDxNavlib", "TDxDirect"],
            path: "Sources/OpenOrbitalKit"
        ),
        // Thin app entry point (background agent, no window).
        .executableTarget(
            name: "OpenOrbital",
            dependencies: ["OpenOrbitalKit", "OpenOrbitalSettingsUI", "OpenOrbitalProviders", "OpenOrbitalBridge"],
            path: "Sources/OpenOrbital"
        ),
        // The Unix socket in the user's folder, for the MCP helper and stage F's stream: listener, lines, limits and the peer's
        // code signature. Foundation and Security only.
        .target(
            name: "OpenOrbitalBridge",
            path: "Sources/OpenOrbitalBridge"
        ),
        // The MCP server (docs/history/DESIGN-mcp.md): Foundation, Core and the bridge only, no AppKit, no device code, no third-party code.
        .target(
            name: "OpenOrbitalMCP",
            dependencies: ["OpenOrbitalCore", "OpenOrbitalBridge"],
            path: "Sources/OpenOrbitalMCP"
        ),
        // The helper executable, started by AI clients over stdio. MCPPackageTests pins its dependencies.
        .executableTarget(
            name: "OpenOrbitalMCPHelper",
            dependencies: ["OpenOrbitalMCP"],
            path: "Sources/openorbital-mcp"
        ),
        .testTarget(
            name: "OpenOrbitalBridgeTests",
            dependencies: ["OpenOrbitalBridge"],
            path: "Tests/OpenOrbitalBridgeTests"
        ),
        .testTarget(
            name: "OpenOrbitalMCPTests",
            dependencies: ["OpenOrbitalMCP", "OpenOrbitalCore", "OpenOrbitalDrawing"],
            path: "Tests/OpenOrbitalMCPTests"
        ),
        .testTarget(
            name: "OpenOrbitalKitTests",
            dependencies: ["OpenOrbitalKit", "OpenOrbitalCore", "OpenOrbitalDrawing", "OpenOrbitalSettingsUI", "OpenOrbitalProviders", "OpenOrbitalBridge"],
            path: "Tests/OpenOrbitalKitTests"
        ),
    ]
)
