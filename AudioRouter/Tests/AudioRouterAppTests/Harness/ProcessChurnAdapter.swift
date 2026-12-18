import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform

public struct ChurnReport: Sendable {
    public let cyclesCompleted: Int
    public let spawnedCount: Int
    public let terminatedCount: Int
    public let averageCycleDurationMs: Double
    public let orphanedPIDs: [pid_t]
}

/// Generates high-velocity process launch, crash, and restart storms
public actor ProcessChurnAdapter {

    private var activeSimulatedPIDs: Set<pid_t> = []

    public init() {}

    /// Runs a churn storm for a given target app bundle ID across N cycles
    public func runChurnStorm(
        bundleID: String,
        cycles: Int,
        onCycle: (pid_t, Bool) async throws -> Void
    ) async rethrows -> ChurnReport {
        let start = Date()
        var spawned = 0
        var terminated = 0

        for i in 1...cycles {
            let pid = pid_t(20000 + i)
            activeSimulatedPIDs.insert(pid)
            spawned += 1

            // Notify launch
            try await onCycle(pid, true)

            // Terminate
            activeSimulatedPIDs.remove(pid)
            terminated += 1

            // Notify death
            try await onCycle(pid, false)
        }

        let elapsed = Date().timeIntervalSince(start) * 1000.0
        let avg = cycles > 0 ? elapsed / Double(cycles) : 0.0

        return ChurnReport(
            cyclesCompleted: cycles,
            spawnedCount: spawned,
            terminatedCount: terminated,
            averageCycleDurationMs: avg,
            orphanedPIDs: Array(activeSimulatedPIDs)
        )
    }

    /// Simulates sudden death and replacement of WebKit GPU rendering child process
    public func simulateWebKitGPUTermination(
        currentGPUPID: pid_t,
        newGPUPID: pid_t,
        onCrash: (pid_t) async throws -> Void,
        onRelaunch: (pid_t) async throws -> Void
    ) async rethrows {
        try await onCrash(currentGPUPID)
        try await onRelaunch(newGPUPID)
    }
}
