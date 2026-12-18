import Foundation

/// Represents the dynamic operational availability of an audio entity.
/// Identity remains stable even if availability changes.
public enum Availability: Hashable, Codable, Sendable {
    case available
    case unavailable(reason: UnavailabilityReason)
    case degraded(reason: DegradationReason)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var isDegraded: Bool {
        if case .degraded = self { return true }
        return false
    }
}

public enum UnavailabilityReason: String, Hashable, Codable, Sendable {
    case deviceDisconnected
    case processTerminated
    case permissionDenied
    case hardwareInactive
    case unknown
}

public enum DegradationReason: String, Hashable, Codable, Sendable {
    case clockDriftDetected
    case sampleRateConversionActive
    case highBufferLatency
    case formatMismatch
}
