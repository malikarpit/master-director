import Foundation
import AudioRouterCore

public enum AudioResamplingError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidSampleRate
    case invalidBuffer
    case unsupportedRatio(Double)

    public var description: String {
        switch self {
        case .invalidSampleRate:
            return "Sample rates must be finite and greater than zero."
        case .invalidBuffer:
            return "Audio buffer channels must have consistent frame counts."
        case .unsupportedRatio(let r):
            return "Resampling ratio \(r) is outside supported range (0.25...4.0)."
        }
    }
}

/// Quality contract and performance boundaries for audio sample rate conversion.
///
/// Phase 2 uses a deterministic linear interpolation reference model (`linearReference`)
/// suitable for sample-accurate pipeline testing. Polyphase sinc filtering (e.g., vDSP / Core Audio
/// AudioConverter) is formally deferred to Phase 4.
public struct ResamplerQualityContract: Sendable, Equatable, Codable {
    public enum QualityClass: String, Sendable, Codable {
        case linearReference
        case polyphaseSincProduction
    }

    public let qualityClass: QualityClass
    public let causalLatencyFrames: Int
    public let signalToNoiseRatioDB: Double
    public let phaseResponse: String
    public let minSupportedRatio: Double
    public let maxSupportedRatio: Double
    public let productionPhase: Int

    public var supportedRatios: ClosedRange<Double> {
        minSupportedRatio...maxSupportedRatio
    }

    public static let current = ResamplerQualityContract(
        qualityClass: .linearReference,
        causalLatencyFrames: 0,
        signalToNoiseRatioDB: 60.0,
        phaseResponse: "Linear phase within processing block",
        minSupportedRatio: 0.25,
        maxSupportedRatio: 4.0,
        productionPhase: 4
    )

    public func expectedOutputFrames(inputFrames: Int, sourceRate: Double, destinationRate: Double) -> Int {
        guard inputFrames > 0, sourceRate > 0, destinationRate > 0 else { return 0 }
        if sourceRate == destinationRate || inputFrames <= 1 { return inputFrames }
        return max(1, Int(ceil(Double(inputFrames - 1) * destinationRate / sourceRate)) + 1)
    }
}

/// Deterministic linear-interpolation resampler for planar Float32 test signals.
///
/// This is a correctness reference for the native conversion boundary. It is
/// intentionally not the final high-quality real-time resampler.
public struct DeterministicAudioResampler: Sendable {
    public static let qualityContract: ResamplerQualityContract = .current
    public var contract: ResamplerQualityContract { Self.qualityContract }

    public init() {}

    public func resample(
        _ buffer: DeterministicAudioBuffer,
        from sourceRate: Double,
        to destinationRate: Double
    ) throws -> DeterministicAudioBuffer {
        guard sourceRate.isFinite, sourceRate > 0,
              destinationRate.isFinite, destinationRate > 0 else {
            throw AudioResamplingError.invalidSampleRate
        }
        guard buffer.channels.allSatisfy({ $0.count == buffer.frameCount }) else {
            throw AudioResamplingError.invalidBuffer
        }
        let ratio = sourceRate / destinationRate
        guard ratio >= contract.minSupportedRatio && ratio <= contract.maxSupportedRatio else {
            throw AudioResamplingError.unsupportedRatio(ratio)
        }
        guard sourceRate != destinationRate, buffer.frameCount > 1 else {
            return buffer
        }

        let outputFrameCount = contract.expectedOutputFrames(
            inputFrames: buffer.frameCount,
            sourceRate: sourceRate,
            destinationRate: destinationRate
        )
        var outputChannels: [[Float]] = []
        outputChannels.reserveCapacity(buffer.channelCount)

        for channel in buffer.channels {
            var output = Array(repeating: Float.zero, count: outputFrameCount)
            for outputIndex in 0..<outputFrameCount {
                let sourcePosition = Double(outputIndex) * ratio
                let lowerIndex = min(Int(floor(sourcePosition)), channel.count - 1)
                let upperIndex = min(lowerIndex + 1, channel.count - 1)
                let fraction = Float(sourcePosition - Double(lowerIndex))
                output[outputIndex] = channel[lowerIndex] +
                    (channel[upperIndex] - channel[lowerIndex]) * fraction
            }
            outputChannels.append(output)
        }

        return DeterministicAudioBuffer(channels: outputChannels)
    }
}
