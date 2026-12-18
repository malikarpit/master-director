import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("Deterministic Signal Generator & Buffer Arithmetic Tests")
struct DeterministicSignalGeneratorTests {

    @Test("Silence Generation produces bit-exact zero buffers across channels")
    func testSilenceGeneration() {
        let buffer = DeterministicSignalGenerator.silence(channels: 4, frames: 256)

        #expect(buffer.channelCount == 4)
        #expect(buffer.frameCount == 256)
        #expect(buffer.peak() == 0.0)
        #expect(buffer.rms() == 0.0)
        #expect(buffer.isSilent() == true)

        for c in 0..<4 {
            #expect(buffer.channel(c).allSatisfy { $0 == 0.0 })
            #expect(buffer.peak(channel: c) == 0.0)
            #expect(buffer.rms(channel: c) == 0.0)
        }
    }

    @Test("Impulse Generation places unit sample at designated frame")
    func testImpulseGeneration() {
        let impulseFrame = 42
        let amplitude: Float = 0.85
        let buffer = DeterministicSignalGenerator.impulse(
            channels: 2,
            frames: 128,
            atFrame: impulseFrame,
            amplitude: amplitude
        )

        #expect(buffer.channelCount == 2)
        #expect(buffer.frameCount == 128)
        #expect(buffer.peak() == amplitude)
        #expect(buffer.isSilent() == false)

        for c in 0..<2 {
            let ch = buffer.channel(c)
            #expect(ch[impulseFrame] == amplitude)
            #expect(ch[impulseFrame - 1] == 0.0)
            #expect(ch[impulseFrame + 1] == 0.0)

            // Expected RMS for single impulse in N frames is A / sqrt(N)
            let expectedRMS = amplitude / sqrt(128.0)
            #expect(abs(buffer.rms(channel: c) - expectedRMS) < 1e-4)
        }
    }

    @Test("Sine Wave Generation produces correct frequency, amplitude, and RMS power")
    func testSineGeneration() {
        let sampleRate = 48000.0
        let frequency = 1000.0
        let frames = 480 // Exactly 10 cycles
        let amplitude: Float = 1.0

        let buffer = DeterministicSignalGenerator.sine(
            channels: 2,
            frames: frames,
            frequency: frequency,
            sampleRate: sampleRate,
            amplitude: amplitude
        )

        #expect(buffer.channelCount == 2)
        #expect(buffer.frameCount == frames)
        #expect(abs(buffer.peak() - 1.0) < 0.001)

        // RMS of pure sine of amplitude 1.0 across full integer cycles is exactly 1/sqrt(2) ≈ 0.7071
        let expectedRMS: Float = 1.0 / sqrt(2.0)
        #expect(abs(buffer.rms() - expectedRMS) < 0.005)

        // Phase offset: phase = π/2 produces cosine (starts at 1.0)
        let cosineBuffer = DeterministicSignalGenerator.sine(
            channels: 1,
            frames: frames,
            frequency: frequency,
            sampleRate: sampleRate,
            amplitude: 1.0,
            phase: Double.pi / 2.0
        )
        #expect(abs(cosineBuffer.channel(0)[0] - 1.0) < 1e-5)
    }

    @Test("Seeded Noise is 100% bit-identical and reproducible across identical seeds")
    func testSeededNoiseDeterminism() {
        let seedA: UInt64 = 0xCAFE_BABE_DEAD_BEEF
        let seedB: UInt64 = 0x1234_5678_9ABC_DEF0

        let buf1 = DeterministicSignalGenerator.noise(channels: 2, frames: 512, seed: seedA)
        let buf2 = DeterministicSignalGenerator.noise(channels: 2, frames: 512, seed: seedA)
        let buf3 = DeterministicSignalGenerator.noise(channels: 2, frames: 512, seed: seedB)

        // Exact reproducibility: identical seeds produce bit-identical buffers
        #expect(buf1 == buf2)
        #expect(buf1.channels == buf2.channels)

        // Independent seeds produce distinct signals
        #expect(buf1 != buf3)

        // Signal bounds and statistics
        #expect(buf1.peak() <= 1.0)
        #expect(buf1.peak() > 0.8)
        #expect(buf1.isSilent() == false)
    }

    @Test("Multichannel Pattern assigns distinct orthogonal harmonic to each channel")
    func testMultichannelPattern() {
        let channels = 6 // 5.1 surround
        let frames = 512
        let buffer = DeterministicSignalGenerator.multichannelPattern(
            channels: channels,
            frames: frames,
            baseFrequency: 100.0,
            sampleRate: 48000.0
        )

        #expect(buffer.channelCount == 6)
        #expect(buffer.frameCount == 512)

        // Verify that every channel has distinct audio data
        for c1 in 0..<channels {
            for c2 in (c1 + 1)..<channels {
                #expect(buffer.channel(c1) != buffer.channel(c2), "Channels \(c1) and \(c2) must have distinct frequencies")
            }
        }
    }

    @Test("Channel ID Pattern creates unique impulse per channel for routing tracing")
    func testChannelIDPattern() {
        let channels = 4
        let frames = 16
        let buffer = DeterministicSignalGenerator.channelIDPattern(channels: channels, frames: frames)

        #expect(buffer.channelCount == 4)
        for c in 0..<channels {
            let ch = buffer.channel(c)
            #expect(ch[c] == 1.0, "Channel \(c) must have pulse at frame \(c)")
            for f in 0..<frames where f != c {
                #expect(ch[f] == 0.0)
            }
        }
    }

    @Test("Buffer Arithmetic: Scaling, Addition, Slicing, and Metrics")
    func testBufferArithmetic() {
        var bufA = DeterministicAudioBuffer(channels: [[1.0, 2.0, 3.0], [0.5, 1.0, 1.5]])
        let bufB = DeterministicAudioBuffer(channels: [[0.5, 0.5, 0.5], [1.0, 1.0, 1.0]])

        // Slicing
        let slice = bufA.subBuffer(from: 1, frameCount: 2)
        #expect(slice.channelCount == 2)
        #expect(slice.frameCount == 2)
        #expect(slice.channel(0) == [2.0, 3.0])
        #expect(slice.channel(1) == [1.0, 1.5])

        // Scaling
        let scaled = bufA.scaled(by: 2.0)
        #expect(scaled.channel(0) == [2.0, 4.0, 6.0])
        #expect(scaled.peak() == 6.0)

        // In-place addition
        bufA.add(bufB, gain: 2.0)
        #expect(bufA.channel(0) == [2.0, 3.0, 4.0]) // [1.0 + 1.0, 2.0 + 1.0, 3.0 + 1.0]
        #expect(bufA.channel(1) == [2.5, 3.0, 3.5]) // [0.5 + 2.0, 1.0 + 2.0, 1.5 + 2.0]

        // Invalid channel index safety
        #expect(bufA.channel(-1).isEmpty)
        #expect(bufA.channel(99).isEmpty)
        #expect(bufA.peak(channel: 99) == 0.0)
        #expect(bufA.rms(channel: 99) == 0.0)
    }
}
