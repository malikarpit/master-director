import Foundation

/// Describes the audio stream format, channel topology, and hardware clock domain.
public struct AudioFormatDescriptor: Hashable, Codable, Sendable, CustomStringConvertible {
    public let sampleRate: Double
    public let channelCount: UInt32
    public let bitDepth: UInt32
    public let isFloat: Bool
    public let isInterleaved: Bool
    public let clockDomain: UInt32
    public let channelLayout: ChannelLayoutDescriptor

    public init(
        sampleRate: Double,
        channelCount: UInt32 = 2,
        bitDepth: UInt32 = 32,
        isFloat: Bool = true,
        isInterleaved: Bool = false,
        clockDomain: UInt32 = 0,
        channelLayout: ChannelLayoutDescriptor? = nil
    ) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.bitDepth = bitDepth
        self.isFloat = isFloat
        self.isInterleaved = isInterleaved
        self.clockDomain = clockDomain
        self.channelLayout = channelLayout ?? ChannelLayoutDescriptor.defaultLayout(for: Int(channelCount))
    }

    /// Standard Apple Silicon Core Audio internal processing format (48 kHz / 32-bit float stereo deinterleaved).
    public static let standardProcessing = AudioFormatDescriptor(
        sampleRate: 48000.0,
        channelCount: 2,
        bitDepth: 32,
        isFloat: true,
        isInterleaved: false,
        clockDomain: 0
    )

    /// Relationship between two hardware or stream clock domains.
    public enum ClockDomainRelationship: String, Codable, Sendable {
        case same
        case different
        case unknown
    }

    /// Evaluates the relationship between the clock domain of this format and another.
    ///
    /// If either clock domain is 0 (unspecified or virtual device), the relationship is `.unknown`.
    public func clockDomainRelationship(with other: AudioFormatDescriptor) -> ClockDomainRelationship {
        if self.clockDomain == 0 || other.clockDomain == 0 {
            return .unknown
        }
        return self.clockDomain == other.clockDomain ? .same : .different
    }

    /// True if routing between these formats requires sample rate conversion (e.g. 48.0 kHz ➔ 44.1 kHz).
    public func requiresSampleRateConversion(to destination: AudioFormatDescriptor) -> Bool {
        abs(self.sampleRate - destination.sampleRate) > 0.01
    }

    /// True if the two streams operate across differing hardware clock domains,
    /// requiring independent clock drift compensation in Core Audio.
    public func hasDifferingClockDomain(from other: AudioFormatDescriptor) -> Bool {
        clockDomainRelationship(with: other) == .different
    }

    /// True if routing between these formats requires active clock drift management.
    /// In Core v0.2, this is explicitly detected and modeled for multi-domain routing.
    public func requiresClockDriftManagement(with other: AudioFormatDescriptor) -> Bool {
        clockDomainRelationship(with: other) == .different
    }

    public var description: String {
        let floatStr = isFloat ? "Float32" : "Int\(bitDepth)"
        let interStr = isInterleaved ? "interleaved" : "deinterleaved"
        return "\(String(format: "%.1f", sampleRate / 1000.0)) kHz | \(channelCount) ch | \(floatStr) (\(interStr)) [Clock: \(clockDomain)]"
    }
}
