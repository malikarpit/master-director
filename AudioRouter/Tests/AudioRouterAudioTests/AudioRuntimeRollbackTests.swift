import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("AudioRuntime Transactional Rollback Tests")
struct AudioRuntimeRollbackTests {

    private final class MockRouteExecutor: RouteExecuting, @unchecked Sendable {
        let routeID: RouteID
        var state: RouteActualState = .idle
        var startCallCount = 0
        var stopCallCount = 0
        var shouldFailStart = false
        var shouldFailStop = false
        var updatedConfig: RouteConfiguration?

        init(routeID: RouteID, shouldFailStart: Bool = false) {
            self.routeID = routeID
            self.shouldFailStart = shouldFailStart
        }

        func start() async throws {
            startCallCount += 1
            if shouldFailStart {
                state = .error
                throw AudioRouterError.executionFailed("Mock start failure for \(routeID)")
            }
            state = .running
        }

        func stop() async throws {
            stopCallCount += 1
            if shouldFailStop {
                throw AudioRouterError.executionFailed("Mock stop failure for \(routeID)")
            }
            state = .stopped
        }

        func observeMetering() async -> AsyncStream<MeterReading> {
            AsyncStream { $0.finish() }
        }

        func updateConfiguration(_ config: RouteConfiguration) throws {
            self.updatedConfig = config
        }
    }

    private func makeTestDevice(uid: String = "RollbackSpeakerUID") -> DeviceRecord {
        DeviceRecord(
            uid: DeviceUID(uid),
            objectID: 101,
            name: "Rollback Test Speaker",
            manufacturer: "AudioRouter Test",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
    }

    private func makeSpec(
        routeID: RouteID,
        processObjectID: PlatformObjectHandle = 100,
        muteSource: Bool = false,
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
                muteSource: muteSource,
                channelMapping: .stereoDirect
            )
        )
    }

    private final class FactoryCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            return count
        }
    }

    @Test("Rollback restores previous executor when replacement restart fails")
    func testRollbackRestoresOldExecutorOnReplacementFailure() async throws {
        let eventBus = EventBus()
        let runtime = AudioRuntime(
            tapManager: ProcessTapManager(),
            aggregateManager: AggregateDeviceManager(),
            eventBus: eventBus
        )

        let routeID = RouteID()
        let executor1 = MockRouteExecutor(routeID: routeID)
        let executor2 = MockRouteExecutor(routeID: routeID, shouldFailStart: true)

        let counter = FactoryCounter()
        await runtime.setExecutorFactory { spec in
            if counter.next() == 1 {
                return executor1
            } else {
                return executor2
            }
        }

        // 1. Initial successful apply with executor1
        let spec1 = makeSpec(routeID: routeID, muteSource: false)
        let plan1 = ExecutionPlan(revision: StateRevision(rawValue: 1), routes: [spec1])
        try await runtime.apply(plan1)

        #expect(executor1.state == .running)
        #expect(executor1.startCallCount == 1)
        #expect(await runtime.activeExecutorCount == 1)
        #expect((await runtime.executor(for: routeID) as? MockRouteExecutor) === executor1)

        // 2. Update requires restart (muteSource changed) but executor2 fails to start
        let spec2 = makeSpec(routeID: routeID, muteSource: true)
        let plan2 = ExecutionPlan(revision: StateRevision(rawValue: 2), routes: [spec2])

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown executionFailed error")
        } catch {
            #expect(error is AudioRouterError)
        }

        // 3. Verify complete rollback: executor1 is restarted and restored as active
        #expect(executor1.stopCallCount == 1, "executor1 should have been stopped before replacement")
        #expect(executor1.startCallCount == 2, "executor1 should have been restarted during rollback")
        #expect(executor1.state == .running, "executor1 should be back in running state")
        #expect(await runtime.activeExecutorCount == 1)
        #expect((await runtime.executor(for: routeID) as? MockRouteExecutor) === executor1, "executor1 must remain the active executor")

        let status = await runtime.routeStatus(for: routeID)
        #expect(status == .running(backend: .coreAudioProcessTap))
    }

    @Test("Rollback stops newly started routes when subsequent route in plan fails")
    func testRollbackStopsNewlyStartedRoutes() async throws {
        let eventBus = EventBus()
        let runtime = AudioRuntime(
            tapManager: ProcessTapManager(),
            aggregateManager: AggregateDeviceManager(),
            eventBus: eventBus
        )

        let routeA = RouteID()
        let routeB = RouteID()

        let execA = MockRouteExecutor(routeID: routeA)
        let execB = MockRouteExecutor(routeID: routeB, shouldFailStart: true)

        await runtime.setExecutorFactory { spec in
            if spec.routeID == routeA {
                return execA
            } else {
                return execB
            }
        }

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

        // Route A succeeded initially but must be stopped during rollback
        #expect(execA.startCallCount == 1)
        #expect(execA.stopCallCount == 1)
        #expect(execA.state == .stopped)

        // Runtime state must be completely clear
        #expect(await runtime.activeExecutorCount == 0)
        #expect(await runtime.executor(for: routeA) == nil)
        #expect(await runtime.executor(for: routeB) == nil)
    }

    @Test("Rollback reverts in-place updated route configuration")
    func testRollbackRevertsInPlaceConfiguration() async throws {
        let eventBus = EventBus()
        let runtime = AudioRuntime(
            tapManager: ProcessTapManager(),
            aggregateManager: AggregateDeviceManager(),
            eventBus: eventBus
        )

        let routeA = RouteID()
        let routeB = RouteID()

        let execA = MockRouteExecutor(routeID: routeA)
        let execB = MockRouteExecutor(routeID: routeB, shouldFailStart: true)

        await runtime.setExecutorFactory { spec in
            if spec.routeID == routeA {
                return execA
            } else {
                return execB
            }
        }

        // Establish Route A with gain = 1.0
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA, gain: 1.0)]
        )
        try await runtime.apply(plan1)
        #expect(execA.state == .running)

        // Plan 2 updates Route A in-place (gain = 0.5) and adds Route B (fails)
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [
                makeSpec(routeID: routeA, gain: 0.5),
                makeSpec(routeID: routeB)
            ]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply should have thrown")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Verify configuration reverted to gain = 1.0
        #expect(execA.updatedConfig?.gain == 1.0, "Configuration should have reverted to original gain")
        #expect(await runtime.activeExecutorCount == 1)
        #expect((await runtime.executor(for: routeA) as? MockRouteExecutor) === execA)
    }

    @Test("Rollback restart failure excludes failed old executor and marks degraded state")
    func testRollbackRestartFailureExcludesFailedOldExecutor() async throws {
        let eventBus = EventBus()
        let runtime = AudioRuntime(
            tapManager: ProcessTapManager(),
            aggregateManager: AggregateDeviceManager(),
            eventBus: eventBus
        )

        let routeA = RouteID()
        let routeB = RouteID()

        let execA = MockRouteExecutor(routeID: routeA)
        let execB = MockRouteExecutor(routeID: routeB, shouldFailStart: true)

        await runtime.setExecutorFactory { spec in
            if spec.routeID == routeA {
                return execA
            } else {
                return execB
            }
        }

        // 1. Establish Route A
        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA, processObjectID: 100)]
        )
        try await runtime.apply(plan1)
        #expect(execA.state == .running)
        #expect(await runtime.activeExecutorCount == 1)

        // Make execA fail if restarted during rollback
        execA.shouldFailStart = true

        // 2. Plan 2 replaces Route A with a modified spec requiring restart (processObjectID: 200) AND adds failing Route B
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
        }

        // ExecA failed restart during rollback, so it must NOT be kept in activeExecutors!
        #expect(await runtime.activeExecutorCount == 0)
        #expect(await runtime.executor(for: routeA) == nil)
        #expect(await runtime.isDegraded == true)

        let status = await runtime.routeStatus(for: routeA)
        if case .failed(let err, _) = status {
            #expect(err.contains("Rollback restart failed"))
        } else {
            #expect(Bool(false), "Route status should be .failed, got \(String(describing: status))")
        }

        // 3. Subsequent successful apply clears degraded state
        let execRecovery = MockRouteExecutor(routeID: routeA)
        await runtime.setExecutorFactory { _ in execRecovery }
        let recoveryPlan = ExecutionPlan(
            revision: StateRevision(rawValue: 3),
            routes: [makeSpec(routeID: routeA, processObjectID: 300)]
        )
        try await runtime.apply(recoveryPlan)
        #expect(await runtime.activeExecutorCount == 1)
        #expect(await runtime.isDegraded == false, "Subsequent successful apply must clear degraded state")
    }

    @Test("P1-E: Stop failure during replacement aborts runtime transaction and preserves previous plan")
    func testStopFailureAbortsRuntimeTransaction() async throws {
        let eventBus = EventBus()
        let runtime = AudioRuntime(
            tapManager: ProcessTapManager(),
            aggregateManager: AggregateDeviceManager(),
            eventBus: eventBus
        )

        let routeA = RouteID()
        let execA = MockRouteExecutor(routeID: routeA)

        await runtime.setExecutorFactory { _ in execA }

        let plan1 = ExecutionPlan(
            revision: StateRevision(rawValue: 1),
            routes: [makeSpec(routeID: routeA, processObjectID: 100)]
        )
        try await runtime.apply(plan1)
        #expect(execA.state == .running)
        #expect(await runtime.activeExecutorCount == 1)

        // Inject stop failure on execA
        execA.shouldFailStop = true

        // Plan 2 attempts to replace Route A with spec requiring restart (different processObjectID)
        let plan2 = ExecutionPlan(
            revision: StateRevision(rawValue: 2),
            routes: [makeSpec(routeID: routeA, processObjectID: 200)]
        )

        do {
            try await runtime.apply(plan2)
            #expect(Bool(false), "apply must throw when route stop fails")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Transaction aborted: previous plan remains active
        #expect(await runtime.currentPlan?.revision == StateRevision(rawValue: 1))
        #expect(await runtime.activeExecutorCount == 1)
        #expect(await runtime.executor(for: routeA) != nil)
    }
}

extension AudioRuntime {
    func setExecutorFactory(_ factory: @escaping @Sendable (RouteExecutionSpec) -> (any RouteExecuting)) {
        self.executorFactory = factory
    }
}
