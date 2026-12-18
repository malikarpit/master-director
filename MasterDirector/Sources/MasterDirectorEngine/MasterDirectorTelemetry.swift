import Foundation

/// Unified cross-engine diagnostic telemetry snapshot.
public struct MasterDirectorTelemetry: Sendable, Equatable {
    // Audio Engine Health
    public var audioDeadlineUsagePercent: Double // e.g. 8.4%
    public var audioSampleRate: Double          // 48000.0 Hz
    public var audioActiveChannels: Int         // 2, 8, 16
    public var audioXRunCount: UInt64           // 0
    public var audioRingBufferSaturation: Double // 0.0 to 1.0

    // Visual Engine Health
    public var visualGPUFrameTimeMs: Double     // e.g. 3.2 ms
    public var visualCurrentFPS: Double         // 60.0
    public var visualDroppedFrames: UInt64      // 0
    public var visualExposureEV: Float          // -2.0 to +2.0
    public var visualSaturationMultiplier: Float// 0.0 to 2.0

    // Control Engine Health
    public var controlActiveDevicesCount: Int   // 3 (StreamDeck, Mackie, OSC)
    public var controlThroughputEventsPerSec: Int
    public var controlAverageLatencyMs: Double  // < 0.1 ms

    // Transmission & Network Health
    public var streamOutboundMbps: Double       // 25.0 Mbps
    public var streamRoundTripTimeMs: Double    // 12.4 ms
    public var streamPacketJitterMs: Double     // 1.2 ms
    public var streamPacketLossPercent: Double  // 0.0%
    public var streamActiveDestinationsCount: Int

    // Unified Master Clock & Sync
    public var isPTPGrandmasterLocked: Bool
    public var lipSyncSkewMs: Double            // < 1.5 ms
    public var clockSlewFactor: Double          // 1.00000

    // System Status
    public var isBroadcasting: Bool
    public var isProgramTally: Bool
    public var isPreviewTally: Bool
    public var isPanicActive: Bool
    public var timestamp: Date

    public init(
        audioDeadlineUsagePercent: Double = 8.2,
        audioSampleRate: Double = 48000.0,
        audioActiveChannels: Int = 8,
        audioXRunCount: UInt64 = 0,
        audioRingBufferSaturation: Double = 0.12,
        visualGPUFrameTimeMs: Double = 3.4,
        visualCurrentFPS: Double = 60.0,
        visualDroppedFrames: UInt64 = 0,
        visualExposureEV: Float = 0.0,
        visualSaturationMultiplier: Float = 1.0,
        controlActiveDevicesCount: Int = 2,
        controlThroughputEventsPerSec: Int = 120,
        controlAverageLatencyMs: Double = 0.08,
        streamOutboundMbps: Double = 12.0,
        streamRoundTripTimeMs: Double = 12.5,
        streamPacketJitterMs: Double = 1.1,
        streamPacketLossPercent: Double = 0.0,
        streamActiveDestinationsCount: Int = 3,
        isPTPGrandmasterLocked: Bool = true,
        lipSyncSkewMs: Double = 0.4,
        clockSlewFactor: Double = 1.0,
        isBroadcasting: Bool = false,
        isProgramTally: Bool = false,
        isPreviewTally: Bool = false,
        isPanicActive: Bool = false,
        timestamp: Date = Date()
    ) {
        self.audioDeadlineUsagePercent = audioDeadlineUsagePercent
        self.audioSampleRate = audioSampleRate
        self.audioActiveChannels = audioActiveChannels
        self.audioXRunCount = audioXRunCount
        self.audioRingBufferSaturation = audioRingBufferSaturation
        self.visualGPUFrameTimeMs = visualGPUFrameTimeMs
        self.visualCurrentFPS = visualCurrentFPS
        self.visualDroppedFrames = visualDroppedFrames
        self.visualExposureEV = visualExposureEV
        self.visualSaturationMultiplier = visualSaturationMultiplier
        self.controlActiveDevicesCount = controlActiveDevicesCount
        self.controlThroughputEventsPerSec = controlThroughputEventsPerSec
        self.controlAverageLatencyMs = controlAverageLatencyMs
        self.streamOutboundMbps = streamOutboundMbps
        self.streamRoundTripTimeMs = streamRoundTripTimeMs
        self.streamPacketJitterMs = streamPacketJitterMs
        self.streamPacketLossPercent = streamPacketLossPercent
        self.streamActiveDestinationsCount = streamActiveDestinationsCount
        self.isPTPGrandmasterLocked = isPTPGrandmasterLocked
        self.lipSyncSkewMs = lipSyncSkewMs
        self.clockSlewFactor = clockSlewFactor
        self.isBroadcasting = isBroadcasting
        self.isProgramTally = isProgramTally
        self.isPreviewTally = isPreviewTally
        self.isPanicActive = isPanicActive
        self.timestamp = timestamp
    }
}
