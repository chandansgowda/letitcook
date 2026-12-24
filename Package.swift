// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "away",
    platforms: [.macOS(.v14)],
    targets: [
        // Rules only: no system calls, so everything here is unit tested.
        .target(name: "AwayCore"),
        // PROBE adds test-only commands. They must never ship: one posts clicks, which would
        // let any program borrow Away's permission.
        .executableTarget(name: "away", dependencies: ["AwayCore"], swiftSettings: [.define("PROBE", .when(configuration: .debug))]),
        .testTarget(name: "AwayCoreTests", dependencies: ["AwayCore"]),
    ]
)
