import Testing
@testable import AudioRouterCore

@Suite("Audio Format Negotiation Tests")
struct AudioFormatNegotiationTests {
    @Test("Prefers the destination sample rate when supported")
    func prefersDestinationRate() throws {
        let source = AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2)
        let destination = AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2)

        let result = try AudioFormatNegotiator.negotiate(
            source: source,
            destination: destination,
            supportedSampleRates: [SampleRateRange(singleRate: 44100.0), SampleRateRange(singleRate: 48000.0)]
        )

        #expect(result.processingSampleRate == 48000.0)
        #expect(result.requiresSampleRateConversion)
        #expect(!result.requiresChannelConversion)
    }

    @Test("Falls back to the source rate when destination rate is unavailable")
    func fallsBackToSourceRate() throws {
        let source = AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2)
        let destination = AudioFormatDescriptor(sampleRate: 96000.0, channelCount: 2)

        let result = try AudioFormatNegotiator.negotiate(
            source: source,
            destination: destination,
            supportedSampleRates: [SampleRateRange(singleRate: 44100.0)]
        )

        #expect(result.processingSampleRate == 44100.0)
        #expect(!result.requiresSampleRateConversion)
    }

    @Test("Reports channel and clock conversion requirements")
    func reportsConversionRequirements() throws {
        let source = AudioFormatDescriptor(
            sampleRate: 48000.0,
            channelCount: 2,
            clockDomain: 10
        )
        let destination = AudioFormatDescriptor(
            sampleRate: 48000.0,
            channelCount: 6,
            clockDomain: 20
        )

        let result = try AudioFormatNegotiator.negotiate(source: source, destination: destination)

        #expect(result.requiresChannelConversion)
        #expect(result.requiresClockDriftManagement)
    }

    @Test("Rejects formats with no supported processing rate")
    func rejectsUnsupportedRates() {
        let source = AudioFormatDescriptor(sampleRate: 44100.0)
        let destination = AudioFormatDescriptor(sampleRate: 48000.0)

        #expect(throws: AudioFormatNegotiationError.noSupportedSampleRate(source: 44100.0, destination: 48000.0)) {
            try AudioFormatNegotiator.negotiate(
                source: source,
                destination: destination,
                supportedSampleRates: [SampleRateRange(singleRate: 96000.0)]
            )
        }
    }
}
