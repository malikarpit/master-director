import Foundation

/// Comprehensive component latency budget for an audio output route branch.
///
/// Distinguishes hardware, driver, buffering, engine processing, and sample rate conversion delays.
///
/// NOTE: Reported component budget != guaranteed acoustic latency.
/// Physical acoustic propagation, Bluetooth A2DP encoding/packetization, and external DAC filters
/// introduce additional propagation delays not reported by Core Audio HAL properties.
public struct RouteLatencyMetrics: Hashable, Codable, Sendable, CustomStringConvertible {
    // ── HAL Hardware & Driver Tiers ──
    public let deviceLatencyFrames: UInt32      // kAudioDevicePropertyLatency
    public let safetyOffsetFrames: UInt32       // kAudioDevicePropertySafetyOffset
    public let streamLatencyFrames: UInt32      // kAudioStreamPropertyLatency

    // ── Buffering & Engine Tiers ──
    public let bufferSizeFrames: UInt32         // kAudioDevicePropertyBufferFrameSize (IO quantum)
    public let engineLatencyFrames: UInt32      // AVAudioEngine / mixer internal delay
    public let conversionLatencyFrames: UInt32  // ASRC FIR filter delay (e.g. 48kHz ↔ 44.1kHz)

    // ── Empirical Acoustic Tier ──
    public let measuredEndToEndLatencyMs: Double?

    // ── Clock & Timing ──
    public let sampleRate: Double

    /// True if an empirical acoustic or loopback measurement is present; false if purely computed.
    public var hasEmpiricalMeasurement: Bool {
        measuredEndToEndLatencyMs != nil
    }

    /// Explicit architectural invariant: reported component budgets reflect software and HAL driver buffers,
    /// not guaranteed physical acoustic propagation time.
    public var isAcousticGuarantee: Bool { false }

    public init(
        deviceLatencyFrames: UInt32 = 0,
        safetyOffsetFrames: UInt32 = 0,
        streamLatencyFrames: UInt32 = 0,
        bufferSizeFrames: UInt32 = 512,
        engineLatencyFrames: UInt32 = 0,
        conversionLatencyFrames: UInt32 = 0,
        measuredEndToEndLatencyMs: Double? = nil,
        sampleRate: Double = 48000.0
    ) {
        self.deviceLatencyFrames = deviceLatencyFrames
        self.safetyOffsetFrames = safetyOffsetFrames
        self.streamLatencyFrames = streamLatencyFrames
        self.bufferSizeFrames = bufferSizeFrames
        self.engineLatencyFrames = engineLatencyFrames
        self.conversionLatencyFrames = conversionLatencyFrames
        self.measuredEndToEndLatencyMs = measuredEndToEndLatencyMs
        self.sampleRate = sampleRate > 0 ? sampleRate : 48000.0
    }

    /// Total software and driver budget in audio frames.
    public var totalBudgetFrames: UInt32 {
        deviceLatencyFrames + safetyOffsetFrames + streamLatencyFrames +
        bufferSizeFrames + engineLatencyFrames + conversionLatencyFrames
    }

    /// Total software and driver latency budget in milliseconds.
    public var budgetMilliseconds: Double {
        (Double(totalBudgetFrames) / sampleRate) * 1000.0
    }

    /// Backward-compatible aliases for existing code and callers.
    public var totalLatencyFrames: UInt32 { totalBudgetFrames }
    public var latencyMilliseconds: Double { budgetMilliseconds }

    public var description: String {
        let msStr = String(format: "%.2f ms", budgetMilliseconds)
        let empiricalStr = measuredEndToEndLatencyMs.map { String(format: " [measured acoustic: %.2f ms]", $0) } ?? " [component budget]"
        return "\(msStr) (\(totalBudgetFrames) frames @ \(String(format: "%.1f", sampleRate / 1000.0)) kHz)\(empiricalStr) [dev: \(deviceLatencyFrames), safe: \(safetyOffsetFrames), stream: \(streamLatencyFrames), buf: \(bufferSizeFrames), eng: \(engineLatencyFrames), asrc: \(conversionLatencyFrames)]"
    }
}
