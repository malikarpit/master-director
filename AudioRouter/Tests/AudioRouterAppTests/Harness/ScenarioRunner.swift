import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterAudio

public struct ScenarioReport: Sendable {
    public let scenarioName: String
    public let evaluation: CapabilityEvaluation
    public let baselineRSSKB: Double
    public let recoveredRSSKB: Double
    public let recoveryDurationMs: Double
    public let canonicalRoutePreserved: Bool
    public let executionActive: Bool
}

/// Standardized orchestrator for adversarial M18 validation scenarios
public final class ScenarioRunner: @unchecked Sendable {

    public static let shared = ScenarioRunner()

    public init() {}

    /// Executes the canonical 8-step validation lifecycle
    public func runScenario(
        name: String,
        requiredTransport: TransportType? = nil,
        requiredSampleRate: Double? = nil,
        action: (HardwareAdapter, MeasurementCollector) async throws -> (preserved: Bool, active: Bool)
    ) async rethrows -> ScenarioReport {
        let hardware = HardwareAdapter.shared
        let collector = MeasurementCollector()

        // 1. Evaluate Capability
        var evaluation: CapabilityEvaluation = .supported
        if let transport = requiredTransport {
            evaluation = hardware.evaluate(transport: transport)
        }
        if evaluation == .supported, let rate = requiredSampleRate {
            evaluation = hardware.evaluate(sampleRate: rate)
        }

        // 2. Establish Baseline
        let baseline = collector.sample()
        let start = Date()

        // 3. Execute Scenario Action
        let (preserved, active) = try await action(hardware, collector)
        let elapsed = Date().timeIntervalSince(start) * 1000.0

        // 4. Verify Recovery State
        let finalSnapshot = collector.sample()

        return ScenarioReport(
            scenarioName: name,
            evaluation: evaluation,
            baselineRSSKB: baseline.residentSizeKB,
            recoveredRSSKB: finalSnapshot.residentSizeKB,
            recoveryDurationMs: elapsed,
            canonicalRoutePreserved: preserved,
            executionActive: active
        )
    }
}
