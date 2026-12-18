// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ControlRouter",
    platforms: [.macOS("14.2")],
    products: [
        .library(name: "ControlRouterCore", targets: ["ControlRouterCore"]),
        .library(name: "ControlRouterPlatform", targets: ["ControlRouterPlatform"]),
        .library(name: "ControlRouterKernel", targets: ["ControlRouterKernel"]),
        .library(name: "ControlRouterModulation", targets: ["ControlRouterModulation"]),
        .library(name: "ControlRouterUI", targets: ["ControlRouterUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
    ],
    targets: [
        // ── 1. Core Domain Contracts ──
        .target(
            name: "ControlRouterCore",
            dependencies: [
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),

        // ── 2. Low-Level Hardware Interception ──
        .target(
            name: "ControlRouterPlatform",
            dependencies: [
                "ControlRouterCore",
            ]
        ),

        // ── 3. Surgical Conditioning & Ballistics Kernel ──
        .target(
            name: "ControlRouterKernel",
            dependencies: [
                "ControlRouterCore",
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        ),

        // ── 4. Modulation Matrix & Hardware Feedback ──
        .target(
            name: "ControlRouterModulation",
            dependencies: [
                "ControlRouterCore",
                "ControlRouterKernel",
                "ControlRouterPlatform",
            ]
        ),

        // ── 5. SwiftUI Matrix Patchbay & Curve HUD ──
        .target(
            name: "ControlRouterUI",
            dependencies: [
                "ControlRouterCore",
                "ControlRouterKernel",
                "ControlRouterModulation",
            ]
        ),

        // ── 6. Automated Unit & Stress Tests ──
        .testTarget(
            name: "ControlRouterTests",
            dependencies: [
                "ControlRouterCore",
                "ControlRouterKernel",
                "ControlRouterPlatform",
                "ControlRouterModulation",
            ]
        ),
    ]
)
