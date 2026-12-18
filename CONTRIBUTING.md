# Contributing to AudioRouter

Thank you for your interest in contributing to AudioRouter! We are dedicated to building a rock-solid, ultra-low-latency, driverless audio routing subsystem for macOS.

Please review this document before submitting issues or pull requests.

---

## Code of Conduct

All contributors are expected to adhere to our [Code of Conduct](CODE_OF_CONDUCT.md). Please report any violations to `security@audiorouter.app`.

---

## Architectural Invariants

Before writing code, understand the non-negotiable architectural principles that govern AudioRouter:

1. **Driverless Architecture (ADR-008)**:
   - All routing MUST be accomplished via native user-space Core Audio (`AudioHardwareCreateProcessTap` and aggregate device management).
   - No kernel extensions (`.kext`), DriverKit drivers (`.dext`), or root launch daemons.
2. **Real-Time Audio Safety**:
   - In Core Audio IO rendering callbacks: **Zero heap allocations (`malloc`, `new`, Swift reference type creation)**, **zero Objective-C runtime messaging**, **zero locks or blocking synchronization primitives (`os_unfair_lock`, `pthread_mutex`, `NSLock`)**, and **zero file/network I/O**.
   - Use pre-allocated atomic ring buffers and lock-free atomic parameter exchange (`AtomicRouteParameters`).
3. **Decoupled Telemetry**:
   - Audio meters and spectral data are sampled non-blockingly and dispatched at 30 Hz to UI view models. UI rendering must never block the audio pipeline.
4. **Safari Privacy Boundary**:
   - The companion Web Extension communicates solely via WebKit IPC. It must never inspect DOM content, scrape page text, record browsing history, or intercept raw audio buffers from the browser.
5. **Topological Invariance**:
   - Canonical routing intent ($G_{\text{canonical}}$) survives device disconnects, process restarts, sleep/wake, and HAL crashes without duplicating nodes or leaking handles.

---

## Development Setup

### Prerequisites
- macOS 14.2 Sonoma or later.
- Xcode 15.3 or later (Command Line Tools installed).
- Swift 5.10 or later.
- Apple Silicon Mac (M1–M4).

### Building Locally

```bash
# Clone the repository
git clone https://github.com/audiorouter/audiorouter.git
cd audiorouter

# Build CLI product
swift build --product AudioRouterCLI

# Build App product
swift build --product AudioRouterApp
```

### Running the Test Suite

AudioRouter maintains a strict zero-regression policy. All tests must pass before submitting a PR:

```bash
swift test
```

### Formatting Code

We use `swift-format` for code styling:

```bash
swift-format -i -r Sources Tests
```

---

## Pull Request Guidelines

1. **Fork and Branch**: Create a descriptive feature branch (e.g., `feat/airpods-fast-switch` or `fix/buffer-underrun`).
2. **Include Tests**: Every new feature or bug fix must be accompanied by automated unit or integration tests in `AudioRouterAppTests`.
3. **Preserve Legacy Tests**: Ensure all existing milestone suites (M6 through M19) remain 100% green.
4. **Commit Messages**: Follow the Conventional Commits specification:
   - `feat(component): add feature`
   - `fix(component): resolve bug`
   - `docs(component): update documentation`
   - `test(component): add acceptance gate`
5. **Sign-Off**: Ensure your commit is signed with your GPG or SSH key (`git commit -S`).

Thank you for helping make macOS audio routing seamless and reliable!
