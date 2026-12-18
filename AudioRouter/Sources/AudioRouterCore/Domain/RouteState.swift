import Foundation

/// What the user intends for a route.
public enum RouteDesiredState: String, Codable, Sendable {
    case active                                      // User wants this route running
    case disabled                                    // User explicitly disabled
}

/// What the backend is actually doing for a route.
public enum RouteActualState: String, Codable, Sendable {
    case idle                                        // Not yet started
    case preparing                                   // Shared resources and buffers being allocated
    case starting                                    // Tap + aggregate + engine being created
    case running                                     // Engine active, callbacks flowing
    case degraded                                    // Active with underruns, dropped frames, or partial device loss
    case recovering                                  // In-flight automatic reconnection or re-arming
    case stopping                                    // Teardown in progress
    case stopped                                     // Clean stop
    case unavailable                                 // Source or destination not present
    case error                                       // Legacy error state (preserved for compatibility)
    case failed                                      // Terminal failure for this route
    case permissionDenied                            // TCC screen/audio recording not granted

    /// Evaluates whether a transition from `self` to `target` is legally permitted.
    public func canTransition(to target: RouteActualState) -> Bool {
        if self == target { return true }
        switch self {
        case .idle:
            return target == .preparing || target == .starting || target == .unavailable
        case .preparing:
            return target == .starting || target == .running || target == .stopped || target == .failed || target == .error
        case .starting:
            return target == .running || target == .stopped || target == .failed || target == .error || target == .permissionDenied
        case .running:
            return target == .degraded || target == .recovering || target == .stopping || target == .stopped || target == .unavailable || target == .failed || target == .error
        case .degraded:
            return target == .recovering || target == .running || target == .stopping || target == .stopped || target == .failed || target == .error
        case .recovering:
            return target == .running || target == .degraded || target == .stopping || target == .stopped || target == .failed || target == .error
        case .stopping:
            return target == .stopped || target == .failed || target == .error
        case .stopped:
            return target == .idle || target == .preparing || target == .starting
        case .unavailable:
            return target == .idle || target == .preparing || target == .starting || target == .recovering
        case .failed, .error:
            return target == .idle || target == .preparing || target == .recovering || target == .stopped
        case .permissionDenied:
            return target == .idle || target == .preparing || target == .starting
        }
    }
}

