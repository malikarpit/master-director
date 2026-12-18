import Foundation

/// The central public programming interface of AudioRouter.
///
/// Feature and UI modules interact exclusively through this facade protocol.
/// Callers need no knowledge of Core Audio HAL, CATap, aggregate devices,
/// AudioObjectID, AUHAL, or kernel drivers.
public protocol AudioRouterEngine: Sendable {
    /// Returns the current immutable domain snapshot.
    func snapshot() async -> AudioRouterSnapshot

    /// Submits a state-mutating command. Throws if validation fails.
    func send(_ command: AudioRouterCommand) async throws

    /// Asynchronous stream of domain state change notifications.
    func events() -> AsyncStream<AudioRouterEvent>

    /// Asynchronous stream of real-time audio meter telemetry (on-demand).
    func meters() -> AsyncStream<MeterSnapshot>

    /// Queries the static and dynamic capabilities of the audio engine.
    func capabilities() async -> EngineCapabilities

    /// Diagnostics and telemetry for developer and support inspection.
    func diagnostics() async -> DiagnosticsSnapshot
}
