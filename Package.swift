// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "C3NavKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .visionOS(.v1),
    ],
    products: [
        // The SwiftUI indoor map component. Re-exports C3NavCore, so apps only need
        // `import C3NavKit`.
        .library(name: "C3NavKit", targets: ["C3NavKit"]),
        // Models, API client, search and marker layout, without UI.
        .library(name: "C3NavCore", targets: ["C3NavCore"]),
    ],
    targets: [
        .target(name: "C3NavCore"),
        .target(name: "C3NavKit", dependencies: ["C3NavCore"]),
        .testTarget(name: "C3NavCoreTests", dependencies: ["C3NavCore"]),
        .testTarget(name: "C3NavKitTests", dependencies: ["C3NavCore", "C3NavKit"]),
    ]
)
