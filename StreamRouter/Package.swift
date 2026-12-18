// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StreamRouter",
    platforms: [.macOS("14.2")],
    products: [
        .library(name: "StreamRouterCore", targets: ["StreamRouterCore"]),
        .library(name: "StreamRouterCodec", targets: ["StreamRouterCodec"]),
        .library(name: "StreamRouterTransport", targets: ["StreamRouterTransport"]),
        .library(name: "StreamRouterSync", targets: ["StreamRouterSync"]),
        .library(name: "StreamRouterUI", targets: ["StreamRouterUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
    ],
    targets: [
        // ── 1. Core Domain Contracts ──
        .target(
            name: "StreamRouterCore",
            dependencies: [
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),

        // ── 2. Hardware-Accelerated VideoToolbox & Audio Codecs ──
        .target(
            name: "StreamRouterCodec",
            dependencies: [
                "StreamRouterCore",
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),

        // ── 3. Multi-Protocol Network Transport (NDI, SRT, WebRTC, RTMP, AES67) ──
        .target(
            name: "StreamRouterTransport",
            dependencies: [
                "StreamRouterCore",
                "StreamRouterCodec",
            ]
        ),

        // ── 4. Clock Sync, Jitter Buffers & Engine Orchestrator ──
        .target(
            name: "StreamRouterSync",
            dependencies: [
                "StreamRouterCore",
                "StreamRouterCodec",
                "StreamRouterTransport",
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),

        // ── 5. SwiftUI Broadcast Director Console ──
        .target(
            name: "StreamRouterUI",
            dependencies: [
                "StreamRouterCore",
                "StreamRouterCodec",
                "StreamRouterSync",
            ]
        ),

        // ── 6. Automated Unit & Integration Tests ──
        .testTarget(
            name: "StreamRouterTests",
            dependencies: [
                "StreamRouterCore",
                "StreamRouterCodec",
                "StreamRouterTransport",
                "StreamRouterSync",
            ]
        ),
    ]
)
