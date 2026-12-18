import Foundation

/// The lifecycle state of a visual route.
public enum VisualRouteState: String, Codable, Sendable, Hashable {
    case idle = "idle"
    case starting = "starting"
    case running = "running"
    case stopping = "stopping"
    case failed = "failed"
    case paused = "paused"

    /// Whether the route is in a terminal state that can transition to starting.
    public var canStart: Bool {
        self == .idle || self == .failed
    }

    /// Whether the route is actively streaming frames.
    public var isActive: Bool {
        self == .running || self == .paused
    }
}
