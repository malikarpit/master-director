import Foundation

/// Status reported by an execution runtime for an individual route.
public enum RouteRuntimeStatus: Sendable, Equatable {
    case running(backend: AudioBackendType)
    case starting(backend: AudioBackendType)
    case degraded(backend: AudioBackendType = .coreAudioProcessTap, reason: String = "Degraded")
    case recovering(backend: AudioBackendType = .coreAudioProcessTap)
    case stopped
    case failed(error: String, failureCode: RouteFailureReason = .backendUnavailable)
}

/// Defines the execution runtime contract for applying and managing route plans.
public protocol AudioRuntimeControlling: Actor {
    func apply(_ plan: ExecutionPlan) async throws
    func stopAll() async
    func executor(for routeID: RouteID) -> (any RouteExecuting)?
    func startupError(for routeID: RouteID) -> String?
    func routeStatus(for routeID: RouteID) async -> RouteRuntimeStatus?
    var activeExecutorCount: Int { get }
}

public extension AudioRuntimeControlling {
    func startupError(for routeID: RouteID) -> String? { nil }
    func routeStatus(for routeID: RouteID) async -> RouteRuntimeStatus? {
        if let executor = self.executor(for: routeID) {
            let st = await executor.state
            switch st {
            case .running:
                return .running(backend: .coreAudioProcessTap)
            case .starting:
                return .starting(backend: .coreAudioProcessTap)
            default:
                return .stopped
            }
        }
        if let err = self.startupError(for: routeID) {
            return .failed(error: err, failureCode: .backendUnavailable)
        }
        return nil
    }
}
