import Foundation
import CoreGraphics
import AudioRouterCore

/// Alias for backwards compatibility with earlier platform layer references.
public typealias CapturePermissionState = PermissionAuthorizationStatus

/// Actor managing system audio capture / screen recording permission checks (TCC)
/// with dynamic state observation and deterministic test simulation support.
public actor CapturePermissionManager {
    private var simulatedStatus: PermissionAuthorizationStatus?
    private var statusContinuations: [UUID: AsyncStream<PermissionAuthorizationStatus>.Continuation] = [:]

    public init() {}

    /// Injects a simulated permission status for deterministic unit testing.
    public func setSimulatedStatus(_ status: PermissionAuthorizationStatus?) {
        self.simulatedStatus = status
        if let status {
            notifyObservers(status)
        }
    }

    /// Clears any simulated status, reverting to host CoreGraphics TCC checks.
    public func clearSimulatedStatus() {
        self.simulatedStatus = nil
    }

    /// Checks current permission without prompting the user.
    public func currentState() -> PermissionAuthorizationStatus {
        if let simulatedStatus {
            return simulatedStatus
        }
        if CGPreflightScreenCaptureAccess() {
            return .authorized
        }
        return .notRequested
    }

    /// Prompts the user for permission if not already granted.
    public func requestAccess() -> PermissionAuthorizationStatus {
        if let simulatedStatus {
            return simulatedStatus
        }
        let granted = CGRequestScreenCaptureAccess()
        let newStatus: PermissionAuthorizationStatus = granted ? .authorized : .denied
        notifyObservers(newStatus)
        return newStatus
    }

    /// Stream emitting permission status updates for dynamic re-arming.
    public func observeStatusChanges() -> AsyncStream<PermissionAuthorizationStatus> {
        AsyncStream { continuation in
            let id = UUID()
            self.statusContinuations[id] = continuation
            continuation.yield(self.currentState())
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeContinuation(id: id)
                }
            }
        }
    }

    private func removeContinuation(id: UUID) {
        statusContinuations.removeValue(forKey: id)
    }

    private func notifyObservers(_ status: PermissionAuthorizationStatus) {
        for cont in statusContinuations.values {
            cont.yield(status)
        }
    }
}
