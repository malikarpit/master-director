import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("Phase 2 Audit Remediation: Channel Layout Taxonomy & Semantic Remapping (P2-005)")
struct ChannelLayoutRemappingTests {

    @Test("P2-005: ChannelLayoutDescriptor and ChannelLabel taxonomy verification")
    func testChannelLayoutDescriptorTaxonomy() {
        #expect(ChannelLayoutDescriptor.mono.channelCount == 1)
        #expect(ChannelLayoutDescriptor.mono.channels == [.center])

        #expect(ChannelLayoutDescriptor.stereo.channelCount == 2)
        #expect(ChannelLayoutDescriptor.stereo.channels == [.left, .right])

        #expect(ChannelLayoutDescriptor.quad.channelCount == 4)
        #expect(ChannelLayoutDescriptor.quad.channels == [.left, .right, .leftSurround, .rightSurround])

        #expect(ChannelLayoutDescriptor.surround51.channelCount == 6)
        #expect(ChannelLayoutDescriptor.surround51.channels == [.left, .right, .center, .lfe, .leftSurround, .rightSurround])

        #expect(ChannelLayoutDescriptor.surround71.channelCount == 8)
        #expect(ChannelLayoutDescriptor.surround71.channels == [.left, .right, .center, .lfe, .leftRearSurround, .rightRearSurround, .leftSurround, .rightSurround])

        // AudioFormatDescriptor automatically receives matching layout
        let stereoFormat = AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2)
        #expect(stereoFormat.channelLayout == .stereo)

        let surroundFormat = AudioFormatDescriptor(sampleRate: 96000.0, channelCount: 6)
        #expect(surroundFormat.channelLayout == .surround51)
    }

    @Test("P2-005: ChannelMapping.standardMapping produces correct ITU coefficients and labels")
    func testStandardMappingSynthesis() {
        // 5.1 -> Stereo
        let downmix = ChannelMapping.standardMapping(from: .surround51, to: .stereo)
        #expect(downmix.isValid(inputCount: 6, outputCount: 2))
        #expect(downmix.mappings.count == 6)

        // Center channel (ch2) should map to both L(0) and R(1) with 0.7071 gain
        let centerMaps = downmix.mappings.filter { $0.inputChannel == 2 }
        #expect(centerMaps.count == 2)
        #expect(centerMaps.allSatisfy { abs($0.gain - 0.7071) < 0.001 })

        // Stereo -> Mono
        let foldDown = ChannelMapping.standardMapping(from: .stereo, to: .mono)
        #expect(foldDown.isValid(inputCount: 2, outputCount: 1))
        #expect(foldDown.mappings.count == 4 || foldDown.mappings.count == 2)

        // Mono -> Stereo
        let monoToStereo = ChannelMapping.standardMapping(from: .mono, to: .stereo)
        #expect(monoToStereo.isValid(inputCount: 1, outputCount: 2))
        #expect(monoToStereo.mappings.count == 2)

        // Stereo -> Quad
        let upmix = ChannelMapping.standardMapping(from: .stereo, to: .quad)
        #expect(upmix.isValid(inputCount: 2, outputCount: 4))
    }

    @Test("P2-005: ChannelMapping.isValid rejects out-of-bound channels and invalid gains")
    func testChannelMappingValidation() {
        let valid = ChannelMapping(mappings: [
            ChannelMap(inputChannel: 0, outputChannel: 0, gain: 1.0),
            ChannelMap(inputChannel: 1, outputChannel: 1, gain: 1.0)
        ])
        #expect(valid.isValid(inputCount: 2, outputCount: 2))

        // Input out of bounds
        let badInput = ChannelMapping(mappings: [
            ChannelMap(inputChannel: 2, outputChannel: 0, gain: 1.0)
        ])
        #expect(!badInput.isValid(inputCount: 2, outputCount: 2))

        // Output out of bounds
        let badOutput = ChannelMapping(mappings: [
            ChannelMap(inputChannel: 0, outputChannel: 2, gain: 1.0)
        ])
        #expect(!badOutput.isValid(inputCount: 2, outputCount: 2))

        // Negative channel
        let negChannel = ChannelMapping(mappings: [
            ChannelMap(inputChannel: -1, outputChannel: 0, gain: 1.0)
        ])
        #expect(!negChannel.isValid(inputCount: 2, outputCount: 2))

        // Infinite / NaN gain
        let nanGain = ChannelMapping(mappings: [
            ChannelMap(inputChannel: 0, outputChannel: 0, gain: Float.nan)
        ])
        #expect(!nanGain.isValid(inputCount: 2, outputCount: 2))
    }

    @Test("P2-005: DeterministicAudioRenderer renders 5.1 surround downmix into stereo faithfully")
    func testSurround51DownmixRendering() throws {
        let renderer = DeterministicAudioRenderer()
        let sourceID = SourceID()
        let destID = DestinationID()
        let routeID = RouteID()

        // Create 6-channel 5.1 buffer with a signal only on Center channel (index 2)
        let frames = 256
        var channels = Array(repeating: [Float](repeating: 0.0, count: frames), count: 6)
        for i in 0..<frames {
            channels[2][i] = 1.0 // Pure center DC pulse
        }
        let sourceBuf = DeterministicAudioBuffer(channels: channels)

        let route = Route(
            id: routeID,
            sourceID: sourceID,
            destinationID: destID,
            gain: 1.0,
            balance: 0.0,
            channelMapping: .surround51ToStereo,
            desiredState: .active,
            actualState: .running
        )

        let rendered = try renderer.render(
            routes: [route],
            sources: [sourceID: sourceBuf],
            destinationChannelCounts: [destID: 2]
        )

        let out = try #require(rendered[destID])
        #expect(out.channelCount == 2)
        #expect(out.frameCount == frames)

        // Center channel with amplitude 1.0 downmixed with 0.7071 gain should appear equally on L and R
        let leftSample = out.channels[0][0]
        let rightSample = out.channels[1][0]
        #expect(abs(leftSample - 0.7071) < 0.001)
        #expect(abs(rightSample - 0.7071) < 0.001)
    }
}
