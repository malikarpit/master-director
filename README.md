<div align="center">

# MasterDirector

**Modular macOS Swift 6 real-time routing suite unifying driverless Core Audio (`AudioRouter`), Metal visual pipelines (`VisualRouter`), hardware control conditioning (`ControlRouter`), multi-protocol streaming (`StreamRouter`), and a zero-copy master orchestrator (`MasterDirector`).**

[![MasterDirector CI (macOS 15 · Swift 6)](https://github.com/malikarpit/master-director/actions/workflows/ci.yml/badge.svg)](https://github.com/malikarpit/master-director/actions/workflows/ci.yml)
[![Interactive Architecture Lab](https://github.com/malikarpit/master-director/actions/workflows/pages.yml/badge.svg)](https://malikarpit.github.io/master-director/)
[![Release](https://img.shields.io/github/v/release/malikarpit/master-director?include_prereleases&color=38bdf8)](https://github.com/malikarpit/master-director/releases/tag/v0.4.0-beta)
[![Swift 6.0+](https://img.shields.io/badge/Swift-6.0%2B-F05138?logo=swift&logoColor=white)](MasterDirector/Package.swift)
[![macOS 14.2+ Apple Silicon](https://img.shields.io/badge/macOS-14.2%2B%20Apple%20Silicon-black?logo=apple)](MasterDirector/Package.swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

<br />

**[Interactive Architecture &amp; Clock Lab](https://malikarpit.github.io/master-director/)** &nbsp;&bull;&nbsp; **[Unified Topology](#unified-architecture)** &nbsp;&bull;&nbsp; **[Subsystem Maturity](#subsystem-maturity--ci-verification)** &nbsp;&bull;&nbsp; **[Build &amp; Test](#quick-start-build--test)** &nbsp;&bull;&nbsp; **[Known Limitations](#known-limitations--roadmap-to-v10)** &nbsp;&bull;&nbsp; **[Architecture Specs](docs/AUDIO_ROUTER_SYSTEM_ARCHITECTURE.md)**

</div>

---

## Overview

**MasterDirector** (`v0.4.0-beta`) is a **100% user-space, Swift 6 strict-concurrency** media routing architecture for macOS 14.2+ (Apple Silicon). Instead of relying on fragile kernel extensions (`.kext`) or DriverKit extensions (`.dext`), it builds directly on native Apple frameworks—**Core Audio Process Taps** (`AudioHardwareCreateProcessTap`), **ScreenCaptureKit**, **Metal**, **VideoToolbox**, and **Network.framework** (`NWListener`)—organized into **5 independently testable Swift packages** (`34,238` source LOC + `22,452` test LOC).

- **428 Automated Tests Passing on `macos-15` Swift 6.1.2 CI** across all 5 packages (`362` Swift Testing + `66` XCTest), plus **31 opt-in hardware & release-bundle acceptance tests** (`RUN_HARDWARE_TESTS=1` / `RUN_RELEASE_ARTIFACT_TESTS=1`).
- **4 Release Executables Built in CI:** `AudioRouterCLI`, `AudioRouterApp`, `MasterDirectorCLI`, and `MasterDirectorApp` compile cleanly under `-c release` with Swift 6 strict concurrency enabled.
- **Zero Kernel Extensions & Strict Privacy Boundaries:** SIP stays enabled; the companion MV3 `SafariExtension` requests only `"tabs"` permission (verified by automated security audit tests—zero DOM scraping, zero content scripts, loopback-only IPC).

---

## Unified Architecture

![MasterDirector 5-Package Unified Architecture](docs/assets/master_director_topology.svg)

```mermaid
flowchart TB
    subgraph SUBSYSTEMS["Four Domain Routing Packages (Swift 6 Strict Concurrency)"]
        AR["AudioRouter (Beta)<br/>Core Audio Process Taps · 1→N / N→1 Matrix<br/>Lock-Free Ring Buffers · SIMD DSP · Limiter"]
        VR["VisualRouter (Alpha)<br/>ScreenCaptureKit · CVPixelBuffer Zero-Copy<br/>Metal Pipeline · Multi-Format Recording"]
        CR["ControlRouter (Alpha)<br/>HID/MIDI Interception · Ballistics Kernel<br/>Rotary Integrator · Macro Sequencer"]
        SR["StreamRouter (Alpha)<br/>VideoToolbox Codecs · NDI / SRT / WebRTC / RTMP<br/>ABR Rate Control · FEC · Jitter Buffer"]
    end

    subgraph ORCH["MasterDirector Orchestrator Package"]
        CONDUITS["MasterDirectorConduits<br/>Zero-Copy Bridges &amp; Cross-Engine Modulation"]
        CLOCK["MasterDirectorClock<br/>Unified Master Clock &amp; Lip-Sync Servo"]
        REMOTE["MasterStudioRemoteServer<br/>Zero-Dep NWListener HTTP + 60Hz VU Console"]
        UI["MasterDirectorUI &amp; CLI<br/>SwiftUI Studio Cockpit &amp; Headless Runner"]
    end

    AR --> CONDUITS
    VR --> CONDUITS
    CR --> CONDUITS
    SR --> CONDUITS
    CONDUITS <--> CLOCK
    CONDUITS <--> REMOTE
    CLOCK --> UI
    REMOTE --> UI

    classDef audio fill:#064e3b,stroke:#34d399,color:#d1fae5
    classDef visual fill:#0c4a6e,stroke:#38bdf8,color:#e0f2fe
    classDef ctrl fill:#451a03,stroke:#f59e0b,color:#fef3c7
    classDef stream fill:#2e1065,stroke:#a78bfa,color:#ede9fe
    classDef orch fill:#1e293b,stroke:#94a3b8,color:#f1f5f9

    class AR audio
    class VR visual
    class CR ctrl
    class SR stream
    class CONDUITS,CLOCK,REMOTE,UI orch
```

---

## Subsystem Maturity & CI Verification

Every number below is empirically observed from GitHub Actions **`macos-15` ARM64 (Apple Swift `6.1.2`)** CI runs across all 5 packages:

![Verified macOS 15 Swift 6.1.2 CI Scorecard](docs/assets/verification_matrix.svg)

| Package / Component | Maturity | Source Files / LOC | CI Tests Passed | Release Binaries | Scope & Current Capabilities |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **[`AudioRouter/`](AudioRouter/)** | **Beta** | `141` / `21,777` | **`362`** *(+31 opt-in hw/DMG)* | `AudioRouterCLI`, `AudioRouterApp` | Driverless per-app Core Audio tap routing, 1→N / N→1 graph compiler, SIMD DSP, brickwall limiter, mock/deterministic runtime, SwiftUI Mixer & Graph views |
| **[`VisualRouter/`](VisualRouter/)** | **Alpha** | `35` / `4,245` | **`14 / 14`** | 6 Swift libraries | ScreenCaptureKit capture abstractions, zero-copy `CVPixelBuffer` Metal pipeline, `Sendable` `CIContext` screenshot capture, display enumerator |
| **[`ControlRouter/`](ControlRouter/)** | **Alpha** | `28` / `2,639` | **`17 / 17`** | 5 Swift libraries | HID/MIDI event interception, signal conditioner, ballistics kernel, rotary integrator, macro sequencer, thread-safe modulation matrix |
| **[`StreamRouter/`](StreamRouter/)** | **Alpha** | `22` / `2,705` | **`18 / 18`** | 5 Swift libraries | VideoToolbox encoder wrappers, NDI/SRT/WebRTC/RTMP/AES67 transport framing, ABR rate control, FEC, jitter buffer & A/V sync math |
| **[`MasterDirector/`](MasterDirector/)** | **Alpha** | `18` / `2,872` | **`17 / 17`** | `MasterDirectorCLI`, `MasterDirectorApp` | Cross-engine zero-copy conduits, unified master clock & lip-sync servo, embedded `NWListener` remote web touch console (`MasterStudioRemoteServer`), studio UI |
| **[`SafariExtension/`](SafariExtension/)** | **Beta** | `2` files | Covered in `AudioRouterAppTests` | MV3 WebExtension | Privacy-minimal tab-audio metadata companion (`tabs` permission only, zero DOM/page scripts, loopback-only JSON-RPC) |

---

## Quick Start (Build & Test)

### Prerequisites
- **macOS 14.2+ (Apple Silicon)** with **Xcode 16+ / Swift 6.0+** (`swift --version` ≥ `6.0`).
- **SIP stays enabled** (zero `.kext` / `.dext` installation).

### Run Tests Across All 5 Packages

```bash
git clone https://github.com/malikarpit/master-director.git
cd master-director

# Test each package independently (deterministic / mock suites — zero hardware required)
(cd AudioRouter    && swift test --parallel)
(cd ControlRouter  && swift test --parallel)
(cd VisualRouter   && swift test --parallel)
(cd StreamRouter   && swift test --parallel)
(cd MasterDirector && swift test --parallel)
```

### Build Release Executables

```bash
# AudioRouter CLI & macOS App
(cd AudioRouter && swift build -c release --product AudioRouterCLI && swift build -c release --product AudioRouterApp)

# MasterDirector Studio CLI & macOS App
(cd MasterDirector && swift build -c release --product MasterDirectorCLI && swift build -c release --product MasterDirectorApp)
```

### Opt-In Physical Hardware & Release Bundle Verification (Local Developer Mac Only)

Hardware-dependent Core Audio (`coreaudiod` crash recovery, sleep/wake re-arming, live 1→N / N→1 hardware taps, soak tests) and signed DMG tests are cleanly gated so headless CI stays deterministic. On a local Mac with **Screen & System Audio Recording** TCC permission granted:

```bash
cd AudioRouter
RUN_HARDWARE_TESTS=1 swift test
```

---

## Known Limitations & Roadmap to v1.0

This release is intentionally versioned **`v0.4.0-beta`** to reflect honest engineering maturity:

1. **Physical Hardware & Long-Duration Soak Validation:** `AudioRouter`'s 362 CI tests validate deterministic DSP math, graph compilation, simulated HAL failure/reconnection, and UI parity; full 24-hour multi-device physical Bluetooth/USB/DAC soak testing requires interactive macOS TCC permissions on physical hardware (`RUN_HARDWARE_TESTS=1`).
2. **Alpha Subsystem Hardware Integration:** `VisualRouter`, `ControlRouter`, `StreamRouter`, and `MasterDirector` compile cleanly under Swift 6 strict concurrency and pass all 66 unit/stress/network tests (including live loopback HTTP/telemetry dispatch via `MasterStudioRemoteServer`), while live external hardware capture (multi-camera Metal compositing, physical MIDI surfaces, live SRT/NDI ingest endpoints) remains under active integration toward `v1.0`.
3. **Code Signing & Apple Notarization:** `AudioRouter/scripts/notarize_release.sh` supports Apple Developer ID signing and notarization via environment variables (`APPLE_ID`, `NOTARY_PASSWORD`, `TEAM_ID`); pre-built notarized `.dmg` installers are deferred until the `v1.0` milestone.

---

## Architecture Specifications & Docs

Selected system specifications live in [`docs/`](docs/):

- [`docs/AUDIO_ROUTER_SYSTEM_ARCHITECTURE.md`](docs/AUDIO_ROUTER_SYSTEM_ARCHITECTURE.md) — Complete AudioRouter engine, DSP, graph, and safety architecture
- [`docs/07_System_Architecture.md`](docs/07_System_Architecture.md) — End-to-end layered system architecture
- [`docs/10_Audio_Architecture.md`](docs/10_Audio_Architecture.md) — Real-time lock-free audio thread & Core Audio HAL architecture
- [`docs/14_Graph_Model.md`](docs/14_Graph_Model.md) — Canonical routing graph, topology validation & revision monotonicity
- [`docs/28_Testing_Strategy.md`](docs/28_Testing_Strategy.md) — Deterministic simulation vs. physical hardware verification matrix

---

## Security, Contributing & License

- **Security & Contributing:** See [`SECURITY.md`](SECURITY.md), [`CONTRIBUTING.md`](CONTRIBUTING.md), and [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md).
- **License:** Released under the [MIT License](LICENSE).
