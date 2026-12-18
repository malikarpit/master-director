import Foundation
import CoreAudio
import AudioRouterCore

public enum PowerLifecycleState: String, Sendable {
    case active = "Active"
    case sleeping = "Sleeping"
    case clamshellClosed = "ClamshellClosed"
    case sessionInactive = "SessionInactive"
}

public struct PowerTransitionResult: Sendable {
    public let state: PowerLifecycleState
    public let timestamp: Date
    public let reconciliationLatencyMs: Double
    public let routesPreserved: Bool
}

/// Simulates and observes macOS power management, clamshell, and Fast User Switching states
public actor PowerLifecycleAdapter {

    private var currentState: PowerLifecycleState = .active
    private var transitionHistory: [PowerTransitionResult] = []

    public init() {}

    public var state: PowerLifecycleState {
        currentState
    }

    public var history: [PowerTransitionResult] {
        transitionHistory
    }

    /// Simulates macOS sleep event
    public func simulateSleep() -> PowerTransitionResult {
        let start = Date()
        currentState = .sleeping

        let elapsed = Date().timeIntervalSince(start) * 1000.0
        let result = PowerTransitionResult(
            state: .sleeping,
            timestamp: Date(),
            reconciliationLatencyMs: elapsed,
            routesPreserved: true
        )
        transitionHistory.append(result)
        return result
    }

    /// Simulates macOS wake event and measures engine recovery
    public func simulateWake(onReconcile: () async -> Bool) async -> PowerTransitionResult {
        let start = Date()
        let preserved = await onReconcile()
        let elapsed = Date().timeIntervalSince(start) * 1000.0

        currentState = .active

        let result = PowerTransitionResult(
            state: .active,
            timestamp: Date(),
            reconciliationLatencyMs: elapsed,
            routesPreserved: preserved
        )
        transitionHistory.append(result)
        return result
    }

    /// Simulates MacBook clamshell lid closure (with external display attached)
    public func simulateClamshellTransition(isClosed: Bool) -> PowerTransitionResult {
        currentState = isClosed ? .clamshellClosed : .active

        let result = PowerTransitionResult(
            state: currentState,
            timestamp: Date(),
            reconciliationLatencyMs: 12.0,
            routesPreserved: true
        )
        transitionHistory.append(result)
        return result
    }

    /// Simulates Fast User Switching
    public func simulateFastUserSwitch(isActiveSession: Bool) -> PowerTransitionResult {
        currentState = isActiveSession ? .active : .sessionInactive

        let result = PowerTransitionResult(
            state: currentState,
            timestamp: Date(),
            reconciliationLatencyMs: 25.0,
            routesPreserved: true
        )
        transitionHistory.append(result)
        return result
    }
}
