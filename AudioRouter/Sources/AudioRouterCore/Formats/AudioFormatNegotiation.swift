import Foundation

public enum AudioFormatNegotiationError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidSampleRate
    case noSupportedSampleRate(source: Double, destination: Double)

    public var description: String {
        switch self {
        case .invalidSampleRate:
            return "Audio formats must use finite positive sample rates."
        case .noSupportedSampleRate(let source, let destination):
            return "No supported device sample rate can serve source \(source) Hz and destination \(destination) Hz."
        }
    }
}

/// Result of selecting a processing format at a route boundary.
public struct AudioFormatNegotiation: Hashable, Codable, Sendable {
    public let sourceFormat: AudioFormatDescriptor
    public let destinationFormat: AudioFormatDescriptor
    public let processingSampleRate: Double
    public let requiresSampleRateConversion: Bool
    public let requiresChannelConversion: Bool
    public let requiresClockDriftManagement: Bool

    public init(
        sourceFormat: AudioFormatDescriptor,
        destinationFormat: AudioFormatDescriptor,
        processingSampleRate: Double
    ) {
        self.sourceFormat = sourceFormat
        self.destinationFormat = destinationFormat
        self.processingSampleRate = processingSampleRate
        self.requiresSampleRateConversion = abs(sourceFormat.sampleRate - processingSampleRate) > 0.01
        self.requiresChannelConversion = sourceFormat.channelCount != destinationFormat.channelCount
        self.requiresClockDriftManagement = sourceFormat.requiresClockDriftManagement(with: destinationFormat)
    }
}

public enum AudioFormatNegotiator {
    public static func negotiate(
        source: AudioFormatDescriptor,
        destination: AudioFormatDescriptor,
        supportedSampleRates: [SampleRateRange] = []
    ) throws -> AudioFormatNegotiation {
        guard source.sampleRate.isFinite, source.sampleRate > 0,
              destination.sampleRate.isFinite, destination.sampleRate > 0 else {
            throw AudioFormatNegotiationError.invalidSampleRate
        }

        let processingRate: Double
        if supportedSampleRates.isEmpty {
            processingRate = destination.sampleRate
        } else if supports(destination.sampleRate, in: supportedSampleRates) {
            processingRate = destination.sampleRate
        } else if supports(source.sampleRate, in: supportedSampleRates) {
            processingRate = source.sampleRate
        } else {
            throw AudioFormatNegotiationError.noSupportedSampleRate(
                source: source.sampleRate,
                destination: destination.sampleRate
            )
        }

        return AudioFormatNegotiation(
            sourceFormat: source,
            destinationFormat: destination,
            processingSampleRate: processingRate
        )
    }

    private static func supports(_ sampleRate: Double, in ranges: [SampleRateRange]) -> Bool {
        ranges.contains { range in
            sampleRate >= range.minimum - 0.01 && sampleRate <= range.maximum + 0.01
        }
    }
}
