import Foundation

// MARK: - FrameMetrics

/// Real-time metering snapshot for a visual pipeline (analogous to AudioRouter's MeterReading).
public struct FrameMetrics: Sendable {
    /// Current rendered frames per second.
    public let fps: Double

    /// Cumulative dropped frames since route start.
    public let droppedFrames: UInt64

    /// Total frames processed since route start.
    public let totalFramesProcessed: UInt64

    /// End-to-end pipeline processing latency in milliseconds.
    public let pipelineLatencyMs: Double

    /// Average brightness of the most recent frame (0.0 - 1.0).
    public let averageBrightness: Float

    /// Peak pixel value of the most recent frame.
    public let peakPixelValue: Float

    /// Optional 256-bin luminance histogram of the most recent frame.
    public let histogram: [Float]?

    /// Capture resolution of the source.
    public let captureResolution: (width: Int, height: Int)

    /// Timestamp of this measurement.
    public let timestamp: Date

    public init(
        fps: Double = 0.0,
        droppedFrames: UInt64 = 0,
        totalFramesProcessed: UInt64 = 0,
        pipelineLatencyMs: Double = 0.0,
        averageBrightness: Float = 0.0,
        peakPixelValue: Float = 0.0,
        histogram: [Float]? = nil,
        captureResolution: (width: Int, height: Int) = (0, 0),
        timestamp: Date = Date()
    ) {
        self.fps = fps
        self.droppedFrames = droppedFrames
        self.totalFramesProcessed = totalFramesProcessed
        self.pipelineLatencyMs = pipelineLatencyMs
        self.averageBrightness = averageBrightness
        self.peakPixelValue = peakPixelValue
        self.histogram = histogram
        self.captureResolution = captureResolution
        self.timestamp = timestamp
    }
}
