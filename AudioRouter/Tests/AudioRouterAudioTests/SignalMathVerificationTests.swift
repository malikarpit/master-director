import Testing
import Foundation
import AudioRouterCore
import AudioRouterDiagnostics
@testable import AudioRouterAudio

@Suite("Signal Math & DSP Verification Tests")
struct SignalMathVerificationTests {

    // MARK: - Gain & Decibel Verification

    @Test("Gain Scaling: Unity (0 dB), Attenuation (-6.02 dB), Boost (+6.02 dB), and Silence (-inf dB)")
    func testGainScalingAndDecibels() throws {
        let renderer = DeterministicAudioRenderer()
        let srcID = SourceID()
        let dstID = DestinationID()

        let baseSine = DeterministicSignalGenerator.sine(channels: 2, frames: 512, frequency: 1000.0, sampleRate: 48000.0, amplitude: 0.5)
        let baseRMS = baseSine.rms()

        // 1. Unity Gain (1.0 = 0 dB)
        let routeUnity = Route(sourceID: srcID, destinationID: dstID, gain: 1.0)
        let outUnity = try renderer.render(
            routes: [routeUnity],
            sources: [srcID: baseSine],
            destinationChannelCounts: [dstID: 2]
        )[dstID]
        #expect(outUnity?.channels == baseSine.channels)
        #expect(abs((outUnity?.rms() ?? 0) - baseRMS) < 1e-6)

        // 2. Halved Gain (0.5 = -6.02 dB)
        let routeHalf = Route(sourceID: srcID, destinationID: dstID, gain: 0.5)
        let outHalf = try renderer.render(
            routes: [routeHalf],
            sources: [srcID: baseSine],
            destinationChannelCounts: [dstID: 2]
        )[dstID]
        #expect(abs((outHalf?.rms() ?? 0) - (baseRMS * 0.5)) < 1e-5)
        #expect(abs((outHalf?.peak() ?? 0) - 0.25) < 1e-5)

        // 3. Double Gain (2.0 = +6.02 dB)
        let routeDouble = Route(sourceID: srcID, destinationID: dstID, gain: 2.0)
        let outDouble = try renderer.render(
            routes: [routeDouble],
            sources: [srcID: baseSine],
            destinationChannelCounts: [dstID: 2]
        )[dstID]
        #expect(abs((outDouble?.rms() ?? 0) - (baseRMS * 2.0)) < 1e-5)
        #expect(abs((outDouble?.peak() ?? 0) - 1.0) < 1e-5)

        // 4. Zero Gain (0.0 = -inf dB)
        let routeSilence = Route(sourceID: srcID, destinationID: dstID, gain: 0.0)
        let outSilence = try renderer.render(
            routes: [routeSilence],
            sources: [srcID: baseSine],
            destinationChannelCounts: [dstID: 2]
        )[dstID]
        #expect(outSilence?.isSilent() == true)
    }

    // MARK: - Mute Verification

    @Test("Mute Functionality: isMuted outputs bit-exact silence regardless of gain")
    func testMuteSuppressesAllSignal() throws {
        let renderer = DeterministicAudioRenderer()
        let srcID = SourceID()
        let dstID = DestinationID()

        let baseNoise = DeterministicSignalGenerator.noise(channels: 2, frames: 512, seed: 999, amplitude: 1.0)

        // Route with gain = 2.0 but isMuted = true
        let mutedRoute = Route(sourceID: srcID, destinationID: dstID, gain: 2.0, isMuted: true)
        let output = try renderer.render(
            routes: [mutedRoute],
            sources: [srcID: baseNoise],
            destinationChannelCounts: [dstID: 2]
        )[dstID]

        #expect(output != nil)
        #expect(output?.isSilent() == true)
        #expect(output?.peak() == 0.0)
        #expect(output?.rms() == 0.0)
    }

    // MARK: - Linear Pan Law Verification

    @Test("Pan Law Distribution: Center, Hard Left, Hard Right, and Fractional Pan")
    func testLinearPanLawDistribution() throws {
        let renderer = DeterministicAudioRenderer()
        let srcID = SourceID()
        let dstID = DestinationID()

        let monoImpulse = DeterministicAudioBuffer(channels: [[1.0], [1.0]])

        // 1. Center Pan (0.0): Left = 1.0, Right = 1.0
        let routeCenter = Route(sourceID: srcID, destinationID: dstID, balance: 0.0)
        let outCenter = try renderer.render(routes: [routeCenter], sources: [srcID: monoImpulse], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outCenter?.channels[0][0] == 1.0)
        #expect(outCenter?.channels[1][0] == 1.0)

        // 2. Hard Left (-1.0): Left = 1.0, Right = 0.0
        let routeLeft = Route(sourceID: srcID, destinationID: dstID, balance: -1.0)
        let outLeft = try renderer.render(routes: [routeLeft], sources: [srcID: monoImpulse], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outLeft?.channels[0][0] == 1.0)
        #expect(outLeft?.channels[1][0] == 0.0)

        // 3. Hard Right (+1.0): Left = 0.0, Right = 1.0
        let routeRight = Route(sourceID: srcID, destinationID: dstID, balance: 1.0)
        let outRight = try renderer.render(routes: [routeRight], sources: [srcID: monoImpulse], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outRight?.channels[0][0] == 0.0)
        #expect(outRight?.channels[1][0] == 1.0)

        // 4. Fractional Pan (-0.5): Left = 1.0, Right = 0.5 (1.0 + pan)
        let routePartialLeft = Route(sourceID: srcID, destinationID: dstID, balance: -0.5)
        let outPartialLeft = try renderer.render(routes: [routePartialLeft], sources: [srcID: monoImpulse], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outPartialLeft?.channels[0][0] == 1.0)
        #expect(abs((outPartialLeft?.channels[1][0] ?? 0) - 0.5) < 1e-6)

        // 5. Fractional Pan (+0.5): Left = 0.5 (1.0 - pan), Right = 1.0
        let routePartialRight = Route(sourceID: srcID, destinationID: dstID, balance: 0.5)
        let outPartialRight = try renderer.render(routes: [routePartialRight], sources: [srcID: monoImpulse], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(abs((outPartialRight?.channels[0][0] ?? 0) - 0.5) < 1e-6)
        #expect(outPartialRight?.channels[1][0] == 1.0)
    }

    // MARK: - Channel Remapping Presets

    @Test("Channel Remapping: Swap, Mono-to-Stereo, Stereo Fold-down, and 5.1 Downmix")
    func testChannelRemappingPresets() throws {
        let renderer = DeterministicAudioRenderer()
        let srcID = SourceID()
        let dstID = DestinationID()

        // 1. Channel Swap (L -> R, R -> L)
        let stereoSource = DeterministicAudioBuffer(channels: [
            [0.2, 0.4],  // Left
            [0.8, 0.9]   // Right
        ])
        let routeSwap = Route(sourceID: srcID, destinationID: dstID, channelMapping: .channelSwap)
        let outSwap = try renderer.render(routes: [routeSwap], sources: [srcID: stereoSource], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outSwap?.channels[0] == stereoSource.channels[1])
        #expect(outSwap?.channels[1] == stereoSource.channels[0])

        // 2. Mono to Stereo Duplication
        let monoSource = DeterministicAudioBuffer(channels: [[0.7, 0.3]])
        let routeMonoToStereo = Route(sourceID: srcID, destinationID: dstID, channelMapping: .monoToStereo)
        let outMono = try renderer.render(routes: [routeMonoToStereo], sources: [srcID: monoSource], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outMono?.channels[0] == monoSource.channels[0])
        #expect(outMono?.channels[1] == monoSource.channels[0])

        // 3. Stereo Fold-Down to Mono (0.5 L + 0.5 R on both outputs)
        let routeFoldDown = Route(sourceID: srcID, destinationID: dstID, channelMapping: .stereoFoldDownMono)
        let outFoldDown = try renderer.render(routes: [routeFoldDown], sources: [srcID: stereoSource], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(abs((outFoldDown?.channels[0][0] ?? 0) - 0.5) < 1e-6) // 0.5*0.2 + 0.5*0.8 = 0.5
        #expect(abs((outFoldDown?.channels[1][0] ?? 0) - 0.5) < 1e-6)
        #expect(abs((outFoldDown?.channels[0][1] ?? 0) - 0.65) < 1e-6) // 0.5*0.4 + 0.5*0.9 = 0.65
        #expect(abs((outFoldDown?.channels[1][1] ?? 0) - 0.65) < 1e-6)

        // 4. Stereo to Quad
        let routeQuad = Route(sourceID: srcID, destinationID: dstID, channelMapping: .stereoToQuad)
        let outQuad = try renderer.render(routes: [routeQuad], sources: [srcID: stereoSource], destinationChannelCounts: [dstID: 4])[dstID]
        #expect(outQuad?.channelCount == 4)
        #expect(outQuad?.channels[0] == stereoSource.channels[0]) // Front L
        #expect(outQuad?.channels[1] == stereoSource.channels[1]) // Front R
        #expect(outQuad?.channels[2] == stereoSource.channels[0]) // Rear L
        #expect(outQuad?.channels[3] == stereoSource.channels[1]) // Rear R

        // 5. 5.1 Surround Downmix (ITU-R BS.775: L = L + 0.707 C + 0.707 Ls, R = R + 0.707 C + 0.707 Rs)
        // 6 channels: 0=L, 1=R, 2=C, 3=LFE, 4=Ls, 5=Rs
        var surround51 = DeterministicAudioBuffer.zero(channels: 6, frames: 1)
        surround51.channels[2][0] = 1.0 // Unit impulse on Center channel

        let routeSurround = Route(sourceID: srcID, destinationID: dstID, channelMapping: .surround51ToStereo)
        let outSurroundCenter = try renderer.render(routes: [routeSurround], sources: [srcID: surround51], destinationChannelCounts: [dstID: 2])[dstID]
        // Center should appear equally on Left and Right at 0.7071
        #expect(abs((outSurroundCenter?.channels[0][0] ?? 0) - 0.7071) < 1e-4)
        #expect(abs((outSurroundCenter?.channels[1][0] ?? 0) - 0.7071) < 1e-4)

        // Unit impulse on Left Surround (channel 4)
        var surroundLs = DeterministicAudioBuffer.zero(channels: 6, frames: 1)
        surroundLs.channels[4][0] = 1.0
        let outSurroundLs = try renderer.render(routes: [routeSurround], sources: [srcID: surroundLs], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(abs((outSurroundLs?.channels[0][0] ?? 0) - 0.7071) < 1e-4)
        #expect((outSurroundLs?.channels[1][0] ?? 0) == 0.0)
    }

    // MARK: - Brickwall Limiter & Headroom Protection

    @Test("Anti-Clipping Limiter: Compresses hot summing signals softly below 1.0 ceiling")
    func testAntiClippingLimiterHeadroom() throws {
        let renderer = DeterministicAudioRenderer()
        let src1 = SourceID()
        let src2 = SourceID()
        let dst = DestinationID()

        // Two sine waves of amplitude 0.8 summing to peak ~1.6 without limiter
        let tone1 = DeterministicSignalGenerator.sine(channels: 2, frames: 512, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)
        let tone2 = DeterministicSignalGenerator.sine(channels: 2, frames: 512, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)

        let routes = [
            Route(sourceID: src1, destinationID: dst),
            Route(sourceID: src2, destinationID: dst)
        ]

        // Without limiter: peak reaches 1.6
        let unconstrained = try renderer.render(
            routes: routes,
            sources: [src1: tone1, src2: tone2],
            destinationChannelCounts: [dst: 2],
            isLimiterEnabled: false
        )[dst]
        #expect(abs((unconstrained?.peak() ?? 0) - 1.6) < 1e-4)

        // With limiter: peak is strictly < 1.0 (headroom protected!)
        let constrained = try renderer.render(
            routes: routes,
            sources: [src1: tone1, src2: tone2],
            destinationChannelCounts: [dst: 2],
            isLimiterEnabled: true
        )[dst]
        guard let limitedOut = constrained else {
            Issue.record("Missing constrained output")
            return
        }

        #expect(limitedOut.peak() <= 1.0)
        #expect(limitedOut.peak() >= 0.95) // Engaged soft knee

        // Verify transparency: samples strictly below 0.95 remain completely unaltered
        let lowTone = DeterministicSignalGenerator.sine(channels: 2, frames: 512, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.5)
        let lowLimited = try renderer.render(
            routes: [Route(sourceID: src1, destinationID: dst)],
            sources: [src1: lowTone],
            destinationChannelCounts: [dst: 2],
            isLimiterEnabled: true
        )[dst]
        #expect(lowLimited?.channels == lowTone.channels)
    }

    // MARK: - Sample Rate Conversion (Resampling) Verification

    @Test("Sample Rate Conversion: Preserves pitch and frequency across 44.1 kHz <-> 48.0 kHz boundaries")
    func testSampleRateConversionFrequencyPreservation() throws {
        let renderer = DeterministicAudioRenderer()
        let srcID = SourceID()
        let dstID = DestinationID()

        // 440 Hz pure tone at 44.1 kHz (source rate)
        let sourceSine = DeterministicSignalGenerator.sine(
            channels: 2,
            frames: 4410, // exactly 0.1s
            frequency: 440.0,
            sampleRate: 44100.0,
            amplitude: 0.8
        )

        let route = Route(sourceID: srcID, destinationID: dstID)
        let srcFormat = AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2)
        let dstFormat = AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2)

        let rendered = try renderer.render(
            routes: [route],
            sources: [srcID: sourceSine],
            destinationChannelCounts: [dstID: 2],
            sourceFormats: [srcID: srcFormat],
            destinationFormats: [dstID: dstFormat]
        )[dstID]

        guard let output = rendered else {
            Issue.record("Expected rendered output with sample rate conversion")
            return
        }

        // Expected output frames: ~4800 frames for 0.1s
        #expect(output.frameCount > 4790 && output.frameCount < 4810)

        // Accelerate FFT: verify detected peak is within 15 Hz of 440 Hz
        let result = SpectralAnalyzer.analyze(samples: output.channels[0], sampleRate: 48000.0, fftSize: 4096)
        #expect(result.hasPeak(near: 440.0, toleranceHz: 15.0))
    }
}
