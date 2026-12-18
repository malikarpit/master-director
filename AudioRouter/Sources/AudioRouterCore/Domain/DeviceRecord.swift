import Foundation
/// Snapshot of a Core Audio device's observable properties.
/// `uid` is the persistent identity; `objectID` is the volatile runtime binding.
public struct DeviceRecord: Identifiable, Hashable, Sendable {
    // ── Identity ──
    public let uid: DeviceUID                        // kAudioDevicePropertyDeviceUID
    public var objectID: PlatformObjectHandle        // Runtime binding (volatile)
    public var id: DeviceUID { uid }

    // ── Display ──
    public var name: String                          // kAudioObjectPropertyName
    public var manufacturer: String                  // kAudioObjectPropertyManufacturer

    // ── Classification ──
    public var transportType: TransportType          // kAudioDevicePropertyTransportType
    public var direction: DeviceDirection            // Derived from stream configuration

    // ── Format Capabilities (Spike 1.1) ──
    public var nominalSampleRate: Float64            // kAudioDevicePropertyNominalSampleRate
    public var availableSampleRates: [SampleRateRange] // kAudioDevicePropertyAvailableNominalSampleRates
    public var inputChannelCount: Int                // kAudioDevicePropertyStreamConfiguration (input scope)
    public var outputChannelCount: Int               // kAudioDevicePropertyStreamConfiguration (output scope)

    // ── Buffer / Latency / Clock (Spike 1.1) ──
    public var bufferFrameSize: UInt32               // kAudioDevicePropertyBufferFrameSize
    public var bufferFrameRange: ClosedRange<UInt32> // kAudioDevicePropertyBufferFrameSizeRange
    public var latency: UInt32                       // kAudioDevicePropertyLatency (output scope)
    public var safetyOffset: UInt32                  // kAudioDevicePropertySafetyOffset (output scope)
    public var clockDomain: UInt32                   // kAudioDevicePropertyClockDomain

    // ── Lifecycle ──
    public var isAlive: Bool                         // kAudioDevicePropertyDeviceIsAlive
    public var isRunning: Bool                       // kAudioDevicePropertyDeviceIsRunning

    public init(
        uid: DeviceUID,
        objectID: PlatformObjectHandle = 100,
        name: String = "Simulated Device",
        manufacturer: String = "Apple Inc.",
        transportType: TransportType = .builtIn,
        direction: DeviceDirection = .output,
        nominalSampleRate: Float64 = 48000.0,
        availableSampleRates: [SampleRateRange] = [],
        inputChannelCount: Int = 0,
        outputChannelCount: Int = 2,
        bufferFrameSize: UInt32 = 512,
        bufferFrameRange: ClosedRange<UInt32> = 14...4096,
        latency: UInt32 = 0,
        safetyOffset: UInt32 = 0,
        clockDomain: UInt32 = 0,
        isAlive: Bool = true,
        isRunning: Bool = false
    ) {
        self.uid = uid
        self.objectID = objectID
        self.name = name
        self.manufacturer = manufacturer
        self.transportType = transportType
        self.direction = direction
        self.nominalSampleRate = nominalSampleRate
        self.availableSampleRates = availableSampleRates
        self.inputChannelCount = inputChannelCount
        self.outputChannelCount = outputChannelCount
        self.bufferFrameSize = bufferFrameSize
        self.bufferFrameRange = bufferFrameRange
        self.latency = latency
        self.safetyOffset = safetyOffset
        self.clockDomain = clockDomain
        self.isAlive = isAlive
        self.isRunning = isRunning
    }

    /// Output audio format descriptor for this physical device.
    public var outputFormat: AudioFormatDescriptor {
        AudioFormatDescriptor(
            sampleRate: nominalSampleRate,
            channelCount: UInt32(max(1, outputChannelCount)),
            bitDepth: 32,
            isFloat: true,
            isInterleaved: false,
            clockDomain: clockDomain
        )
    }

    /// Calculated latency metrics for output playback through this device.
    public var outputLatencyMetrics: RouteLatencyMetrics {
        RouteLatencyMetrics(
            deviceLatencyFrames: latency,
            safetyOffsetFrames: safetyOffset,
            bufferSizeFrames: bufferFrameSize,
            sampleRate: nominalSampleRate
        )
    }
}

/// Representation of a supported sample rate range.
public struct SampleRateRange: Hashable, Codable, Sendable {
    public let minimum: Float64
    public let maximum: Float64

    public init(minimum: Float64, maximum: Float64) {
        self.minimum = minimum
        self.maximum = maximum
    }

    public init(singleRate: Float64) {
        self.minimum = singleRate
        self.maximum = singleRate
    }
}
