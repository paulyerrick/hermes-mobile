// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HermesKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v14),
    ],
    products: [
        .library(name: "HermesKit", targets: ["HermesKit"]),
    ],
    targets: [
        .target(
            name: "HermesKit",
            path: "Sources/HermesKit"
        ),
        .testTarget(
            name: "HermesKitTests",
            dependencies: ["HermesKit"],
            path: "Tests/HermesKitTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
