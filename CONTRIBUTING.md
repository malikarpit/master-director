# Contributing to MasterDirector

Contributions across any of the 5 Swift 6 packages (`AudioRouter`, `ControlRouter`, `VisualRouter`, `StreamRouter`, `MasterDirector`) or the MV3 `SafariExtension` are welcome.

## Development Setup

1. Ensure **macOS 14.2+** and **Xcode 16+ / Swift 6.0+** (`swift --version`).
2. Run deterministic unit & integration tests across modified packages:
   ```bash
   (cd AudioRouter    && swift test --parallel)
   (cd ControlRouter  && swift test --parallel)
   (cd VisualRouter   && swift test --parallel)
   (cd StreamRouter   && swift test --parallel)
   (cd MasterDirector && swift test --parallel)
   ```
3. To execute physical Core Audio hardware/soak suites on a local Mac with Screen & System Audio Recording permission granted:
   ```bash
   (cd AudioRouter && RUN_HARDWARE_TESTS=1 swift test)
   ```

## Engineering Guidelines

- **Strict Swift 6 Concurrency:** Zero data-race warnings or non-Sendable captures across actor boundaries.
- **Real-Time Audio Thread Safety:** Never allocate heap memory, acquire blocking locks, or call Objective-C/Swift runtime reflection inside real-time Core Audio IO callbacks.
- **Portable Tests:** Resolve repo fixtures relative to `#filePath` (never hardcoded user home paths) and gate tests requiring physical hardware/TCC permissions behind `RUN_HARDWARE_TESTS=1`.
- **Keep CI Green:** All 5 package jobs in `.github/workflows/ci.yml` (`macos-15`) must pass before merging.
