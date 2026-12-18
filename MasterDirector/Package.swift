// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MasterDirector",
    platforms: [.macOS("14.2")],
    products: [
        .library(name: "MasterDirectorConduits", targets: ["MasterDirectorConduits"]),
        .library(name: "MasterDirectorClock", targets: ["MasterDirectorClock"]),
        .library(name: "MasterDirectorEngine", targets: ["MasterDirectorEngine"]),
        .library(name: "MasterDirectorUI", targets: ["MasterDirectorUI"]),
    ],
    dependencies: [
        .package(path: "../AudioRouter"),
        .package(path: "../VisualRouter"),
        .package(path: "../ControlRouter"),
        .package(path: "../StreamRouter"),
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
    ],
    targets: [
        // ── 1. Zero-Copy & Inter-Engine Conduits ──
        .target(
            name: "MasterDirectorConduits",
            dependencies: [
                .product(name: "AudioRouterCore", package: "AudioRouter"),
                .product(name: "AudioRouterAudio", package: "AudioRouter"),
                .product(name: "VisualRouterCore", package: "VisualRouter"),
                .product(name: "VisualRouterPipeline", package: "VisualRouter"),
                .product(name: "ControlRouterCore", package: "ControlRouter"),
                .product(name: "ControlRouterKernel", package: "ControlRouter"),
                .product(name: "ControlRouterModulation", package: "ControlRouter"),
                .product(name: "StreamRouterCore", package: "StreamRouter"),
                .product(name: "StreamRouterCodec", package: "StreamRouter"),
                .product(name: "StreamRouterTransport", package: "StreamRouter"),
                .product(name: "StreamRouterSync", package: "StreamRouter"),
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),

        // ── 2. Unified Master Clock & Lip-Sync Servo ──
        .target(
            name: "MasterDirectorClock",
            dependencies: [
                "MasterDirectorConduits",
                .product(name: "AudioRouterCore", package: "AudioRouter"),
                .product(name: "StreamRouterCore", package: "StreamRouter"),
                .product(name: "StreamRouterSync", package: "StreamRouter"),
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),

        // ── 3. Master Orchestrator Engine & Telemetry ──
        .target(
            name: "MasterDirectorEngine",
            dependencies: [
                "MasterDirectorConduits",
                "MasterDirectorClock",
                .product(name: "AudioRouterCore", package: "AudioRouter"),
                .product(name: "AudioRouterAudio", package: "AudioRouter"),
                .product(name: "VisualRouterCore", package: "VisualRouter"),
                .product(name: "VisualRouterPipeline", package: "VisualRouter"),
                .product(name: "ControlRouterCore", package: "ControlRouter"),
                .product(name: "ControlRouterKernel", package: "ControlRouter"),
                .product(name: "ControlRouterModulation", package: "ControlRouter"),
                .product(name: "StreamRouterCore", package: "StreamRouter"),
                .product(name: "StreamRouterCodec", package: "StreamRouter"),
                .product(name: "StreamRouterTransport", package: "StreamRouter"),
                .product(name: "StreamRouterSync", package: "StreamRouter"),
            ]
        ),

        // ── 4. Carrier-Grade Master Studio Cockpit UI ──
        .target(
            name: "MasterDirectorUI",
            dependencies: [
                "MasterDirectorEngine",
                "MasterDirectorConduits",
                "MasterDirectorClock",
                .product(name: "AudioRouterCore", package: "AudioRouter"),
                .product(name: "VisualRouterCore", package: "VisualRouter"),
                .product(name: "ControlRouterCore", package: "ControlRouter"),
                .product(name: "StreamRouterCore", package: "StreamRouter"),
            ]
        ),

        // ── 5. End-to-End Integration & Stress Tests ──
        .testTarget(
            name: "MasterDirectorTests",
            dependencies: [
                "MasterDirectorEngine",
                "MasterDirectorConduits",
                "MasterDirectorClock",
                .product(name: "AudioRouterCore", package: "AudioRouter"),
                .product(name: "AudioRouterAudio", package: "AudioRouter"),
                .product(name: "VisualRouterCore", package: "VisualRouter"),
                .product(name: "VisualRouterPipeline", package: "VisualRouter"),
                .product(name: "ControlRouterCore", package: "ControlRouter"),
                .product(name: "ControlRouterKernel", package: "ControlRouter"),
                .product(name: "ControlRouterModulation", package: "ControlRouter"),
                .product(name: "StreamRouterCore", package: "StreamRouter"),
                .product(name: "StreamRouterCodec", package: "StreamRouter"),
                .product(name: "StreamRouterTransport", package: "StreamRouter"),
                .product(name: "StreamRouterSync", package: "StreamRouter"),
            ]
        ),

        // ── 6. Turnkey Production CLI & Interactive Studio Runner ──
        .executableTarget(
            name: "MasterDirectorCLI",
            dependencies: [
                "MasterDirectorEngine",
                "MasterDirectorConduits",
                "MasterDirectorClock",
                .product(name: "AudioRouterCore", package: "AudioRouter"),
                .product(name: "VisualRouterCore", package: "VisualRouter"),
                .product(name: "ControlRouterCore", package: "ControlRouter"),
                .product(name: "StreamRouterCore", package: "StreamRouter"),
            ]
        ),

        // ── 7. Carrier-Grade Native macOS Studio Application Target ──
        .executableTarget(
            name: "MasterDirectorApp",
            dependencies: [
                "MasterDirectorUI",
                "MasterDirectorEngine",
                "MasterDirectorConduits",
                "MasterDirectorClock",
                .product(name: "AudioRouterCore", package: "AudioRouter"),
                .product(name: "VisualRouterCore", package: "VisualRouter"),
                .product(name: "ControlRouterCore", package: "ControlRouter"),
                .product(name: "StreamRouterCore", package: "StreamRouter"),
            ]
        ),
    ]
)
