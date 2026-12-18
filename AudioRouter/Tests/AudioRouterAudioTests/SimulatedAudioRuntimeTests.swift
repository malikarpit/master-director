import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Simulated Audio Runtime & Sample-Accurate Tick Tests")
struct SimulatedAudioRuntimeTests {

    private func makeTestDevice(uid: String = "SimulatedSpeakerUID", channels: Int = 2) -> DeviceRecord {
        DeviceRecord(
            uid: DeviceUID(uid),
            objectID: 101,
            name: "Simulated Speakers",
            manufacturer: "AudioRouter Test",
            transportType: .virtual,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: channels,
            isAlive: true
        )
    }

    private func makeTestPlan(
        routeID: RouteID = RouteID(),
        sourceID: SourceID = SourceID(),
        destinationID: DestinationID = DestinationID(),
        processObjectID: PlatformObjectHandle = 500,
        gain: Float = 1.0,
        pan: Float = 0.0,
        isMuted: Bool = false
    ) -> (plan: ExecutionPlan, routeID: RouteID, sourceID: SourceID, destinationID: DestinationID) {
        let outputDev = makeTestDevice()
        let config = RouteConfiguration(
            gain: gain,
            isMuted: isMuted,
            pan: pan,
            isEnabled: true,
            muteSource: false,
            channelMapping: .stereoDirect
        )
        let spec = RouteExecutionSpec(
            routeID: routeID,
            processObjectID: processObjectID,
            outputDevice: outputDev,
            sourceFormat: .standardProcessing,
            configuration: config
        )
        let srcBinding = SourceBinding(
            sourceID: sourceID,
            processObjectID: processObjectID,
            bundleID: "com.test.source"
        )
        let dstBinding = DestinationBinding(
            destinationID: destinationID,
            deviceUID: outputDev.uid.rawValue,
            sampleRate: 48000.0
        )
        let plan = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [srcBinding],
            destinationBindings: [dstBinding]
        )
        return (plan, routeID, sourceID, destinationID)
    }

    @Test("Apply and Executor Lifecycle: Starts, updates, and stops executors")
    func testApplyAndExecutorLifecycle() async throws {
        let runtime = SimulatedAudioRuntime()
        let (plan1, route1, _, _) = makeTestPlan()

        // 1. Initial Plan Application
        try await runtime.apply(plan1)
        #expect(await runtime.activeExecutorCount == 1)

        let exec1 = try #require(await runtime.executor(for: route1) as? SimulatedRouteExecutor)
        #expect(await exec1.state == .running)
        #expect(exec1.configuration.gain == 1.0)

        // 2. In-Place Update
        let (plan2, _, _, _) = makeTestPlan(routeID: route1, gain: 0.6)
        try await runtime.apply(plan2)
        #expect(await runtime.activeExecutorCount == 1)
        #expect(exec1.configuration.gain == 0.6)

        // 3. Stop All
        await runtime.stopAll()
        #expect(await runtime.activeExecutorCount == 0)
        #expect(await exec1.state == .stopped)
    }

    @Test("Discrete Tick Rendering: Produces sample-exact mathematical output at destination sink")
    func testDiscreteTickRendering() async throws {
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 512)
        let (plan, _, sourceID, destID) = makeTestPlan(gain: 0.5)

        // Generate 1000 Hz pure sine wave source input
        let inputSine = DeterministicSignalGenerator.sine(
            channels: 2,
            frames: 1024,
            frequency: 1000.0,
            sampleRate: 48000.0,
            amplitude: 1.0
        )
        await runtime.setSourceBuffer(sourceID: sourceID, buffer: inputSine)
        try await runtime.apply(plan)

        // Perform tick 1 (512 frames)
        let tick1Output = try await runtime.tick(frameCount: 512)
        let destBuf1 = try #require(tick1Output[destID])

        #expect(destBuf1.frameCount == 512)
        #expect(destBuf1.channelCount == 2)
        // Scaled by 0.5 gain: peak ≈ 0.5, RMS ≈ 0.7071 * 0.5 ≈ 0.3535
        #expect(abs(destBuf1.peak() - 0.5) < 0.01)
        #expect(abs(destBuf1.rms() - 0.3535) < 0.02)

        // Verify captured sink accumulated output
        let captured = try #require(await runtime.capturedOutput(for: destID))
        #expect(captured.frameCount == 512)
    }

    @Test("Continuous Duration Stepping: Runs multiple buffer chunks to match requested seconds")
    func testContinuousDurationStepping() async throws {
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 512)
        let (plan, _, sourceID, destID) = makeTestPlan()

        // 0.1 seconds at 48kHz = exactly 4800 frames
        let input = DeterministicSignalGenerator.silence(channels: 2, frames: 4800)
        await runtime.setSourceBuffer(sourceID: sourceID, buffer: input)
        try await runtime.apply(plan)

        try await runtime.tick(durationSeconds: 0.1)

        let captured = try #require(await runtime.capturedOutput(for: destID))
        #expect(captured.frameCount == 4800)
        #expect(await runtime.tickCount == 10) // 9 chunks of 512 (4608) + 1 chunk of 192 = 10 ticks
    }

    @Test("Failure Mode Injection: Injected errors reject apply and isolate runtime")
    func testFailureModeInjection() async throws {
        let runtime = SimulatedAudioRuntime()
        let (plan, routeID, _, _) = makeTestPlan()

        // Injected Apply Error
        await runtime.setFailureMode(.failApply(message: "Synthetic hardware fault"))
        do {
            try await runtime.apply(plan)
            #expect(Bool(false), "Runtime should have thrown injected error")
        } catch {
            #expect(error is AudioRouterError)
        }
        #expect(await runtime.activeExecutorCount == 0)

        // Injected Route Startup Error
        await runtime.setFailureMode(.failRouteStart(routeID: routeID))
        do {
            try await runtime.apply(plan)
            #expect(Bool(false), "Runtime should have failed starting route")
        } catch {
            #expect(error is AudioRouterError)
        }
        #expect(await runtime.activeExecutorCount == 0)
    }

    @Test("Real-Time Metering Stream: Yields monotonic callback counts and frames processed")
    func testRealTimeMeteringStream() async throws {
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256)
        let (plan, routeID, sourceID, _) = makeTestPlan()

        let impulse = DeterministicSignalGenerator.impulse(channels: 2, frames: 512, atFrame: 10, amplitude: 0.9)
        await runtime.setSourceBuffer(sourceID: sourceID, buffer: impulse)
        try await runtime.apply(plan)

        let executor = try #require(await runtime.executor(for: routeID) as? SimulatedRouteExecutor)
        let meterStream = await executor.observeMetering()

        // Run 2 ticks of 256 frames
        try await runtime.tick(frameCount: 256)
        try await runtime.tick(frameCount: 256)

        var iterator = meterStream.makeAsyncIterator()
        let reading1 = try #require(await iterator.next())
        #expect(reading1.framesProcessed == 256)
        #expect(reading1.callbackCount == 1)

        let reading2 = try #require(await iterator.next())
        #expect(reading2.framesProcessed == 512)
        #expect(reading2.callbackCount == 2)
    }
}
