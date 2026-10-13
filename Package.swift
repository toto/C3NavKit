// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "C3NavKit",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
        .visionOS(.v26),
    ],
    products: [
        // The SwiftUI indoor map component. Re-exports C3NavCore, so apps only need
        // `import C3NavKit`.
        .library(name: "C3NavKit", targets: ["C3NavKit"]),
        // Models, API client, search and marker layout, without UI.
        .library(name: "C3NavCore", targets: ["C3NavCore"]),
    ],
    targets: [
        .target(name: "C3NavCore", resources: [.process("Resources")]),
        .target(name: "C3NavKit", dependencies: ["C3NavCore"], resources: [.process("Resources")]),
        // A fake c3nav server for tests. Not part of any product.
        .target(name: "C3NavTestSupport", dependencies: ["C3NavCore"], path: "Tests/C3NavTestSupport", resources: [.copy("Routing")]),
        .testTarget(name: "C3NavCoreTests", dependencies: ["C3NavCore", "C3NavTestSupport"]),
        .testTarget(name: "C3NavKitTests", dependencies: ["C3NavCore", "C3NavKit", "C3NavTestSupport"]),
    ]
)
