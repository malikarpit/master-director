import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Phase 2 Audit Remediation: Format Propagation & Clock Domain Modeling (P2-001, P2-002)")
struct FormatPropagationAndClockTests {

    @Test("P2-001: GraphCompiler preserves distinct source and destination formats and clock domains")
    func testGraphCompilerPreservesSourceAndDestinationFormats() async throws {
        let sourceID = SourceID()
        let destID = DestinationID()
        let routeID = RouteID()
        let procHandle: PlatformObjectHandle = 1001

        let sourceFormat = AudioFormatDescriptor(
            sampleRate: 44100.0,
            channelCount: 2,
            bitDepth: 32,
            isFloat: true,
            isInterleaved: false,
            clockDomain: 100
        )

        let source = Source(
            id: sourceID,
            displayName: "Music Player",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.apple.Music"),
            format: sourceFormat
        )

        let dest = Destination(
            id: destID,
            displayName: "Studio DAC",
            platformUID: "StudioDAC_UID",
            kind: .physicalOutput
        )

        let route = Route(
            id: routeID,
            sourceID: sourceID,
            destinationID: destID,
            gain: 1.0,
            balance: 0.0
        )

        let graph = try RoutingGraph()
            .adding(sourceEntity: source)
            .adding(destinationEntity: dest)
            .adding(routeEntity: route)

        let deviceRecord = DeviceRecord(
            uid: "StudioDAC_UID",
            objectID: 201,
            name: "Studio DAC",
            direction: .output,
            nominalSampleRate: 48000.0,
            availableSampleRates: [SampleRateRange(singleRate: 48000.0), SampleRateRange(singleRate: 96000.0)],
            outputChannelCount: 2,
            clockDomain: 200
        )

        let devProvider = SimulatedDeviceProvider(initialDevices: [deviceRecord])
        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(
            bundleID: "com.apple.Music",
            displayName: "Music",
            pid: 1234,
            objectID: procHandle,
            isAudioActive: true
        )

        let compiler = GraphCompiler()
        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: devProvider,
            processProvider: procProvider
        )

        #expect(plan.routes.count == 1)
        let spec = try #require(plan.routes.first)

        // Verify sourceFormat is preserved (44.1 kHz, clockDomain 100) and NOT overwritten with dest format
        #expect(spec.sourceFormat.sampleRate == 44100.0)
        #expect(spec.sourceFormat.clockDomain == 100)

        // Verify destinationFormat matches physical output device (48.0 kHz, clockDomain 200)
        #expect(spec.destinationFormat.sampleRate == 48000.0)
        #expect(spec.destinationFormat.clockDomain == 200)

        // Verify processingFormat is negotiated
        #expect(spec.processingFormat.sampleRate == 48000.0)
        #expect(spec.processingFormat.clockDomain == 200)

        // Verify execution processing chain flags
        let exec = try #require(plan.routeExecutions.first)
        #expect(exec.processing.requiresSampleRateConversion == true)
        #expect(exec.processing.requiresClockDriftManagement == true)
    }

    @Test("P2-002: SimulatedDeviceProvider preserves clockDomain, latency, and buffer size across reconfigurations")
    func testDeviceFormatReconfigurationPreservesMetadata() async throws {
        let devProvider = SimulatedDeviceProvider()
        let initialDevice = DeviceRecord(
            uid: "HighEndInterface",
            objectID: 301,
            name: "High-End Interface",
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            bufferFrameSize: 128,
            latency: 64,
            safetyOffset: 32,
            clockDomain: 777,
            isAlive: true
        )

        devProvider.attachDevice(initialDevice)

        // 1. Toggling alive state must not drop clock domain, latency, or buffer size
        devProvider.setDeviceAlive(uid: initialDevice.uid, isAlive: false)
        var current = try #require(await devProvider.device(for: initialDevice.uid))
        #expect(!current.isAlive)
        #expect(current.clockDomain == 777)
        #expect(current.latency == 64)
        #expect(current.safetyOffset == 32)
        #expect(current.bufferFrameSize == 128)

        // 2. configureClock with explicit clockDomain
        devProvider.configureClock(uid: initialDevice.uid, sampleRate: 96000.0, channelCount: 8, clockDomain: 888)
        current = try #require(await devProvider.device(for: initialDevice.uid))
        #expect(current.nominalSampleRate == 96000.0)
        #expect(current.outputChannelCount == 8)
        #expect(current.clockDomain == 888)
        #expect(current.latency == 64)
        #expect(current.safetyOffset == 32)
        #expect(current.bufferFrameSize == 128)

        // 3. configureDeviceFormat with partial updates
        devProvider.configureDeviceFormat(
            uid: initialDevice.uid,
            sampleRate: 192000.0,
            bufferFrameSize: 64,
            latency: 16
        )
        current = try #require(await devProvider.device(for: initialDevice.uid))
        #expect(current.nominalSampleRate == 192000.0)
        #expect(current.outputChannelCount == 8)
        #expect(current.clockDomain == 888) // Preserved
        #expect(current.bufferFrameSize == 64) // Updated
        #expect(current.latency == 16) // Updated
        #expect(current.safetyOffset == 32) // Preserved
    }

    @Test("P2-002: SimulatedAudioRuntime reports active clock drift compensation for differing clock domains")
    func testClockCompensationActiveInSimulatedRuntime() async throws {
        let runtime = SimulatedAudioRuntime()

        let routeID_drift = RouteID()
        let routeID_sync = RouteID()
        let speakerUID = DeviceUID("SpeakerSync")
        let externalUID = DeviceUID("ExternalDAC")

        let devSpeaker = DeviceRecord(
            uid: speakerUID,
            objectID: 101,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            clockDomain: 100
        )

        let devExternal = DeviceRecord(
            uid: externalUID,
            objectID: 102,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            clockDomain: 200
        )

        let sourceFormat = AudioFormatDescriptor(
            sampleRate: 48000.0,
            channelCount: 2,
            clockDomain: 100
        )

        // Route 1: Same clock domain (100 -> 100)
        let specSync = RouteExecutionSpec(
            routeID: routeID_sync,
            processObjectID: 1001,
            outputDevice: devSpeaker,
            sourceFormat: sourceFormat,
            destinationFormat: devSpeaker.outputFormat,
            configuration: RouteConfiguration(gain: 1.0)
        )

        // Route 2: Differing clock domain (100 -> 200)
        let specDrift = RouteExecutionSpec(
            routeID: routeID_drift,
            processObjectID: 1001,
            outputDevice: devExternal,
            sourceFormat: sourceFormat,
            destinationFormat: devExternal.outputFormat,
            configuration: RouteConfiguration(gain: 1.0)
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [specSync, specDrift],
            sourceBindings: [SourceBinding(sourceID: SourceID(), processObjectID: 1001)],
            destinationBindings: [
                DestinationBinding(destinationID: DestinationID(), deviceUID: speakerUID.rawValue),
                DestinationBinding(destinationID: DestinationID(), deviceUID: externalUID.rawValue)
            ]
        )

        try await runtime.apply(plan)

        #expect(await runtime.isClockCompensationActive(for: routeID_sync) == false)
        #expect(await runtime.isClockCompensationActive(for: routeID_drift) == true)
    }

    @Test("P2-001 & P2-002: Simulation tick executes accurately across differing clock domains and sample rates")
    func testSimulationTickAcrossSampleRatesAndClockDomains() async throws {
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 512)

        let routeID = RouteID()
        let sourceID = SourceID()
        let destID = DestinationID()
        let devUID = DeviceUID("AudioInterface")

        let dev = DeviceRecord(
            uid: devUID,
            objectID: 202,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            clockDomain: 555
        )

        let sourceFormat = AudioFormatDescriptor(
            sampleRate: 44100.0,
            channelCount: 2,
            clockDomain: 444
        )

        let spec = RouteExecutionSpec(
            routeID: routeID,
            processObjectID: 5001,
            outputDevice: dev,
            sourceFormat: sourceFormat,
            destinationFormat: dev.outputFormat,
            configuration: RouteConfiguration(gain: 0.8)
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sourceID, processObjectID: 5001)],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: devUID.rawValue)]
        )

        // Provide 44.1 kHz sine wave buffer
        let sineBuffer = DeterministicSignalGenerator.sine(channels: 2, frames: 1024, frequency: 440.0, sampleRate: 44100.0)
        await runtime.setSourceBuffer(sourceID: sourceID, buffer: sineBuffer)

        try await runtime.apply(plan)
        #expect(await runtime.isClockCompensationActive(for: routeID) == true)

        let rendered = try await runtime.tick(frameCount: 512)
        let outBuf = try #require(rendered[destID])

        // 512 frames at 44.1 kHz resamples to 558 frames at 48.0 kHz:
        // ceil(512 * 48000 / 44100) = 558 frames.
        #expect(outBuf.frameCount == 558)
        #expect(outBuf.channelCount == 2)
        #expect(outBuf.peak() > 0.0)
        #expect(outBuf.peak() <= 1.0)
        #expect(!outBuf.isSilent())
    }
}
