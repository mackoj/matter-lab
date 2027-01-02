// swift-tools-version: 6.2
import PackageDescription

// Everything the app does is here, where it can be tested without a simulator. `App/` only opens the window.
let package = Package(
    name: "matter-lab",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "LabFeature", targets: ["LabFeature"]),
        // A lamp to try the app without a real one: `swift run lab-light`.
        .executable(name: "lab-light", targets: ["lab-light"]),
    ],
    dependencies: [
        .package(url: "https://github.com/mackoj/swift-matter", .upToNextMinor(from: "0.7.0")),
        // Only for the Mac, which lets AI agents use the devices.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.106.0"),
    ],
    targets: [
        .target(
            name: "LabFeature",
            dependencies: [
                .product(name: "Matter", package: "swift-matter"),
                .product(name: "MatterClusters", package: "swift-matter"),
                .product(name: "MatterNIO", package: "swift-matter"),
                .product(name: "MCP", package: "swift-sdk", condition: .when(platforms: [.macOS])),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: [.macOS])),
                .product(name: "NIOHTTP1", package: "swift-nio", condition: .when(platforms: [.macOS])),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: [.macOS])),
            ],
            swiftSettings: strictSettings),
        .executableTarget(
            name: "lab-light",
            dependencies: [
                .product(name: "Matter", package: "swift-matter"),
                .product(name: "MatterNIO", package: "swift-matter"),
                .product(name: "MatterTestCredentials", package: "swift-matter"),
                .product(name: "MatterTesting", package: "swift-matter"),
            ],
            swiftSettings: strictSettings),
        .testTarget(
            name: "LabFeatureTests",
            dependencies: [
                "LabFeature",
                .product(name: "Matter", package: "swift-matter"),
                .product(name: "MatterNIO", package: "swift-matter"),
                .product(name: "MatterTestCredentials", package: "swift-matter"),
                .product(name: "MatterTesting", package: "swift-matter"),
                .product(name: "MCP", package: "swift-sdk", condition: .when(platforms: [.macOS])),
            ],
            swiftSettings: strictSettings),
    ],
    swiftLanguageModes: [.v6]
)

var strictSettings: [SwiftSetting] {
    [
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
