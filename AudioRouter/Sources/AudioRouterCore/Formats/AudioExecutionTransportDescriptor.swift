import Foundation

/// Core execution transport descriptor defining buffer ownership, frame-count guarantees,
/// channel layout, sample format, and timestamp basis for native real-time audio transport.
public struct AudioExecutionTransportDescriptor: Hashable, Codable, Sendable {
    /// Memory and buffer lifecycle ownership contract.
    public enum BufferOwnership: String, Codable, Sendable {
        /// Buffer is managed and provided directly by Core Audio IOProc.
        case ioProcProvided
        /// Buffer is pre-allocated and owned by the runtime/coordinator.
        case runtimeOwned
        /// Buffer is a lock-free, wait-free shared ring buffer.
        case sharedRingBuffer
    }

    /// Timebase basis for audio frame synchronization.
    public enum TimestampBasis: String, Codable, Sendable {
        /// Mach continuous host time (nanoseconds).
        case hostTime
        /// Sample-accurate monotonic audio frame counter.
        case sampleTime
        /// Standard Core Audio AudioTimeStamp structure.
        case audioTimeStamp
    }

    /// Entity responsible for format and clock domain rate conversion.
    public enum ConversionResponsibility: String, Codable, Sendable {
        /// Runtime software resampler/converter handles format translation.
        case runtime
        /// Audio server / driver handles format translation.
        case driver
        /// Direct match: no conversion required.
        case none
    }

    /// Linear PCM sample format (strictly Float32 deinterleaved for Apple Silicon Core Audio).
    public let sampleFormat: AudioFormatDescriptor
    /// Fixed or maximum frame count per real-time callback quantum (e.g. 256, 512).
    public let frameCountPerCallback: UInt32
    /// Audio timebase basis.
    public let timestampBasis: TimestampBasis
    /// Buffer lifecycle ownership semantics.
    public let bufferOwnership: BufferOwnership
    /// Layer responsible for format adaptation.
    public let conversionResponsibility: ConversionResponsibility

    public init(
        sampleFormat: AudioFormatDescriptor = .standardProcessing,
        frameCountPerCallback: UInt32 = 512,
        timestampBasis: TimestampBasis = .audioTimeStamp,
        bufferOwnership: BufferOwnership = .ioProcProvided,
        conversionResponsibility: ConversionResponsibility = .none
    ) {
        self.sampleFormat = sampleFormat
        self.frameCountPerCallback = frameCountPerCallback
        self.timestampBasis = timestampBasis
        self.bufferOwnership = bufferOwnership
        self.conversionResponsibility = conversionResponsibility
    }

    /// Standard Apple Silicon native Core Audio transport profile.
    public static let standardNative = AudioExecutionTransportDescriptor(
        sampleFormat: .standardProcessing,
        frameCountPerCallback: 512,
        timestampBasis: .audioTimeStamp,
        bufferOwnership: .ioProcProvided,
        conversionResponsibility: .none
    )

    /// Validates transport invariants: positive sample rate, positive channels, and standard 512-frame quantum.
    public var isValid: Bool {
        sampleFormat.sampleRate > 0 &&
        sampleFormat.channelCount > 0 &&
        frameCountPerCallback == 512
    }
}
