// swift-tools-version: 6.0
import PackageDescription

// Platform-independent logic for Relay. Kept free of Speech/Translation/UIKit
// so it builds and tests with `swift test` on a Mac.
let package = Package(
    name: "RelayCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "RelayCore", targets: ["RelayCore"]),
    ],
    targets: [
        .target(name: "RelayCore"),
        .testTarget(name: "RelayCoreTests", dependencies: ["RelayCore"]),
    ]
)
