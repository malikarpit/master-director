import Foundation

/// Defines how the audio output stage handles high-amplitude signals and potential digital overloads.
public enum OutputSafetyPolicy: String, Codable, Hashable, Sendable, CaseIterable {
    /// Brickwall clamp to [-1.0, 1.0] ceiling.
    case hardClip = "hard_clip"
    /// Smooth hyperbolic tangent saturation curve to gently round off peaks.
    case softSaturate = "soft_saturate"
    /// Soft-knee lookahead-style brickwall limiter preserving dynamics below 0.95 and limiting strictly at 1.0.
    case limiter = "limiter"
    /// Direct bypass for diagnostic and testing purposes.
    case passthrough = "passthrough"
}
