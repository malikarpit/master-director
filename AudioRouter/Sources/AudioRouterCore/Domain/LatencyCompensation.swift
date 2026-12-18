import Foundation

/// Defines latency compensation parameters for a route.
public struct LatencyCompensation: Codable, Hashable, Sendable {
    public let enabled: Bool
    public let frames: Int

    public init(enabled: Bool = false, frames: Int = 0) {
        self.enabled = enabled
        self.frames = frames
    }

    public static let none = LatencyCompensation(enabled: false, frames: 0)
}
