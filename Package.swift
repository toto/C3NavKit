// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "C3NavMap",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .visionOS(.v1),
    ],
    products: [
        // Models, API client and tile math. Foundation only, no UI.
        .library(name: "C3NavKit", targets: ["C3NavKit"]),
        // The SwiftUI indoor map component.
        .library(name: "C3NavMap", targets: ["C3NavMap"]),
    ],
    targets: [
        .target(name: "C3NavKit"),
        .target(name: "C3NavMap", dependencies: ["C3NavKit"]),
        .testTarget(name: "C3NavKitTests", dependencies: ["C3NavKit"]),
        .testTarget(name: "C3NavMapTests", dependencies: ["C3NavKit", "C3NavMap"]),
    ]
)
