import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("Phase 2 Audit Remediation: Endpoint Buffer Scheduling & Resampler Contract (P2-007, P2-008)")
struct EndpointSchedulingAndResamplerContractTests {

    // MARK: - P2-008: Resampler Quality Contract Tests

    @Test("P2-008: ResamplerQualityContract constants and performance boundaries")
    func testResamplerQualityContractMetadata() {
        let contract = ResamplerQualityContract.current
        #expect(contract.qualityClass == .linearReference)
        #expect(contract.causalLatencyFrames == 0)
        #expect(contract.signalToNoiseRatioDB == 60.0)
        #expect(contract.phaseResponse == "Linear phase within processing block")
        #expect(contract.minSupportedRatio == 0.25)
        #expect(contract.maxSupportedRatio == 4.0)
        #expect(contract.supportedRatios.contains(1.0))
        #expect(contract.supportedRatios.contains(0.5))
        #expect(contract.supportedRatios.contains(2.0))
        #expect(contract.productionPhase == 4)

        let resampler = DeterministicAudioResampler()
        #expect(resampler.contract == contract)
    }

    @Test("P2-008: Frame count preservation and boundary validation across rates")
    func testResamplerFrameCountPreservation() throws {
        let contract = ResamplerQualityContract.current
        let resampler = DeterministicAudioResampler()

        // 1. Identity rate: exact frame count preserved
        #expect(contract.expectedOutputFrames(inputFrames: 512, sourceRate: 48000.0, destinationRate: 48000.0) == 512)

        // 2. 44.1 kHz -> 48 kHz upsampling
        let frames44100 = 441
        let expected48000 = contract.expectedOutputFrames(inputFrames: frames44100, sourceRate: 44100.0, destinationRate: 48000.0)
        #expect(expected48000 == 480)

        let sine441 = DeterministicSignalGenerator.sine(
            channels: 1,
            frames: frames44100,
            frequency: 440.0,
            sampleRate: 44100.0
        )
        let resampled = try resampler.resample(sine441, from: 44100.0, to: 48000.0)
        #expect(resampled.frameCount == expected48000)

        // 3. Out-of-range ratio rejected
        let extremeDownsample = DeterministicAudioBuffer(channels: [[0.0, 1.0, 2.0]])
        #expect(throws: AudioResamplingError.self) {
            try resampler.resample(extremeDownsample, from: 192000.0, to: 24000.0) // 8x ratio > 4.0
        }
    }

    // MARK: - P2-007: Endpoint Buffer Scheduling Tests

    @Test("P2-007: Concurrent disparate endpoint buffer quanta scheduling (256 vs 512 frames)")
    func testConcurrentDisparateBufferQuantaScheduling() async throws {
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 512)

        let srcID = SourceID()
        let destA_ID = DestinationID()
        let destB_ID = DestinationID()
        let routeA_ID = RouteID()
        let routeB_ID = RouteID()

        // Device A: 256 frame hardware quantum (e.g. low-latency USB DAC)
        let devA = DeviceRecord(
            uid: DeviceUID("DAC-256"),
            objectID: 201,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            bufferFrameSize: 256
        )

        // Device B: 512 frame hardware quantum (e.g. Studio Monitor)
        let devB = DeviceRecord(
            uid: DeviceUID("Monitor-512"),
            objectID: 202,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            bufferFrameSize: 512
        )

        let specA = RouteExecutionSpec(
            routeID: routeA_ID,
            processObjectID: 1001,
            outputDevice: devA,
            configuration: RouteConfiguration(gain: 1.0)
        )
        let specB = RouteExecutionSpec(
            routeID: routeB_ID,
            processObjectID: 1001,
            outputDevice: devB,
            configuration: RouteConfiguration(gain: 1.0)
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [specA, specB],
            sourceBindings: [SourceBinding(sourceID: srcID, processObjectID: 1001)],
            destinationBindings: [
                DestinationBinding(destinationID: destA_ID, deviceUID: devA.uid.rawValue),
                DestinationBinding(destinationID: destB_ID, deviceUID: devB.uid.rawValue)
            ]
        )

        // Provide 1024 frames of audio
        let sine1024 = DeterministicSignalGenerator.sine(
            channels: 2,
            frames: 1024,
            frequency: 440.0,
            sampleRate: 48000.0
        )
        await runtime.setSourceBuffer(sourceID: srcID, buffer: sine1024)

        try await runtime.apply(plan)

        // Verify quantum resolution
        #expect(await runtime.schedulingQuantum(for: destA_ID) == 256)
        #expect(await runtime.schedulingQuantum(for: destB_ID) == 512)

        // Step master tick of 1024 frames
        let rendered = try await runtime.tick(frameCount: 1024)

        let outA = try #require(rendered[destA_ID])
        let outB = try #require(rendered[destB_ID])

        // Both endpoints delivered full 1024 frames to the system
        #expect(outA.frameCount == 1024)
        #expect(outB.frameCount == 1024)

        // Device A executed 4 quantum cycles (1024 / 256)
        #expect(await runtime.quantumCyclesExecuted(for: destA_ID) == 4)
        let execA = try #require(await runtime.executor(for: routeA_ID) as? SimulatedRouteExecutor)
        #expect(execA.currentMeterReading().callbackCount == 4)
        #expect(execA.currentMeterReading().framesProcessed == 1024)

        // Device B executed 2 quantum cycles (1024 / 512)
        #expect(await runtime.quantumCyclesExecuted(for: destB_ID) == 2)
        let execB = try #require(await runtime.executor(for: routeB_ID) as? SimulatedRouteExecutor)
        #expect(execB.currentMeterReading().callbackCount == 2)
        #expect(execB.currentMeterReading().framesProcessed == 1024)

        // Zero underruns
        #expect(await runtime.underrunCount(for: destA_ID) == 0)
        #expect(await runtime.underrunCount(for: destB_ID) == 0)
    }

    @Test("P2-007: Buffer underrun detection when source is starved without looping")
    func testBufferUnderrunDetectionOnStarvation() async throws {
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256)
        await runtime.setAllowsSourceBufferLooping(false)

        let srcID = SourceID()
        let destID = DestinationID()
        let routeID = RouteID()

        let dev = DeviceRecord(
            uid: DeviceUID("Speakers"),
            objectID: 301,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            bufferFrameSize: 256
        )

        let spec = RouteExecutionSpec(
            routeID: routeID,
            processObjectID: 2001,
            outputDevice: dev,
            configuration: RouteConfiguration()
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: srcID, processObjectID: 2001)],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: dev.uid.rawValue)]
        )

        // Provide only 128 frames (less than requested 256 frames)
        let shortBuffer = DeterministicSignalGenerator.sine(
            channels: 2,
            frames: 128,
            frequency: 440.0,
            sampleRate: 48000.0
        )
        await runtime.setSourceBuffer(sourceID: srcID, buffer: shortBuffer)

        try await runtime.apply(plan)

        // Tick 256 frames: source will run out at frame 128
        let rendered = try await runtime.tick(frameCount: 256)
        let outBuf = try #require(rendered[destID])

        #expect(outBuf.frameCount == 256)
        // Underrun must be flagged deterministically
        #expect(await runtime.underrunCount(for: destID) > 0)
    }

    @Test("P2-007: Explicit custom scheduling quantum override")
    func testCustomSchedulingQuantumOverride() async throws {
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 512)

        let destID = DestinationID()
        #expect(await runtime.schedulingQuantum(for: destID) == 512)

        // Override quantum to 128
        await runtime.setSchedulingQuantum(for: destID, quantum: 128)
        #expect(await runtime.schedulingQuantum(for: destID) == 128)
    }
}
