import Foundation

/// Defines how input audio channels map to destination output channels.
public struct ChannelMapping: Codable, Hashable, Sendable {
    public let mappings: [ChannelMap]

    public init(mappings: [ChannelMap]) {
        self.mappings = mappings
    }

    /// Default 1:1 stereo direct mapping (ch0 ➔ ch0, ch1 ➔ ch1).
    public static let stereoDirect = ChannelMapping(mappings: [
        ChannelMap(inputChannel: 0, outputChannel: 0, gain: 1.0),
        ChannelMap(inputChannel: 1, outputChannel: 1, gain: 1.0)
    ])

    /// Stereo fold-down to mono on both outputs (dual-mono stereo).
    public static let stereoFoldDownMono = ChannelMapping(mappings: [
        ChannelMap(inputChannel: 0, outputChannel: 0, gain: 0.5),
        ChannelMap(inputChannel: 1, outputChannel: 0, gain: 0.5),
        ChannelMap(inputChannel: 0, outputChannel: 1, gain: 0.5),
        ChannelMap(inputChannel: 1, outputChannel: 1, gain: 0.5)
    ])

    /// Stereo downmix to a single mono output channel (ch0).
    public static let stereoToMono = ChannelMapping(mappings: [
        ChannelMap(inputChannel: 0, outputChannel: 0, gain: 0.5, inputLabel: .left, outputLabel: .center),
        ChannelMap(inputChannel: 1, outputChannel: 0, gain: 0.5, inputLabel: .right, outputLabel: .center)
    ])

    /// Channel swap (ch0 ➔ ch1, ch1 ➔ ch0).
    public static let channelSwap = ChannelMapping(mappings: [
        ChannelMap(inputChannel: 0, outputChannel: 1, gain: 1.0),
        ChannelMap(inputChannel: 1, outputChannel: 0, gain: 1.0)
    ])

    /// Duplicate mono channel 0 to both stereo channels.
    public static let monoToStereo = ChannelMapping(mappings: [
        ChannelMap(inputChannel: 0, outputChannel: 0, gain: 1.0),
        ChannelMap(inputChannel: 0, outputChannel: 1, gain: 1.0)
    ])

    /// Stereo to quad / 4-channel surround upmix.
    public static let stereoToQuad = ChannelMapping(mappings: [
        ChannelMap(inputChannel: 0, outputChannel: 0, gain: 1.0),
        ChannelMap(inputChannel: 1, outputChannel: 1, gain: 1.0),
        ChannelMap(inputChannel: 0, outputChannel: 2, gain: 1.0),
        ChannelMap(inputChannel: 1, outputChannel: 3, gain: 1.0)
    ])

    /// Standard ITU-R BS.775 5.1 surround downmix to stereo (L, R, C, LFE, Ls, Rs).
    public static let surround51ToStereo = ChannelMapping(mappings: [
        ChannelMap(inputChannel: 0, outputChannel: 0, gain: 1.0, inputLabel: .left, outputLabel: .left),            // L -> L
        ChannelMap(inputChannel: 2, outputChannel: 0, gain: 0.7071, inputLabel: .center, outputLabel: .left),        // C -> L
        ChannelMap(inputChannel: 4, outputChannel: 0, gain: 0.7071, inputLabel: .leftSurround, outputLabel: .left),  // Ls -> L
        ChannelMap(inputChannel: 1, outputChannel: 1, gain: 1.0, inputLabel: .right, outputLabel: .right),           // R -> R
        ChannelMap(inputChannel: 2, outputChannel: 1, gain: 0.7071, inputLabel: .center, outputLabel: .right),       // C -> R
        ChannelMap(inputChannel: 5, outputChannel: 1, gain: 0.7071, inputLabel: .rightSurround, outputLabel: .right) // Rs -> R
    ])

    /// 1:1 identity channel mapping for N channels.
    public static func identity(channels: Int) -> ChannelMapping {
        let maps = (0..<channels).map { ChannelMap(inputChannel: $0, outputChannel: $0, gain: 1.0) }
        return ChannelMapping(mappings: maps)
    }

    /// Validates whether all mapped input/output channels fit within the specified counts and have finite positive gains.
    public func isValid(inputCount: Int, outputCount: Int) -> Bool {
        !mappings.isEmpty && mappings.allSatisfy { map in
            map.inputChannel >= 0 && map.inputChannel < inputCount &&
            map.outputChannel >= 0 && map.outputChannel < outputCount &&
            map.gain.isFinite && map.gain >= 0.0 && map.gain <= 4.0
        }
    }

    /// Automatically synthesizes a standard semantic downmix or upmix mapping between two layouts.
    public static func standardMapping(from input: ChannelLayoutDescriptor, to output: ChannelLayoutDescriptor) -> ChannelMapping {
        if input == output {
            return ChannelMapping(mappings: (0..<input.channelCount).map {
                ChannelMap(inputChannel: $0, outputChannel: $0, gain: 1.0, inputLabel: input.channels[$0], outputLabel: output.channels[$0])
            })
        }
        if input == .surround51 && output == .stereo {
            return .surround51ToStereo
        }
        if input == .stereo && output == .mono {
            return .stereoToMono
        }
        if input == .mono && output == .stereo {
            return .monoToStereo
        }
        if input == .stereo && output == .quad {
            return .stereoToQuad
        }
        // General fallback: 1:1 matching on shared channel positions or indices
        let common = min(input.channelCount, output.channelCount)
        return ChannelMapping(mappings: (0..<common).map {
            ChannelMap(
                inputChannel: $0,
                outputChannel: $0,
                gain: 1.0,
                inputLabel: $0 < input.channelCount ? input.channels[$0] : nil,
                outputLabel: $0 < output.channelCount ? output.channels[$0] : nil
            )
        })
    }

    /// Resolves semantic channel labels to physical channel indices against the given source and destination layouts.
    public func resolved(
        sourceLayout: ChannelLayoutDescriptor,
        destinationLayout: ChannelLayoutDescriptor
    ) -> ChannelMapping {
        let resolvedMaps = mappings.compactMap { map -> ChannelMap? in
            let inChan: Int
            if let inLabel = map.inputLabel, let idx = sourceLayout.channels.firstIndex(of: inLabel) {
                inChan = idx
            } else if map.inputChannel < sourceLayout.channelCount {
                inChan = map.inputChannel
            } else {
                return nil
            }

            let outChan: Int
            if let outLabel = map.outputLabel, let idx = destinationLayout.channels.firstIndex(of: outLabel) {
                outChan = idx
            } else if map.outputChannel < destinationLayout.channelCount {
                outChan = map.outputChannel
            } else {
                return nil
            }

            return ChannelMap(
                inputChannel: inChan,
                outputChannel: outChan,
                gain: map.gain,
                inputLabel: map.inputLabel ?? (inChan < sourceLayout.channels.count ? sourceLayout.channels[inChan] : nil),
                outputLabel: map.outputLabel ?? (outChan < destinationLayout.channels.count ? destinationLayout.channels[outChan] : nil)
            )
        }

        if resolvedMaps.isEmpty {
            return ChannelMapping.standardMapping(from: sourceLayout, to: destinationLayout)
        }
        return ChannelMapping(mappings: resolvedMaps)
    }
}

/// A single channel mapping entry with optional semantic channel labels.
public struct ChannelMap: Codable, Hashable, Sendable {
    public let inputChannel: Int
    public let outputChannel: Int
    public let gain: Float
    public let inputLabel: ChannelLabel?
    public let outputLabel: ChannelLabel?

    public init(
        inputChannel: Int,
        outputChannel: Int,
        gain: Float = 1.0,
        inputLabel: ChannelLabel? = nil,
        outputLabel: ChannelLabel? = nil
    ) {
        self.inputChannel = inputChannel
        self.outputChannel = outputChannel
        self.gain = gain
        self.inputLabel = inputLabel
        self.outputLabel = outputLabel
    }
}
