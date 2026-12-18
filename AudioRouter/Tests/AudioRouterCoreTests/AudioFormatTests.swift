import Testing
import Foundation
@testable import AudioRouterCore

@Suite("Audio Format, Clock Domain & Latency Tests")
struct AudioFormatTests {

    @Test("AudioFormatDescriptor sample rate conversion detection")
    func testSampleRateConversion() {
        let fmt48k = AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2, bitDepth: 32, isFloat: true, clockDomain: 1)
        let fmt44k = AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2, bitDepth: 32, isFloat: true, clockDomain: 1)
        let fmt96k = AudioFormatDescriptor(sampleRate: 96000.0, channelCount: 2, bitDepth: 32, isFloat: true, clockDomain: 1)

        #expect(fmt48k.requiresSampleRateConversion(to: fmt44k) == true)
        #expect(fmt48k.requiresSampleRateConversion(to: fmt96k) == true)
        #expect(fmt48k.requiresSampleRateConversion(to: AudioFormatDescriptor.standardProcessing) == false)
    }

    @Test("AudioFormatDescriptor clock domain isolation detection")
    func testClockDomainDetection() {
        let speakers = AudioFormatDescriptor(sampleRate: 44100.0, clockDomain: 1) // Motherboard clock
        let airPods = AudioFormatDescriptor(sampleRate: 48000.0, clockDomain: 2)  // Bluetooth clock
        let externalBT = AudioFormatDescriptor(sampleRate: 44100.0, clockDomain: 3)
        let sameClockDevice = AudioFormatDescriptor(sampleRate: 96000.0, clockDomain: 1)
        let virtualDevice = AudioFormatDescriptor(sampleRate: 48000.0, clockDomain: 0)

        // Relationship assertions
        #expect(speakers.clockDomainRelationship(with: airPods) == .different)
        #expect(airPods.clockDomainRelationship(with: externalBT) == .different)
        #expect(speakers.clockDomainRelationship(with: sameClockDevice) == .same)
        #expect(speakers.clockDomainRelationship(with: virtualDevice) == .unknown)

        // Boolean convenience methods
        #expect(speakers.hasDifferingClockDomain(from: airPods) == true)
        #expect(speakers.requiresClockDriftManagement(with: airPods) == true)
        #expect(speakers.requiresClockDriftManagement(with: sameClockDevice) == false)
        #expect(speakers.requiresClockDriftManagement(with: virtualDevice) == false)
    }

    @Test("RouteLatencyMetrics calculation across sample rates and buffer sizes")
    func testRouteLatencyMetrics() {
        // 48 kHz with 512-frame buffer, 30-frame device latency, 40-frame safety offset
        let metrics48k = RouteLatencyMetrics(
            deviceLatencyFrames: 30,
            safetyOffsetFrames: 40,
            bufferSizeFrames: 512,
            sampleRate: 48000.0
        )
        #expect(metrics48k.totalLatencyFrames == 582)
        // 582 / 48000 * 1000 = 12.125 ms
        #expect(abs(metrics48k.latencyMilliseconds - 12.125) < 0.001)

        // 44.1 kHz MacBook Speakers
        let metrics44k = RouteLatencyMetrics(
            deviceLatencyFrames: 44,
            safetyOffsetFrames: 44,
            bufferSizeFrames: 512,
            sampleRate: 44100.0
        )
        #expect(metrics44k.totalLatencyFrames == 600)
        // 600 / 44100 * 1000 = 13.6054 ms
        #expect(abs(metrics44k.latencyMilliseconds - 13.605) < 0.01)
    }

    @Test("DeviceRecord computed format and latency properties")
    func testDeviceRecordFormatAndLatency() {
        let airPods = DeviceRecord(
            uid: "20-F4-D4-80-A9-AE:output",
            objectID: 124,
            name: "Arpit’s AirPods",
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            bufferFrameSize: 512,
            latency: 180,
            safetyOffset: 48,
            clockDomain: 2,
            isAlive: true
        )

        let format = airPods.outputFormat
        #expect(format.sampleRate == 48000.0)
        #expect(format.channelCount == 2)
        #expect(format.clockDomain == 2)

        let latency = airPods.outputLatencyMetrics
        #expect(latency.deviceLatencyFrames == 180)
        #expect(latency.safetyOffsetFrames == 48)
        #expect(latency.bufferSizeFrames == 512)
        #expect(latency.totalLatencyFrames == 740)
        // 740 / 48000 * 1000 = 15.416 ms
        #expect(abs(latency.latencyMilliseconds - 15.416) < 0.01)
    }
}
