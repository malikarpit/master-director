import Testing
@testable import AudioRouterAudio

@Suite("Deterministic Audio Resampler Tests")
struct DeterministicAudioResamplerTests {
    @Test("Leaves an already matching sample rate unchanged")
    func identityRate() throws {
        let input = DeterministicAudioBuffer(channels: [[0.0, 1.0, 0.0]])

        let output = try DeterministicAudioResampler().resample(
            input,
            from: 48000.0,
            to: 48000.0
        )

        #expect(output == input)
    }

    @Test("Linearly interpolates when upsampling")
    func upsample() throws {
        let input = DeterministicAudioBuffer(channels: [[0.0, 1.0]])

        let output = try DeterministicAudioResampler().resample(
            input,
            from: 24000.0,
            to: 48000.0
        )

        #expect(output.channels.count == 1)
        #expect(output.channels[0].count == 3)
        #expect(abs(output.channels[0][0] - 0.0) < 0.0001)
        #expect(abs(output.channels[0][1] - 0.5) < 0.0001)
        #expect(abs(output.channels[0][2] - 1.0) < 0.0001)
    }

    @Test("Selects source samples when downsampling")
    func downsample() throws {
        let input = DeterministicAudioBuffer(channels: [[0.0, 1.0, 2.0, 3.0]])

        let output = try DeterministicAudioResampler().resample(
            input,
            from: 48000.0,
            to: 24000.0
        )

        #expect(output.channels[0] == [0.0, 2.0, 3.0])
    }

    @Test("Rejects invalid sample rates")
    func rejectsInvalidRates() {
        let input = DeterministicAudioBuffer(channels: [[0.0, 1.0]])

        #expect(throws: AudioResamplingError.invalidSampleRate) {
            try DeterministicAudioResampler().resample(input, from: 0.0, to: 48000.0)
        }
    }
}
