// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VisualRouter",
    platforms: [.macOS("14.2")],
    products: [
        .library(name: "VisualRouterCore", targets: ["VisualRouterCore"]),
        .library(name: "VisualRouterPlatform", targets: ["VisualRouterPlatform"]),
        .library(name: "VisualRouterPipeline", targets: ["VisualRouterPipeline"]),
        .library(name: "VisualRouterOutput", targets: ["VisualRouterOutput"]),
        .library(name: "VisualRouterRecord", targets: ["VisualRouterRecord"]),
        .library(name: "VisualRouterUI", targets: ["VisualRouterUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
    ],
    targets: [
        // ── Production ──
        .target(
            name: "VisualRouterCore",
            dependencies: [
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),
        .target(
            name: "VisualRouterPlatform",
            dependencies: ["VisualRouterCore"]
        ),
        .target(
            name: "VisualRouterPipeline",
            dependencies: [
                "VisualRouterCore",
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),
        .target(
            name: "VisualRouterOutput",
            dependencies: [
                "VisualRouterCore",
                "VisualRouterPipeline",
            ]
        ),
        .target(
            name: "VisualRouterRecord",
            dependencies: [
                "VisualRouterCore",
                "VisualRouterPipeline",
            ]
        ),
        .target(
            name: "VisualRouterUI",
            dependencies: [
                "VisualRouterCore",
                "VisualRouterPipeline",
            ]
        ),

        // ── Tests ──
        .testTarget(
            name: "VisualRouterCoreTests",
            dependencies: ["VisualRouterCore", "VisualRouterPipeline"]
        ),
        .testTarget(
            name: "VisualRouterPipelineTests",
            dependencies: ["VisualRouterPipeline", "VisualRouterCore"]
        ),
        .testTarget(
            name: "VisualRouterPlatformTests",
            dependencies: ["VisualRouterPlatform", "VisualRouterCore"]
        ),
    ]
)
