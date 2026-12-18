import Foundation
import AudioRouterCore
import AudioRouterPlatform

/// Categories of platform resource exhaustion that can be simulated.
public enum ResourceLimitType: String, Sendable, Hashable {
    case maxAggregateDevices = "max_aggregate_devices"
    case maxProcessTaps = "max_process_taps"
    case bufferMemoryExhausted = "buffer_memory_exhausted"
    case machPortStarvation = "mach_port_starvation"
}

/// Identifies a specific intercept point in the audio pipeline where failures can be injected.
public enum SimulationFailurePoint: Sendable, Hashable {
    /// Injects failure during `CaptureProviding.createTap`.
    case tapCreation(processObjectID: PlatformObjectHandle?)
    /// Injects failure during HAL device binding or aggregate creation.
    case deviceBinding(deviceUID: String?)
    /// Injects failure during format negotiation.
    case formatNegotiation(sourceID: SourceID?, destinationID: DestinationID?)
    /// Injects failure during `AudioRuntimeControlling.apply`.
    case runtimeApply(planID: ExecutionPlanID?)
    /// Injects failure due to hitting simulated OS limits.
    case resourceExhaustion(limitType: ResourceLimitType)
}

/// Thread-safe actor coordinating systematic failure injection for deterministic testing.
public actor SimulationFailureInjector {
    private var activeFailures: [SimulationFailurePoint: AudioRouterError] = [:]
    private var triggeredFailures: [SimulationFailurePoint] = []
    private var resourceLimits: [ResourceLimitType: Int] = [:]
    private var currentUsage: [ResourceLimitType: Int] = [:]

    public init() {}

    /// Registers an error to be thrown when `point` is encountered.
    public func inject(_ point: SimulationFailurePoint, error: AudioRouterError) {
        activeFailures[point] = error
    }

    /// Sets a simulated maximum quota for a given platform resource.
    public func setResourceLimit(_ limitType: ResourceLimitType, max: Int) {
        resourceLimits[limitType] = max
    }

    /// Tracks a resource allocation, returning an error if the configured limit is exceeded.
    public func allocateResource(_ limitType: ResourceLimitType, count: Int = 1) -> AudioRouterError? {
        let current = (currentUsage[limitType] ?? 0) + count
        if let max = resourceLimits[limitType], current > max {
            let err = AudioRouterError.platformFailure("Resource limit exceeded: \(limitType.rawValue) (current: \(current), max: \(max))")
            triggeredFailures.append(.resourceExhaustion(limitType: limitType))
            return err
        }
        currentUsage[limitType] = current
        return nil
    }

    /// Releases tracked resource allocations.
    public func releaseResource(_ limitType: ResourceLimitType, count: Int = 1) {
        let current = max(0, (currentUsage[limitType] ?? 0) - count)
        currentUsage[limitType] = current
    }

    /// Evaluates whether a failure should be triggered at `point`. Supports wildcards.
    public func shouldFail(_ point: SimulationFailurePoint) -> AudioRouterError? {
        if let error = activeFailures[point] {
            triggeredFailures.append(point)
            return error
        }

        // Wildcard evaluation
        switch point {
        case .tapCreation(let pid) where pid != nil:
            if let error = activeFailures[.tapCreation(processObjectID: nil)] {
                triggeredFailures.append(point)
                return error
            }
        case .deviceBinding(let uid) where uid != nil:
            if let error = activeFailures[.deviceBinding(deviceUID: nil)] {
                triggeredFailures.append(point)
                return error
            }
        case .formatNegotiation(let sID, let dID):
            if let error = activeFailures[.formatNegotiation(sourceID: nil, destinationID: nil)] {
                triggeredFailures.append(point)
                return error
            }
            if sID != nil, let error = activeFailures[.formatNegotiation(sourceID: sID, destinationID: nil)] {
                triggeredFailures.append(point)
                return error
            }
            if dID != nil, let error = activeFailures[.formatNegotiation(sourceID: nil, destinationID: dID)] {
                triggeredFailures.append(point)
                return error
            }
        case .runtimeApply(let id) where id != nil:
            if let error = activeFailures[.runtimeApply(planID: nil)] {
                triggeredFailures.append(point)
                return error
            }
        case .resourceExhaustion:
            break
        default:
            break
        }

        return nil
    }

    /// Clears all active and triggered failure points and resource allocations.
    public func clearAll() {
        activeFailures.removeAll()
        triggeredFailures.removeAll()
        resourceLimits.removeAll()
        currentUsage.removeAll()
    }

    /// Returns list of all failure points triggered during execution.
    public func getTriggeredFailures() -> [SimulationFailurePoint] {
        triggeredFailures
    }

    /// Checks if a specific failure point was triggered at least once.
    public func didTrigger(_ point: SimulationFailurePoint) -> Bool {
        triggeredFailures.contains(point)
    }
}

// MARK: - Compilation Interception Conformance

extension SimulationFailureInjector: CompilationIntercepting {
    public func shouldFailFormatNegotiation(sourceID: SourceID, destinationID: DestinationID) async -> AudioRouterError? {
        await shouldFail(.formatNegotiation(sourceID: sourceID, destinationID: destinationID))
    }
}
