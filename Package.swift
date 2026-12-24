// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "letitcook",
    platforms: [.macOS(.v14)],
    targets: [
        // Rules only: no system calls, so everything here is unit tested.
        .target(name: "LetItCookCore"),
        // PROBE adds test-only commands. They must never ship: one posts clicks, which would
        // let any program borrow LetItCook's permission.
        .executableTarget(name: "letitcook", dependencies: ["LetItCookCore"], swiftSettings: [.define("PROBE", .when(configuration: .debug))]),
        .testTarget(name: "LetItCookCoreTests", dependencies: ["LetItCookCore"]),
    ]
)
