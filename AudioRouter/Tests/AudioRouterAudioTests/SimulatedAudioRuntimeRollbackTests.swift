import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("SimulatedAudioRuntime Transactional Rollback Tests")
struct SimulatedAudioRuntimeRollbackTests {

    private func makeTestDevice(uid: String = "SimulatedSpeakerUID") -> DeviceRecord {
        DeviceRecord(
            uid: DeviceUID(uid),
            objectID: 101,
            name: "Simulated Test Speaker",
            manufacturer: "AudioRouter Test",
            transportType: .virtual,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
    }

    private func makeSpec(
        routeID: RouteID,
        processObjectID: PlatformObjectHandle = 500,
        gain: Float = 1.0
    ) -> RouteExecutionSpec {
        RouteExecutionSpec(
            routeID: routeID,
            processObjectID: processObjectID,
            outputDevice: makeTestDevice(),
            sourceFormat: .standardProcessing,
            configuration: RouteConfiguration(
                gain: gain,
                isMuted: false,
                pan: 0.0,
                isEnabled: true,
                muteSource: false,
                channelMapping: .stereoDirect
            )
        )
    }

    @Test("Rollback restores previous executor when replacement route startup fails in simulation")
    func testSimulatedRuntimeRollbackOnReplacementFailure() async throws {
        let runtime = SimulatedAudioRuntime()

        let routeA = RouteID()
        let routeB = RouteID()

        // 1. Establish initial plan with Route A
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA, processObjectID: 100)]
        )
        try await runtime.apply(plan1)

        #expect(await runtime.activeExecutorCount == 1)
        let execA = try #require(await runtime.executor(for: routeA) as? SimulatedRouteExecutor)
        #expect(await execA.state == .running)

        // 2. Inject failure on Route B
        await runtime.setFailureMode(.failRouteStart(routeID: routeB))

        // 3. Plan 2 removes Route A and starts Route B
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [makeSpec(routeID: routeB, processObjectID: 200)]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown error")
        } catch {
            #expect(error is AudioRouterError)
        }

        // 4. Verify Route A was restored and Route B is NOT in activeExecutors
        #expect(await runtime.activeExecutorCount == 1)
        let restoredExecA = try #require(await runtime.executor(for: routeA) as? SimulatedRouteExecutor)
        #expect(await restoredExecA.state == .running)
        #expect(await runtime.executor(for: routeB) == nil)

        // Verify active plan is rolled back to Plan 1
        let activePlan = await runtime.activePlan()
        #expect(activePlan?.revision == StateRevision(rawValue: 1))

        // Verify routeStatus reflects failure for Route B
        let statusB = await runtime.routeStatus(for: routeB)
        if case .failed(let err, _) = statusB {
            #expect(err.contains("Injected route start failure"))
        } else {
            #expect(Bool(false), "Route B status should be .failed, got \(String(describing: statusB))")
        }
    }

    @Test("Rollback stops newly started routes when subsequent route in plan fails in simulation")
    func testSimulatedRuntimeRollbackOnAddedRouteFailure() async throws {
        let runtime = SimulatedAudioRuntime()

        let routeA = RouteID()
        let routeB = RouteID()

        // Inject failure on Route B
        await runtime.setFailureMode(.failRouteStart(routeID: routeB))

        // Plan adds both Route A and Route B; Route B will fail
        let plan = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [
                makeSpec(routeID: routeA),
                makeSpec(routeID: routeB)
            ]
        )

        do {
            try await runtime.apply(plan)
            #expect(Bool(false), "apply should have thrown error")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Runtime state must be completely clear
        #expect(await runtime.activeExecutorCount == 0)
        #expect(await runtime.executor(for: routeA) == nil)
        #expect(await runtime.executor(for: routeB) == nil)
        #expect(await runtime.activePlan() == nil)
    }

    @Test("Rollback reverts in-place updated route configuration in simulation")
    func testSimulatedRuntimeRollbackRevertsInPlaceConfiguration() async throws {
        let runtime = SimulatedAudioRuntime()

        let routeA = RouteID()
        let routeB = RouteID()

        // 1. Establish Route A with gain = 1.0
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA, gain: 1.0)]
        )
        try await runtime.apply(plan1)
        let execA = try #require(await runtime.executor(for: routeA) as? SimulatedRouteExecutor)
        #expect(execA.configuration.gain == 1.0)

        // 2. Inject failure on Route B
        await runtime.setFailureMode(.failRouteStart(routeID: routeB))

        // 3. Plan 2 updates Route A in-place (gain = 0.4) and adds Route B (fails)
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [
                makeSpec(routeID: routeA, gain: 0.4),
                makeSpec(routeID: routeB)
            ]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown error")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Verify configuration reverted to gain = 1.0
        #expect(execA.configuration.gain == 1.0, "Configuration should have reverted to original gain")
        #expect(await runtime.activeExecutorCount == 1)
        #expect(await runtime.activePlan()?.revision == StateRevision(rawValue: 1))
    }

    @Test("Simulated route status reflects typed runtime statuses")
    func testSimulatedRouteStatusReporting() async throws {
        let runtime = SimulatedAudioRuntime()
        let routeA = RouteID()

        #expect(await runtime.routeStatus(for: routeA) == nil)

        let plan = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA)]
        )
        try await runtime.apply(plan)

        let status = await runtime.routeStatus(for: routeA)
        #expect(status == .running(backend: .simulated))

        await runtime.stopAll()
        #expect(await runtime.routeStatus(for: routeA) == nil)
    }

    @Test("Rollback restores previous plan and keeps executor active when route teardown fails in simulation")
    func testSimulatedRuntimeRollbackOnTeardownFailure() async throws {
        let runtime = SimulatedAudioRuntime()
        let routeA = RouteID()
        let routeB = RouteID()

        // 1. Establish initial plan with Route A
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA)]
        )
        try await runtime.apply(plan1)
        #expect(await runtime.activeExecutorCount == 1)

        // 2. Inject teardown failure on Route A
        await runtime.setFailureMode(.failRouteStop(routeID: routeA))

        // 3. Plan 2 removes Route A and adds Route B
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [makeSpec(routeID: routeB)]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown error on teardown failure")
        } catch {
            #expect(error is AudioRouterError)
        }

        // 4. Verify Route A was NOT discarded; executor is still active and plan 1 is preserved
        #expect(await runtime.activeExecutorCount == 1)
        let activeExecA = await runtime.executor(for: routeA)
        #expect(activeExecA != nil, "Route A executor must remain active after teardown failure")
        #expect(await runtime.executor(for: routeB) == nil, "Route B executor must not have started")
        #expect(await runtime.activePlan()?.revision == StateRevision(rawValue: 1))
    }

    @Test("stopAll retains unstopped executors, marks runtime degraded, and records diagnostic on stop failure")
    func testSimulatedRuntimeStopAllTracksUnstoppedExecutorsAndDegrades() async throws {
        let runtime = SimulatedAudioRuntime()
        let routeA = RouteID()
        let routeB = RouteID()

        let plan = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [
                makeSpec(routeID: routeA),
                makeSpec(routeID: routeB)
            ]
        )
        try await runtime.apply(plan)
        #expect(await runtime.activeExecutorCount == 2)

        // Inject stop failure on Route A
        await runtime.setFailureMode(.failRouteStop(routeID: routeA))

        // Stop all routes
        await runtime.stopAll()

        // Verify runtime is degraded
        #expect(await runtime.isDegraded == true, "Runtime must transition to degraded on cleanup failure")

        // Verify Route A is still retained in activeExecutors (not silently discarded)
        #expect(await runtime.activeExecutorCount == 1)
        #expect(await runtime.executor(for: routeA) != nil)
        #expect(await runtime.executor(for: routeB) == nil)

        // Verify diagnostic was recorded in startupErrors
        let errorMsg = await runtime.startupError(for: routeA)
        #expect(errorMsg != nil)
        #expect(errorMsg?.contains("stop failure") == true)
    }

    @Test("Rollback compensation failure on cleanup marks runtime degraded and refuses plan restoration")
    func testRollbackCleanupFailureMarksDegradedAndRefusesPlanRestoration() async throws {
        let runtime = SimulatedAudioRuntime()
        let routeA = RouteID()
        let routeB = RouteID()
        let routeC = RouteID()

        // 1. Establish baseline with Route A
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA)]
        )
        try await runtime.apply(plan1)
        #expect(await runtime.activeExecutorCount == 1)

        // 2. Route C fails start, Route B fails stop during compensation
        await runtime.setFailureMode(.failRouteStartAndStop(startFailRouteID: routeC, stopFailRouteID: routeB))

        // Plan 2 updates Route A, adds Route B, and adds Route C
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [
                makeSpec(routeID: routeA),
                makeSpec(routeID: routeB),
                makeSpec(routeID: routeC)
            ]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown")
        } catch {
            #expect(error is AudioRouterError)
            let desc = error.localizedDescription
            #expect(desc.contains("compensation failed"))
        }

        // Verify runtime is degraded and activePlan is nil (refusing to claim previous plan was restored)
        #expect(await runtime.isDegraded == true)
        #expect(await runtime.activePlan() == nil)

        // Verify unstopped executor Route B is retained in activeExecutors
        #expect(await runtime.executor(for: routeB) != nil)
    }

    @Test("Rollback compensation failure on executor restart marks runtime degraded and refuses plan restoration")
    func testRollbackRestartFailureMarksDegradedAndRefusesPlanRestoration() async throws {
        let runtime = SimulatedAudioRuntime()
        let routeA = RouteID()
        let routeB = RouteID()

        // 1. Establish baseline with Route A
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA, processObjectID: 100)]
        )
        try await runtime.apply(plan1)
        let execA = try #require(await runtime.executor(for: routeA) as? SimulatedRouteExecutor)
        #expect(await execA.state == .running)

        // 2. Inject restart failure on Route A executor
        execA.shouldFailStart = true

        // 3. Inject start failure on Route B
        await runtime.setFailureMode(.failRouteStart(routeID: routeB))

        // Plan 2 replaces Route A (processObjectID changed from 100 to 200, stopping old execA) and starts Route B (fails)
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [
                makeSpec(routeID: routeA, processObjectID: 200),
                makeSpec(routeID: routeB)
            ]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown")
        } catch {
            #expect(error is AudioRouterError)
            let desc = error.localizedDescription
            #expect(desc.contains("compensation failed"))
        }

        // Verify runtime is degraded and activePlan is nil
        #expect(await runtime.isDegraded == true)
        #expect(await runtime.activePlan() == nil)
    }

    @Test("Partial-start cleanup failure retains unstopped executor, marks runtime degraded, and refuses plan restoration")
    func testPartialStartCleanupFailureRetainsExecutorAndMarksDegraded() async throws {
        let runtime = SimulatedAudioRuntime()
        let routeA = RouteID()
        let routeB = RouteID()

        // 1. Establish baseline with Route A
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA)]
        )
        try await runtime.apply(plan1)
        #expect(await runtime.activeExecutorCount == 1)

        // 2. Inject start failure on Route B AND cleanup stop failure on Route B
        await runtime.setFailureMode(.failRouteStartAndStop(startFailRouteID: routeB, stopFailRouteID: routeB))

        // 3. Plan 2 attempts to add Route B
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [
                makeSpec(routeID: routeA),
                makeSpec(routeID: routeB)
            ]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown when start and cleanup stop both fail")
        } catch {
            #expect(error is AudioRouterError)
            let desc = error.localizedDescription
            #expect(desc.contains("cleanup stop also failed") || desc.contains("compensation failed"))
        }

        // 4. Verify runtime is degraded and activePlan is nil
        #expect(await runtime.isDegraded == true)
        #expect(await runtime.activePlan() == nil)

        // 5. Verify the unstopped Route B executor is retained in activeExecutors for recovery
        #expect(await runtime.executor(for: routeB) != nil)
        #expect(await runtime.executor(for: routeA) != nil)
    }
}
