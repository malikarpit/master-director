import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("Phase 2 Audit Remediation: Output Safety Policies & Dual-Stage Metering (P2-006)")
struct OutputSafetyAndDualStageMeteringTests {

    @Test("P2-006: OutputSafetyPolicy algorithms (hardClip, softSaturate, limiter)")
    func testOutputSafetyPolicies() {
        // Create an overdriven buffer with peak 2.5
        let frames = 100
        let overdrivenSamples = (0...frames).map { Float($0) / Float(frames) * 2.5 }
        let buf = DeterministicAudioBuffer(channels: [overdrivenSamples, overdrivenSamples])
        #expect(buf.peak() == 2.5)
        #expect(buf.isClipping())
        #expect(buf.clippedSampleCount() > 0)

        // 1. Hard Clip
        let hardClipped = buf.applyingSafetyPolicy(.hardClip)
        #expect(hardClipped.peak() == 1.0)
        #expect(hardClipped.channels[0].allSatisfy { $0 <= 1.0 && $0 >= -1.0 })

        // 2. Soft Saturate
        let softSaturated = buf.applyingSafetyPolicy(.softSaturate)
        #expect(softSaturated.peak() < 1.0)
        #expect(softSaturated.channels[0].allSatisfy { $0 < 1.0 && $0 > -1.0 })

        // 3. Limiter
        let limited = buf.applyingSafetyPolicy(.limiter, ceiling: 1.0, threshold: 0.95)
        #expect(limited.peak() <= 1.0)
        // Samples below threshold 0.95 must remain untransformed (transparent)
        #expect(limited.channels[0][10] == overdrivenSamples[10])
    }

    @Test("P2-006: Dual-stage metering distinguishes pre-limiter route overload from post-limiter destination")
    func testDualStageMeteringTelemetry() async throws {
        // Runtime with active limiter
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256, isLimiterEnabled: true, safetyPolicy: .limiter)

        let routeID = RouteID()
        let sourceID = SourceID()
        let destID = DestinationID()
        let speakerUID = DeviceUID("StudioSpeakers")

        let dev = DeviceRecord(
            uid: speakerUID,
            objectID: 101,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2
        )

        let spec = RouteExecutionSpec(
            routeID: routeID,
            processObjectID: 2001,
            outputDevice: dev,
            configuration: RouteConfiguration(gain: 2.0) // 2x gain pushes signal into clipping
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sourceID, processObjectID: 2001)],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: speakerUID.rawValue)]
        )

        // Provide standard 0.8 amplitude sine wave -> with 2.0x gain = 1.6 peak
        let sineBuf = DeterministicSignalGenerator.sine(channels: 2, frames: 256, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)
        await runtime.setSourceBuffer(sourceID: sourceID, buffer: sineBuf)

        try await runtime.apply(plan)

        let rendered = try await runtime.tick(frameCount: 256)
        let outBuf = try #require(rendered[destID])

        // Stage 1: Route-level executor metering (pre-limiter)
        let executor = try #require(await runtime.executor(for: routeID) as? SimulatedRouteExecutor)
        let routeReading = executor.currentMeterReading()

        #expect(routeReading.peakLinear > 1.0)
        #expect(routeReading.isClipping == true)
        #expect(routeReading.clippedSampleCount > 0)

        // Stage 2: Destination-level bus metering (post-limiter)
        let destReading = try #require(await runtime.destinationMeter(for: destID))

        #expect(destReading.peakLinear <= 1.0)
        #expect(destReading.isClipping == false)
        #expect(destReading.clippedSampleCount == 0)

        // Output buffer was protected by the limiter
        #expect(outBuf.peak() <= 1.0)
    }

    @Test("P2-006: Destination bus clipping is observed when limiter is disabled")
    func testDestinationClippingWhenLimiterDisabled() async throws {
        // Runtime WITHOUT limiter
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256, isLimiterEnabled: false)

        let routeID = RouteID()
        let sourceID = SourceID()
        let destID = DestinationID()
        let speakerUID = DeviceUID("StudioSpeakers")

        let dev = DeviceRecord(
            uid: speakerUID,
            objectID: 101,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2
        )

        let spec = RouteExecutionSpec(
            routeID: routeID,
            processObjectID: 3001,
            outputDevice: dev,
            configuration: RouteConfiguration(gain: 2.5)
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sourceID, processObjectID: 3001)],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: speakerUID.rawValue)]
        )

        let sineBuf = DeterministicSignalGenerator.sine(channels: 2, frames: 256, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)
        await runtime.setSourceBuffer(sourceID: sourceID, buffer: sineBuf)

        try await runtime.apply(plan)
        _ = try await runtime.tick(frameCount: 256)

        let destReading = try #require(await runtime.destinationMeter(for: destID))
        #expect(destReading.peakLinear > 1.0)
        #expect(destReading.isClipping == true)
        #expect(destReading.clippedSampleCount > 0)
    }
}
