import Foundation

/// Pure deterministic mathematical signal generator for unit testing and simulation.
///
/// Guaranteed to produce bit-identical sample buffers across all architectures and runs
/// without calling any platform audio frameworks or allocating system resources.
public struct DeterministicSignalGenerator: Sendable {

    public init() {}

    /// Generates absolute mathematical silence (all zeroes) across channels and frames.
    public static func silence(channels: Int, frames: Int) -> DeterministicAudioBuffer {
        DeterministicAudioBuffer.zero(channels: channels, frames: frames)
    }

    /// Generates a single unit impulse (Dirac delta) at a specific frame position.
    ///
    /// Useful for impulse response testing, delay line alignment, and latency compensation checks.
    public static func impulse(
        channels: Int,
        frames: Int,
        atFrame: Int = 0,
        amplitude: Float = 1.0
    ) -> DeterministicAudioBuffer {
        var chs: [[Float]] = []
        for _ in 0..<channels {
            var samples = [Float](repeating: 0.0, count: frames)
            if atFrame >= 0 && atFrame < frames {
                samples[atFrame] = amplitude
            }
            chs.append(samples)
        }
        return DeterministicAudioBuffer(channels: chs)
    }

    /// Convenience Dirac delta impulse generator.
    public static func impulse(
        atFrame: Int,
        totalFrames: Int,
        channels: Int = 2,
        amplitude: Float = 1.0
    ) -> DeterministicAudioBuffer {
        impulse(channels: channels, frames: totalFrames, atFrame: atFrame, amplitude: amplitude)
    }

    /// Generates an analytical sine wave of exact frequency, sample rate, amplitude, and phase.
    public static func sine(
        channels: Int,
        frames: Int,
        frequency: Double,
        sampleRate: Double,
        amplitude: Float = 1.0,
        phase: Double = 0.0
    ) -> DeterministicAudioBuffer {
        guard sampleRate > 0 else {
            return DeterministicAudioBuffer.zero(channels: channels, frames: frames)
        }
        let deltaPhase = 2.0 * Double.pi * frequency / sampleRate
        var samples = [Float](repeating: 0.0, count: frames)
        for f in 0..<frames {
            samples[f] = Float(sin(phase + (Double(f) * deltaPhase))) * amplitude
        }
        return DeterministicAudioBuffer(channels: Array(repeating: samples, count: channels))
    }

    /// Generates a sine wave buffer by duration in seconds.
    public static func sine(
        frequency: Double,
        sampleRate: Double = 48000.0,
        durationSeconds: Double = 0.1,
        amplitude: Float = 1.0,
        channels: Int = 2
    ) -> DeterministicAudioBuffer {
        let frames = Int(durationSeconds * sampleRate)
        return sine(channels: channels, frames: frames, frequency: frequency, sampleRate: sampleRate, amplitude: amplitude)
    }

    /// Generates deterministic white noise uniformly distributed in [-amplitude, +amplitude]
    /// using a fixed 64-bit XorShift algorithm seeded with a specific value.
    public static func noise(
        channels: Int,
        frames: Int,
        seed: UInt64 = 0x1234567890ABCDEF,
        amplitude: Float = 1.0
    ) -> DeterministicAudioBuffer {
        var prng = XorShift64Star(seed: seed)
        var chs: [[Float]] = []
        for _ in 0..<channels {
            var samples = [Float](repeating: 0.0, count: frames)
            for f in 0..<frames {
                samples[f] = prng.nextFloat() * amplitude
            }
            chs.append(samples)
        }
        return DeterministicAudioBuffer(channels: chs)
    }

    /// Convenience seeded noise with default channel count.
    public static func seededNoise(
        seed: UInt64 = 0x1234567890ABCDEF,
        frames: Int,
        channels: Int = 2,
        amplitude: Float = 1.0
    ) -> DeterministicAudioBuffer {
        noise(channels: channels, frames: frames, seed: seed, amplitude: amplitude)
    }

    /// Generates a multichannel test pattern where each channel $c$ contains a distinct harmonic
    /// frequency $f_c = \text{baseFrequency} \times (c + 1)$.
    ///
    /// Enables instantaneous verification of channel swizzling, panning, and cross-channel bleed.
    public static func multichannelPattern(
        channels: Int,
        frames: Int,
        baseFrequency: Double = 440.0,
        sampleRate: Double = 48000.0
    ) -> DeterministicAudioBuffer {
        guard sampleRate > 0 else {
            return DeterministicAudioBuffer.zero(channels: channels, frames: frames)
        }
        var chs: [[Float]] = []
        for c in 0..<channels {
            let freq = baseFrequency * Double(c + 1)
            let deltaPhase = 2.0 * Double.pi * freq / sampleRate
            var samples = [Float](repeating: 0.0, count: frames)
            for f in 0..<frames {
                samples[f] = Float(sin(Double(f) * deltaPhase))
            }
            chs.append(samples)
        }
        return DeterministicAudioBuffer(channels: chs)
    }

    /// Generates a channel identification pattern where channel $c$ has an impulse at frame $c$.
    ///
    /// Allows sample-exact tracing of which input channel arrives at which output channel.
    public static func channelIDPattern(
        channels: Int,
        frames: Int
    ) -> DeterministicAudioBuffer {
        var chs: [[Float]] = []
        for c in 0..<channels {
            var samples = [Float](repeating: 0.0, count: frames)
            let targetFrame = c % max(1, frames)
            samples[targetFrame] = 1.0
            chs.append(samples)
        }
        return DeterministicAudioBuffer(channels: chs)
    }
}

// MARK: - Internal Architecture-Independent Deterministic PRNG

private struct XorShift64Star {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x853c49e6748fea9b : seed
    }

    mutating func nextFloat() -> Float {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        let result = state &* 0x2545F4914F6CDD1D
        let u32 = UInt32(truncatingIfNeeded: result >> 32)
        let unit = Float(u32) / Float(UInt32.max) // [0.0, 1.0]
        return (unit * 2.0) - 1.0                 // [-1.0, 1.0]
    }
}
