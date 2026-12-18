import Foundation
import AudioRouterCore

/// A planar floating-point buffer used by the deterministic execution backend.
public struct DeterministicAudioBuffer: Sendable, Equatable {
    public var channels: [[Float]]

    public init(channels: [[Float]]) {
        self.channels = channels
    }

    public init(repeating value: Float = 0.0, channels: Int, frames: Int) {
        self.channels = Array(repeating: Array(repeating: value, count: frames), count: channels)
    }

    public static func zero(channels: Int, frames: Int) -> DeterministicAudioBuffer {
        DeterministicAudioBuffer(repeating: 0.0, channels: channels, frames: frames)
    }

    public var channelCount: Int { channels.count }
    public var frameCount: Int { channels.first?.count ?? 0 }

    public func channel(_ index: Int) -> [Float] {
        guard index >= 0 && index < channels.count else { return [] }
        return channels[index]
    }

    public func peak(channel: Int) -> Float {
        guard channel >= 0 && channel < channels.count else { return 0.0 }
        return channels[channel].reduce(0.0) { max($0, abs($1)) }
    }

    public func peak() -> Float {
        channels.reduce(0.0) { currentMax, ch in
            max(currentMax, ch.reduce(0.0) { max($0, abs($1)) })
        }
    }

    public func rms(channel: Int) -> Float {
        guard channel >= 0 && channel < channels.count, !channels[channel].isEmpty else { return 0.0 }
        let sumSq = channels[channel].reduce(0.0) { $0 + ($1 * $1) }
        return sqrt(sumSq / Float(channels[channel].count))
    }

    public func rms() -> Float {
        let totalSamples = channels.reduce(0) { $0 + $1.count }
        guard totalSamples > 0 else { return 0.0 }
        let sumSq = channels.reduce(0.0) { acc, ch in
            acc + ch.reduce(0.0) { $0 + ($1 * $1) }
        }
        return sqrt(sumSq / Float(totalSamples))
    }

    public func isSilent(threshold: Float = 1e-6) -> Bool {
        peak() <= threshold
    }

    public func scaled(by gain: Float) -> DeterministicAudioBuffer {
        DeterministicAudioBuffer(channels: channels.map { ch in ch.map { $0 * gain } })
    }

    public mutating func add(_ other: DeterministicAudioBuffer, gain: Float = 1.0) {
        let commonChannels = min(self.channelCount, other.channelCount)
        for c in 0..<commonChannels {
            let commonFrames = min(self.channels[c].count, other.channels[c].count)
            for f in 0..<commonFrames {
                self.channels[c][f] += other.channels[c][f] * gain
            }
        }
    }

    public func subBuffer(from startFrame: Int, frameCount count: Int) -> DeterministicAudioBuffer {
        let sliced = channels.map { ch -> [Float] in
            guard startFrame < ch.count else { return [] }
            let end = min(startFrame + count, ch.count)
            return Array(ch[startFrame..<end])
        }
        return DeterministicAudioBuffer(channels: sliced)
    }

    /// Inverts signal phase (multiplies all samples by -1.0) for phase cancellation testing.
    public func inverted() -> DeterministicAudioBuffer {
        DeterministicAudioBuffer(channels: channels.map { ch in ch.map { -$0 } })
    }

    /// Soft-knee brickwall limiter matching the native real-time DSP kernel:
    /// Transparent below `threshold` (default 0.95), smooth tanh saturation between 0.95 and 1.0,
    /// strictly guaranteeing peak < ceiling (default 1.0).
    public func limited(ceiling: Float = 1.0, threshold: Float = 0.95) -> DeterministicAudioBuffer {
        let margin = ceiling - threshold
        guard margin > 0 else { return self }
        let processed = channels.map { ch -> [Float] in
            ch.map { sample in
                if sample > threshold {
                    return threshold + margin * tanhf((sample - threshold) / margin)
                } else if sample < -threshold {
                    return -threshold - margin * tanhf((-sample - threshold) / margin)
                }
                return sample
            }
        }
        return DeterministicAudioBuffer(channels: processed)
    }

    /// Count of individual samples strictly exceeding `threshold` (default 1.0).
    public func clippedSampleCount(threshold: Float = 1.0) -> Int {
        channels.reduce(0) { total, ch in
            total + ch.reduce(0) { count, s in
                abs(s) > threshold ? count + 1 : count
            }
        }
    }

    /// True if any sample in this buffer strictly exceeds `threshold` (default 1.0).
    public func isClipping(threshold: Float = 1.0) -> Bool {
        clippedSampleCount(threshold: threshold) > 0
    }

    /// Applies the specified output safety policy to this buffer.
    public func applyingSafetyPolicy(_ policy: OutputSafetyPolicy, ceiling: Float = 1.0, threshold: Float = 0.95) -> DeterministicAudioBuffer {
        switch policy {
        case .hardClip:
            return DeterministicAudioBuffer(channels: channels.map { ch in
                ch.map { min(ceiling, max(-ceiling, $0)) }
            })
        case .softSaturate:
            return DeterministicAudioBuffer(channels: channels.map { ch in
                ch.map { tanhf($0 / ceiling) * ceiling }
            })
        case .limiter:
            return limited(ceiling: ceiling, threshold: threshold)
        case .passthrough:
            return self
        }
    }
}

/// Sample-level renderer for testing direct routing semantics without Core Audio.
///
/// This backend intentionally has no timing or device behavior. It verifies the
/// graph's signal math before the same semantics are implemented in native I/O.
public struct DeterministicAudioRenderer: Sendable {
    public init() {}

    public func render(
        routes: [Route],
        sources: [SourceID: DeterministicAudioBuffer],
        destinationChannelCounts: [DestinationID: Int],
        sourceFormats: [SourceID: AudioFormatDescriptor] = [:],
        destinationFormats: [DestinationID: AudioFormatDescriptor] = [:],
        isLimiterEnabled: Bool = false
    ) throws -> [DestinationID: DeterministicAudioBuffer] {
        var rendered: [DestinationID: DeterministicAudioBuffer] = [:]
        var connections: Set<RouteConnection> = []

        for route in routes where route.enabled && route.desiredState == .active {
            let connection = RouteConnection(source: route.sourceID, destination: route.destinationID)
            guard connections.insert(connection).inserted else {
                throw AudioRouterError.graphValidationError(
                    .duplicateRoute(source: route.sourceID, destination: route.destinationID)
                )
            }

            guard let source = sources[route.sourceID] else {
                throw AudioRouterError.sourceUnavailable(route.sourceID)
            }
            guard let destinationChannelCount = destinationChannelCounts[route.destinationID],
                  destinationChannelCount > 0 else {
                throw AudioRouterError.destinationUnavailable(route.destinationID)
            }
            guard source.channelCount > 0,
                  source.channels.allSatisfy({ $0.count == source.frameCount }) else {
                throw AudioRouterError.executionFailed("Source buffer channels have inconsistent frame counts.")
            }

            var routeSource = source
            if let sourceFormat = sourceFormats[route.sourceID],
               let destinationFormat = destinationFormats[route.destinationID],
               sourceFormat.requiresSampleRateConversion(to: destinationFormat) {
                routeSource = try DeterministicAudioResampler().resample(
                    source,
                    from: sourceFormat.sampleRate,
                    to: destinationFormat.sampleRate
                )
            }

            var destination = rendered[route.destinationID] ?? DeterministicAudioBuffer(
                channels: Array(repeating: Array(repeating: 0.0, count: routeSource.frameCount), count: destinationChannelCount)
            )
            guard destination.channelCount == destinationChannelCount,
                  destination.frameCount == routeSource.frameCount else {
                throw AudioRouterError.executionFailed("Destination routes must use one frame count.")
            }
            guard route.channelMapping.isValid(inputCount: routeSource.channelCount, outputCount: destinationChannelCount) else {
                throw AudioRouterError.graphValidationError(.invalidChannelMapping(route.id))
            }

            let routeGain = route.isMuted ? 0.0 : min(2.0, max(0.0, route.gain))
            for mapping in route.channelMapping.mappings {
                let panGain = panGain(for: mapping.outputChannel, pan: route.balance)
                let gain = routeGain * mapping.gain * panGain
                let input = routeSource.channels[mapping.inputChannel]
                for frame in 0..<routeSource.frameCount {
                    destination.channels[mapping.outputChannel][frame] += input[frame] * gain
                }
            }
            rendered[route.destinationID] = destination
        }

        if isLimiterEnabled {
            for (destID, buf) in rendered {
                rendered[destID] = buf.limited()
            }
        }

        return rendered
    }

    private func isValidMapping(
        _ mapping: ChannelMapping,
        sourceChannels: Int,
        destinationChannels: Int
    ) -> Bool {
        !mapping.mappings.isEmpty && mapping.mappings.allSatisfy { channelMap in
            channelMap.inputChannel >= 0 &&
            channelMap.inputChannel < sourceChannels &&
            channelMap.outputChannel >= 0 &&
            channelMap.outputChannel < destinationChannels &&
            channelMap.gain.isFinite
        }
    }

    private func panGain(for outputChannel: Int, pan: Float) -> Float {
        guard (-1...1).contains(pan) else { return 0.0 }
        if outputChannel == 0, pan > 0 { return 1.0 - pan }
        if outputChannel == 1, pan < 0 { return 1.0 + pan }
        return 1.0
    }

    private struct RouteConnection: Hashable {
        let source: SourceID
        let destination: DestinationID
    }
}
