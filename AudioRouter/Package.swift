// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioRouter",
    platforms: [.macOS("14.2")],
    products: [
        .library(name: "AudioRouterCore", targets: ["AudioRouterCore"]),
        .library(name: "AudioRouterPlatform", targets: ["AudioRouterPlatform"]),
        .library(name: "AudioRouterAudio", targets: ["AudioRouterAudio"]),
        .library(name: "AudioRouterDiagnostics", targets: ["AudioRouterDiagnostics"]),
        .library(name: "AudioRouterUI", targets: ["AudioRouterUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
    ],
    targets: [
        // ── Production ──
        .target(
            name: "AudioRouterCore",
            dependencies: [
                .product(name: "Atomics", package: "swift-atomics")
            ]
        ),
        .target(
            name: "AudioRouterDiagnostics",
            dependencies: ["AudioRouterCore"]
        ),
        .target(
            name: "AudioRouterPlatform",
            dependencies: ["AudioRouterCore"]
        ),
        .target(
            name: "AudioRouterAudio",
            dependencies: [
                "AudioRouterCore",
                "AudioRouterPlatform",
                "AudioRouterDiagnostics",
                .product(name: "Atomics", package: "swift-atomics")
            ]
        ),
        .target(
            name: "AudioRouterUI",
            dependencies: ["AudioRouterCore"]
        ),

        // ── Tests ──
        .testTarget(
            name: "AudioRouterCoreTests",
            dependencies: ["AudioRouterCore"]
        ),
        .testTarget(
            name: "AudioRouterPlatformTests",
            dependencies: ["AudioRouterPlatform", "AudioRouterCore", "AudioRouterAudio"]
        ),
        .testTarget(
            name: "AudioRouterAudioTests",
            dependencies: ["AudioRouterAudio", "AudioRouterCore", "AudioRouterDiagnostics"]
        ),

        .testTarget(
            name: "AudioRouterAppTests",
            dependencies: ["AudioRouterUI", "AudioRouterCore", "AudioRouterPlatform", "AudioRouterAudio", "AudioRouterDiagnostics"]
        ),
        .testTarget(
            name: "AudioRouterIntegrationTests",
            dependencies: ["AudioRouterAudio", "AudioRouterCore", "AudioRouterPlatform", "AudioRouterDiagnostics"]
        ),
        .testTarget(
            name: "AudioRouterHardwareTests",
            dependencies: ["AudioRouterAudio", "AudioRouterCore", "AudioRouterPlatform", "AudioRouterDiagnostics"]
        ),
        .testTarget(
            name: "AudioRouterSoakTests",
            dependencies: ["AudioRouterAudio", "AudioRouterCore", "AudioRouterPlatform", "AudioRouterDiagnostics"]
        ),

        // ── Executables ──
        .executableTarget(
            name: "AudioRouterCLI",
            dependencies: [
                "AudioRouterCore",
                "AudioRouterPlatform",
                "AudioRouterAudio",
                "AudioRouterDiagnostics",
            ]
        ),
        .executableTarget(
            name: "AudioRouterApp",
            dependencies: [
                "AudioRouterCore",
                "AudioRouterAudio",
                "AudioRouterUI",
                "AudioRouterDiagnostics",
            ]
        ),
    ]
)
