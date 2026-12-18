# AudioRouter 🎛️

[![macOS](https://img.shields.io/badge/macOS-14.2%2B%20Sonoma%20%7C%2015%2B%20Sequoia-black?logo=apple)](https://www.apple.com/macos/)
[![Apple Silicon](https://img.shields.io/badge/Architecture-Apple%20Silicon%20(M1--M4)-orange)](https://apple.com)
[![Swift](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift)](https://swift.org)
[![Driverless](https://img.shields.io/badge/Driverless-100%25%20Core%20Audio-green)](https://developer.apple.com/documentation/coreaudio)
[![Security](https://img.shields.io/badge/Hardened%20Runtime-Audited-blue)](https://developer.apple.com/documentation/security/hardened_runtime)
[![Tests](https://img.shields.io/badge/Tests-199%20Passed%20(Mock%2BIntegration)-brightgreen)](https://github.com/audiorouter/audiorouter)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

> **Modern, ultra-low-latency, per-application audio routing for macOS.**  
> Built **100% driverless** using native Core Audio process taps (`AudioHardwareCreateProcessTap`) and aggregate devices.  
> **Zero kernel extensions (`.kext`). Zero DriverKit extensions (`.dext`). Zero root daemons.**

---

## Overview

AudioRouter gives you complete control over your macOS audio pipeline. Route audio from individual desktop applications (Spotify, Safari, Logic, Zoom, etc.) to any output device (Built-in speakers, AirPods, Bluetooth headphones, USB DACs, Multi-channel studio interfaces, or HDMI displays) with independent volume faders, mute controls, decibel metering, visual node-graph routing, and automation.

Unlike legacy solutions, AudioRouter operates **strictly in user space** leveraging macOS 14.2+ native Core Audio process taps, eliminating system instability, kernel panics, and the need to disable System Integrity Protection (SIP).

---

## Key Features

- 🎧 **Per-Application Process Routing**: Capture and isolate audio at the individual process level without intercepting unwanted system sounds.
- 🔀 **1→N Fan-Out & N→1 Mix-In**: Send a single source (e.g., Spotify) to multiple outputs simultaneously (e.g., Headphones + Stream Mix), or combine multiple apps into a single target with deterministic mixing.
- 🎚️ **Mixer UI**: Hardware-grade channel strips with floating-point volume faders, stereo peak meters, solo/mute toggles, and decoupled 30 Hz telemetry.
- 🕸️ **Graph Routing UI**: Visual node-and-cable routing matrix with drag-and-drop Bezier cables, Cartesian layout separation, and instant visual edge validation.
- 🧭 **Safari Web Extension Companion**: Distinguishes audio across individual browser tabs with granular metadata while strictly respecting privacy (zero DOM scraping, zero URL telemetry, zero audio data leaves the OS).
- 🔄 **Profiles & Automation**: Save and transactionally switch complete routing topologies (`⌘P`). Automatic auto-rearming on Bluetooth reconnects, USB hotplugs, and system sleep/wake.
- 🛡️ **Zero-Leak Hardening**: Verified under simulated test harness conditions across rapid lifecycle transitions and continuous soak testing ($\beta_1 \le 0.05\,\text{KB/s}$ OLS slope; real physical hardware and 24-hour soak validation ongoing in M18.5), and zero Mach port/file descriptor leaks in unit testing.
- 🔒 **Privacy & Diagnostics**: Tiered diagnostic bundle generation with automated redaction of usernames, process names, and system serials.

---

## Architectural Signal Flow

```mermaid
graph TD
    subgraph UserSpaceApplications ["Applications (macOS User Space)"]
        App1["Spotify / Music (PID 1024)"]
        App2["Safari Web Content (PID 2048)"]
        App3["DAW / Video Player (PID 4096)"]
    end

    subgraph NativeCoreAudio ["macOS Core Audio HAL (Driverless)"]
        Tap1["AudioHardwareCreateProcessTap (App1)"]
        Tap2["AudioHardwareCreateProcessTap (App2)"]
        Tap3["AudioHardwareCreateProcessTap (App3)"]
    end

    subgraph AudioRouterEngine ["AudioRouter Engine & DSP Pipeline"]
        Matrix["Routing Matrix (Non-blocking Ring Buffers)"]
        SRC["Sample Rate Converter & Clock Resynchronizer"]
        Faders["Atomic Volume Faders & Peak Metering"]
    end

    subgraph HardwareOutputs ["Hardware Outputs"]
        Out1["AirPods Pro / Bluetooth (AAC 48 kHz)"]
        Out2["USB Studio Interface (24-bit 96 kHz)"]
        Out3["Built-In Retina Speakers (44.1 kHz)"]
    end

    App1 --> Tap1
    App2 --> Tap2
    App3 --> Tap3

    Tap1 --> Matrix
    Tap2 --> Matrix
    Tap3 --> Matrix

    Matrix --> Faders
    Faders --> SRC

    SRC --> Out1
    SRC --> Out2
    SRC --> Out3
```

---

## System Requirements

| Component | Minimum Specification | Recommended |
| :--- | :--- | :--- |
| **Architecture** | Apple Silicon (M1, M2, M3, M4) | M1 Pro / M2 / M3 / M4 |
| **Operating System** | macOS 14.2 Sonoma | macOS 14.5+ or macOS 15+ Sequoia |
| **Permissions** | Screen & System Audio Recording, Microphone | Standard user permissions |
| **System Integrity Protection (SIP)** | **Enabled (Default)** | **Enabled (Never requires disabling SIP)** |

---

## Installation

### Method 1: Drag-and-Drop Disk Image (Recommended)

1. Download the latest release disk image: [`AudioRouter-1.0.0.dmg`](dist/AudioRouter-1.0.0.dmg).
2. Open the DMG and drag `AudioRouter.app` into `/Applications`.
3. Launch `AudioRouter` from `/Applications` or Spotlight (`⌘Space`).
4. Follow the first-launch onboarding guide to grant macOS **Screen & System Audio Recording** authorization (required by Core Audio process taps).

### Method 2: Building from Source

```bash
# Clone the repository
git clone https://github.com/audiorouter/audiorouter.git
cd audiorouter

# Run complete test verification (199 tests across 51 suites)
swift test

# Build and package the production DMG
./AudioRouter/scripts/build_dist.sh

# The signed release app and DMG will be in:
# - build/release/AudioRouter.app
# - dist/AudioRouter-1.0.0.dmg
```

---

## Command Line Interface (CLI)

AudioRouter ships with a standalone CLI binary (`AudioRouterCLI`) for terminal automation and headless servers:

```bash
# List all active audio hardware and discoverable processes
audiorouter list

# Create a route from Spotify to AirPods Pro
audiorouter route create --from "com.spotify.client" --to "AirPods Pro"

# Set route gain to -6.0 dB
audiorouter route volume --id "route-1" --gain -6.0

# Mute/unmute route
audiorouter route mute --id "route-1" --toggle

# Export diagnostic bundle with automatic privacy redaction
audiorouter diagnostics export --output ~/Desktop/audiorouter-diag.json
```

---

## Verification & Test Provenance

AudioRouter's reliability is verified through a cumulative 199-test regression and acceptance ledger:

```text
Phase      Scope                                  Suites   Tests    Status
──────────────────────────────────────────────────────────────────────────
M6–M10    Core Audio Hardening & Real-Time Safety     8      24     ✅ PASS
M11       Core API Facade & Contracts                 2       8     ✅ PASS
M12       Mixer UI & Telemetry Isolation              4      25     ✅ PASS
M13       Graph Routing UI & Viewport Engine          5      22     ✅ PASS
M14       Safari Integration & Granular Tab Taps      4      20     ✅ PASS
M15       Profiles, Persistence & Automation          4      20     ✅ PASS
M16       Production Hardening & Diagnostics          6      24     ✅ PASS
M17       Packaging, Code Signing & Distribution      6      21     ✅ PASS
M18       Release Candidate Real-World Validation    10      25     ✅ PASS
M19       Production Release Acceptance & Smoke       2      10     ✅ PASS
──────────────────────────────────────────────────────────────────────────
TOTAL     Cumulative Ledger                          51     199     ✅ 100% PASS
```

---

## Security & Privacy Commitment

- **Zero Kernel Extensions**: We believe audio tools have no business in ring-0 kernel space. AudioRouter is 100% user space.
- **Hardened Runtime**: Signed with Apple Hardened Runtime, audited with zero development debugging entitlements (`get-task-allow` absent).
- **Safari Privacy Boundary**: The AudioRouter Safari Companion extracts **only** tab identifiers and titles for distinguishability. It possesses **zero DOM access, zero page content inspection, zero URL tracking, and transmits zero audio data**.
- **Privacy Redactor**: Built-in diagnostics scrub PII, usernames, machine serials, and process arguments before diagnostic logs are exported.

---

## Contributing

We welcome community contributions! Please read our [Contributing Guidelines](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md) before submitting pull requests.

---

## License

AudioRouter is open-source software licensed under the [MIT License](LICENSE).
