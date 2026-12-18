import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Phase 2 Audit Remediation: Failure Injection Wiring & Resource Limits (P2-003)")
struct FailureInjectionWiringTests {

    @Test("P2-003: Format negotiation failure is intercepted during compilation and engine route creation")
    func testFormatNegotiationFailureInjection() async throws {
        let env = SimulatedAudioEnvironment.standardDesktop()
        let engine = env.makeEngine()
        await engine.start()

        let snap = await engine.snapshot()
        let music = try #require(snap.sources.first(where: { $0.displayName == "Music" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // 1. Specific format negotiation injection
        await env.failures.inject(
            .formatNegotiation(sourceID: music.id, destinationID: speaker.id),
            error: AudioRouterError.compilationFailed("Injected format negotiation failure")
        )

        do {
            try await engine.send(.createRoute(CreateRouteCommand(
                sourceID: music.id,
                destinationID: speaker.id
            )))
            Issue.record("Expected compilation failure due to format negotiation injection")
        } catch let AudioRouterError.compilationFailed(msg) {
            #expect(msg.contains("Injected format negotiation failure"))
        }

        #expect(await env.failures.didTrigger(.formatNegotiation(sourceID: music.id, destinationID: speaker.id)))

        // 2. Clear and verify successful route creation
        await env.failures.clearAll()
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: music.id,
            destinationID: speaker.id
        )))

        let postSnap = await engine.snapshot()
        #expect(postSnap.routes.first?.actualState == .running)

        await engine.stop()
    }

    @Test("P2-003: Runtime apply failure injection aborts execution plan and rolls back engine state")
    func testRuntimeApplyFailureInjection() async throws {
        let env = SimulatedAudioEnvironment.standardDesktop()
        let engine = env.makeEngine()
        await engine.start()

        let snap = await engine.snapshot()
        let music = try #require(snap.sources.first(where: { $0.displayName == "Music" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // Inject wildcard runtime apply failure WITHOUT setting manual failureMode on runtime
        await env.failures.inject(
            .runtimeApply(planID: nil),
            error: AudioRouterError.executionFailed("Injected runtime apply failure via actor")
        )

        do {
            try await engine.send(.createRoute(CreateRouteCommand(
                sourceID: music.id,
                destinationID: speaker.id
            )))
            Issue.record("Expected apply failure")
        } catch let AudioRouterError.executionFailed(msg) {
            #expect(msg.contains("Injected runtime apply failure via actor"))
        }

        // Verify atomic rollback in engine and runtime
        let postSnap = await engine.snapshot()
        #expect(postSnap.routes.isEmpty)
        #expect(await env.runtime.activePlan()?.routes.isEmpty == true)

        await engine.stop()
    }

    @Test("P2-003: Process tap quota enforcement and resource exhaustion")
    func testProcessTapQuotaEnforcement() async throws {
        let failures = SimulationFailureInjector()
        let captureProvider = SimulatedCaptureProvider(failureInjector: failures)

        // Set quota of 2 active taps
        await failures.setResourceLimit(.maxProcessTaps, max: 2)

        let tap1 = try await captureProvider.createTap(processObjectID: 101, name: "Tap1", muteSource: false)
        let tap2 = try await captureProvider.createTap(processObjectID: 102, name: "Tap2", muteSource: false)
        #expect(captureProvider.activeTapCount == 2)

        // 3rd tap exceeds limit
        do {
            _ = try await captureProvider.createTap(processObjectID: 103, name: "Tap3", muteSource: false)
            Issue.record("Expected resource limit reached")
        } catch let AudioRouterError.platformFailure(msg) {
            #expect(msg.contains("Resource limit exceeded: max_process_taps"))
        }

        #expect(await failures.didTrigger(.resourceExhaustion(limitType: .maxProcessTaps)))

        // Destroy one tap and verify quota allows next allocation
        try await captureProvider.destroyTap(tap1)
        #expect(captureProvider.activeTapCount == 1)

        let tap3 = try await captureProvider.createTap(processObjectID: 103, name: "Tap3", muteSource: false)
        #expect(captureProvider.activeTapCount == 2)

        try await captureProvider.destroyTap(tap2)
        try await captureProvider.destroyTap(tap3)
        #expect(captureProvider.activeTapCount == 0)
    }

    @Test("P2-003: Direct resource exhaustion failures (machPortStarvation and bufferMemoryExhausted)")
    func testDirectResourceExhaustionInjection() async throws {
        let failures = SimulationFailureInjector()
        let runtime = SimulatedAudioRuntime(failureInjector: failures)

        let speaker = DeviceRecord(
            uid: "MacBookSpeakerUID",
            objectID: 101,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2
        )

        let spec = RouteExecutionSpec(
            routeID: RouteID(),
            processObjectID: 1001,
            outputDevice: speaker
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: SourceID(), processObjectID: 1001)],
            destinationBindings: [DestinationBinding(destinationID: DestinationID(), deviceUID: speaker.uid.rawValue)]
        )

        // 1. machPortStarvation injection
        await failures.inject(
            .resourceExhaustion(limitType: .machPortStarvation),
            error: AudioRouterError.platformFailure("Mach port allocation failed")
        )

        do {
            try await runtime.apply(plan)
            Issue.record("Expected failure from mach port starvation")
        } catch let AudioRouterError.platformFailure(msg) {
            #expect(msg.contains("Mach port allocation failed"))
        }
        #expect(await failures.didTrigger(.resourceExhaustion(limitType: .machPortStarvation)))

        // 2. bufferMemoryExhausted injection
        await failures.clearAll()
        await failures.inject(
            .resourceExhaustion(limitType: .bufferMemoryExhausted),
            error: AudioRouterError.executionFailed("Out of memory for deterministic buffers")
        )

        do {
            try await runtime.apply(plan)
            Issue.record("Expected failure from buffer memory exhaustion")
        } catch let AudioRouterError.executionFailed(msg) {
            #expect(msg.contains("Out of memory for deterministic buffers"))
        }
        #expect(await failures.didTrigger(.resourceExhaustion(limitType: .bufferMemoryExhausted)))
    }
}
