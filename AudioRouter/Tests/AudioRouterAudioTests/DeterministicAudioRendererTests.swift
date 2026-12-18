import Testing
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("Deterministic Audio Renderer Tests")
struct DeterministicAudioRendererTests {
    @Test("Renders one source to multiple destinations")
    func rendersFanOut() throws {
        let sourceID = SourceID()
        let firstDestination = DestinationID()
        let secondDestination = DestinationID()
        let routes = [
            Route(sourceID: sourceID, destinationID: firstDestination),
            Route(sourceID: sourceID, destinationID: secondDestination, gain: 0.5)
        ]
        let source = DeterministicAudioBuffer(channels: [[1.0, 0.5], [0.25, -0.5]])

        let output = try DeterministicAudioRenderer().render(
            routes: routes,
            sources: [sourceID: source],
            destinationChannelCounts: [firstDestination: 2, secondDestination: 2]
        )

        #expect(output[firstDestination]?.channels == source.channels)
        #expect(output[secondDestination]?.channels == [[0.5, 0.25], [0.125, -0.25]])
    }

    @Test("Mixes multiple sources into one destination")
    func rendersFanIn() throws {
        let firstSourceID = SourceID()
        let secondSourceID = SourceID()
        let destinationID = DestinationID()
        let routes = [
            Route(sourceID: firstSourceID, destinationID: destinationID),
            Route(sourceID: secondSourceID, destinationID: destinationID)
        ]
        let sources = [
            firstSourceID: DeterministicAudioBuffer(channels: [[0.25, 0.5], [0.0, 0.25]]),
            secondSourceID: DeterministicAudioBuffer(channels: [[0.5, 0.25], [0.25, 0.5]])
        ]

        let output = try DeterministicAudioRenderer().render(
            routes: routes,
            sources: sources,
            destinationChannelCounts: [destinationID: 2]
        )

        #expect(output[destinationID]?.channels == [[0.75, 0.75], [0.25, 0.75]])
    }

    @Test("Applies mute, gain, pan, and channel mapping")
    func rendersRouteControls() throws {
        let sourceID = SourceID()
        let destinationID = DestinationID()
        let mapping = ChannelMapping(mappings: [
            ChannelMap(inputChannel: 0, outputChannel: 1, gain: 0.5)
        ])
        var route = Route(
            sourceID: sourceID,
            destinationID: destinationID,
            gain: 1.5,
            balance: -0.5,
            channelMapping: mapping
        )
        let source = DeterministicAudioBuffer(channels: [[1.0, 2.0], [0.0, 0.0]])

        var output = try DeterministicAudioRenderer().render(
            routes: [route],
            sources: [sourceID: source],
            destinationChannelCounts: [destinationID: 2]
        )
        #expect(output[destinationID]?.channels == [[0.0, 0.0], [0.375, 0.75]])

        route.isMuted = true
        output = try DeterministicAudioRenderer().render(
            routes: [route],
            sources: [sourceID: source],
            destinationChannelCounts: [destinationID: 2]
        )
        #expect(output[destinationID]?.channels == [[0.0, 0.0], [0.0, 0.0]])
    }

    @Test("Resamples a route when source and destination rates differ")
    func rendersWithSampleRateConversion() throws {
        let sourceID = SourceID()
        let destinationID = DestinationID()
        let route = Route(sourceID: sourceID, destinationID: destinationID)
        let sourceFormat = AudioFormatDescriptor(sampleRate: 24000.0, channelCount: 2)
        let destinationFormat = AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2)
        let source = DeterministicAudioBuffer(channels: [[0.0, 1.0], [0.0, 1.0]])

        let output = try DeterministicAudioRenderer().render(
            routes: [route],
            sources: [sourceID: source],
            destinationChannelCounts: [destinationID: 2],
            sourceFormats: [sourceID: sourceFormat],
            destinationFormats: [destinationID: destinationFormat]
        )

        #expect(output[destinationID]?.channels == [[0.0, 0.5, 1.0], [0.0, 0.5, 1.0]])
    }

    @Test("Rejects duplicate route edges")
    func rejectsDuplicateEdges() {
        let sourceID = SourceID()
        let destinationID = DestinationID()
        let route = Route(sourceID: sourceID, destinationID: destinationID)

        #expect(throws: AudioRouterError.self) {
            try DeterministicAudioRenderer().render(
                routes: [route, route],
                sources: [sourceID: DeterministicAudioBuffer(channels: [[1.0]])],
                destinationChannelCounts: [destinationID: 1]
            )
        }
    }
}
