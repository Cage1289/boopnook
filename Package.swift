// swift-tools-version:6.0
import PackageDescription

// `scripts/build.sh --toolchain swiftc` compiles the same targets in the same
// order without SwiftPM. Keep TARGETS in that script in step with this file.
let hooks: [SwiftSetting] = [.define("RIM_DEBUG_HOOKS", .when(configuration: .debug))]

let package = Package(
    name: "Rim",
    platforms: [.macOS(.v14)],
    targets: [
        // The realtime audio path, in C.
        .target(name: "RimRealtime", linkerSettings: [.linkedFramework("CoreAudio")]),
        .target(name: "RimCore", swiftSettings: hooks),
        .target(name: "RimModules", dependencies: ["RimCore"], swiftSettings: hooks),
        .target(name: "RimSystem", dependencies: ["RimCore", "RimModules", "RimRealtime"], swiftSettings: hooks),
        .target(name: "RimShells", dependencies: ["RimCore", "RimModules", "RimSystem"], swiftSettings: hooks),
        .executableTarget(name: "Rim", dependencies: ["RimCore", "RimModules", "RimSystem", "RimShells"], swiftSettings: hooks),
        .target(name: "TestSupport", dependencies: ["RimCore"], path: "Tests/TestSupport"),
        .testTarget(name: "RimCoreTests", dependencies: ["RimCore", "TestSupport"]),
        .testTarget(name: "RimModulesTests", dependencies: ["RimCore", "RimModules", "RimRealtime", "TestSupport"]),
    ]
)
