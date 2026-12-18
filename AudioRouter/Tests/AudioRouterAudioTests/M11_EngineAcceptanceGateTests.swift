import Testing
import Foundation
#if canImport(CoreAudio)
import CoreAudio
#endif
import AudioRouterCore
import AudioRouterAudio
import AudioRouterPlatform

// ── Mock Collaborators for Facade Acceptance Testing ──

final class MockDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []

    func observeDevices() async -> AsyncStream<[DeviceRecord]> {
        AsyncStream { $0.yield(self.devicesList) }
    }
    func currentDevices() async -> [DeviceRecord] {
        devicesList
    }
    func device(for uid: DeviceUID) async -> DeviceRecord? {
        devicesList.first(where: { $0.uid == uid })
    }
    func defaultOutputDeviceUID() async -> DeviceUID? {
        devicesList.first(where: { $0.direction == .output })?.uid
    }
}

final class MockProcessProvider: ProcessProviding, @unchecked Sendable {
    var processesList: [ProcessRecord] = []
    var applicationsList: [ApplicationIdentity] = []

    func observeProcesses() async -> AsyncStream<[ProcessRecord]> {
        AsyncStream { $0.yield(self.processesList) }
    }
    func currentProcesses() async -> [ProcessRecord] {
        processesList
    }
    func process(for pid: pid_t) async -> ProcessRecord? {
        processesList.first(where: { $0.pid == pid })
    }
    func applications() async -> [ApplicationIdentity] {
        applicationsList
    }
}

final class MockCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 1000, tapUID: "mock-tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

actor M11MockAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeRouteIDs: Set<RouteID> = []
    var shouldFailApply = false

    func apply(_ plan: ExecutionPlan) async throws {
        if shouldFailApply {
            throw AudioRouterError.executionFailed("Injected runtime apply failure")
        }
        appliedPlans.append(plan)
        activeRouteIDs = Set(plan.routes.map { $0.routeID })
    }

    func setApplyFailure(_ shouldFail: Bool) {
        shouldFailApply = shouldFail
    }

    func stopAll() async {
        activeRouteIDs.removeAll()
    }

    func executor(for routeID: RouteID) -> (any RouteExecuting)? {
        nil
    }

    var activeExecutorCount: Int {
        activeRouteIDs.count
    }

    func activeRoutes() -> [RouteID] {
        Array(activeRouteIDs)
    }
}

@Suite("M11 Engine Acceptance Gate Tests")
struct M11EngineAcceptanceGateTests {

    private func makeHarness() async -> (
        engine: DefaultAudioRouterEngine,
        devices: MockDeviceProvider,
        processes: MockProcessProvider,
        runtime: M11MockAudioRuntime
    ) {
        let devProvider = MockDeviceProvider()
        let procProvider = MockProcessProvider()
        let capProvider = MockCaptureProvider()
        let mockRuntime = M11MockAudioRuntime()
        let compiler = GraphCompiler()
        let eventBus = EventBus()

        // Setup test hardware & app
        let speaker = DeviceRecord(
            uid: "MockSpeakerUID",
            objectID: 100,
            name: "Mock Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 44100.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.devicesList = [speaker]

        let spotifyProc = ProcessRecord(
            processObjectID: 200,
            pid: 1234,
            bundleID: "com.spotify.client",
            isRunning: true
        )
        procProvider.processesList = [spotifyProc]
        procProvider.applicationsList = [
            ApplicationIdentity(
                bundleID: "com.spotify.client",
                displayName: "Spotify",
                processInstances: [spotifyProc]
            )
        ]

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: mockRuntime,
            compiler: compiler,
            eventBus: eventBus
        )

        await engine.start()
        return (engine, devProvider, procProvider, mockRuntime)
    }

    @Test("Gate 2 & 5: Route Creation & Revision Increment Test")
    func testRouteCreationIncrementsRevision() async throws {
        let (engine, _, _, mockRuntime) = await makeHarness()

        let initialSnap = await engine.snapshot()
        #expect(initialSnap.revision == StateRevision(rawValue: 1))
        #expect(initialSnap.sources.count == 1)
        #expect(initialSnap.destinations.count == 1)
        #expect(initialSnap.routes.isEmpty)

        guard let source = initialSnap.sources.first,
              let destination = initialSnap.destinations.first else {
            Issue.record("Expected initial source and destination")
            return
        }

        // Submit createRoute command
        try await engine.send(AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: source.id,
            destinationID: destination.id,
            gain: 0.75,
            balance: 0.1
        )))

        let updatedSnap = await engine.snapshot()
        #expect(updatedSnap.revision == StateRevision(rawValue: 2))
        #expect(updatedSnap.routes.count == 1)

        guard let createdRoute = updatedSnap.routes.first else {
            Issue.record("Expected created route")
            return
        }
        #expect(createdRoute.sourceID == source.id)
        #expect(createdRoute.destinationID == destination.id)
        #expect(createdRoute.gain == 0.75)
        #expect(createdRoute.balance == 0.1)
        #expect(createdRoute.actualState == .running)
        #expect(createdRoute.failureReason == nil)

        // Verify runtime received the plan
        let activeInRuntime = await mockRuntime.activeRoutes()
        #expect(activeInRuntime.contains(createdRoute.id))
    }

    @Test("Gate 3 & 6: Invalid Route Rejects Without Mutation Test")
    func testInvalidRouteRejectsWithoutMutation() async throws {
        let (engine, _, _, _) = await makeHarness()

        let snapBefore = await engine.snapshot()
        let initialRevision = snapBefore.revision
        let nonExistentSourceID = SourceID()
        guard let validDestID = snapBefore.destinations.first?.id else {
            Issue.record("Expected destination")
            return
        }

        // Attempting to route from a non-existent source must throw
        var didCatchExpectedError = false
        do {
            try await engine.send(AudioRouterCommand.createRoute(CreateRouteCommand(
                sourceID: nonExistentSourceID,
                destinationID: validDestID
            )))
        } catch let error as AudioRouterError {
            if case .sourceUnavailable(let id) = error {
                #expect(id == nonExistentSourceID)
                didCatchExpectedError = true
            }
        }
        #expect(didCatchExpectedError == true)

        // State revision must remain exactly unchanged (zero partial mutation)
        let snapAfter = await engine.snapshot()
        #expect(snapAfter.revision == initialRevision)
        #expect(snapAfter.routes.isEmpty)
    }

    @Test("Transactional route creation rolls back when runtime apply fails")
    func testRouteCreationRollsBackOnRuntimeFailure() async throws {
        let (engine, _, _, mockRuntime) = await makeHarness()
        let initialSnapshot = await engine.snapshot()
        guard let source = initialSnapshot.sources.first,
              let destination = initialSnapshot.destinations.first else {
            Issue.record("Expected initial source and destination")
            return
        }

        await mockRuntime.setApplyFailure(true)

        do {
            try await engine.send(.createRoute(CreateRouteCommand(
                sourceID: source.id,
                destinationID: destination.id
            )))
            Issue.record("Route creation should fail when runtime apply fails")
        } catch let error as AudioRouterError {
            guard case .executionFailed = error else {
                Issue.record("Unexpected route creation error: \(error)")
                return
            }
        }

        let finalSnapshot = await engine.snapshot()
        #expect(finalSnapshot.routes.isEmpty)
        #expect(finalSnapshot.revision == initialSnapshot.revision)
        #expect(finalSnapshot.execution == initialSnapshot.execution)
    }

    @Test("Concurrent route commands serialize revisions without lost updates")
    func testConcurrentRouteCommandsSerializeRevisions() async throws {
        let (engine, _, _, _) = await makeHarness()
        let initialSnapshot = await engine.snapshot()
        guard let source = initialSnapshot.sources.first,
              let destination = initialSnapshot.destinations.first else {
            Issue.record("Expected initial source and destination")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: source.id,
            destinationID: destination.id
        )))
        guard let routeID = (await engine.snapshot()).routes.first?.id else {
            Issue.record("Expected created route")
            return
        }
        let routeRevision = (await engine.snapshot()).revision
        let commandCount = 20

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<commandCount {
                group.addTask {
                    if index.isMultiple(of: 2) {
                        try? await engine.send(.setRouteGain(
                            routeID: routeID,
                            gain: Float(index % 10) / 10.0
                        ))
                    } else {
                        try? await engine.send(.setRouteMuted(
                            routeID: routeID,
                            isMuted: index.isMultiple(of: 3)
                        ))
                    }
                }
            }
        }

        let finalSnapshot = await engine.snapshot()
        #expect(finalSnapshot.routes.count == 1)
        #expect(finalSnapshot.revision == StateRevision(rawValue: routeRevision.rawValue + UInt64(commandCount)))
        #expect(finalSnapshot.routes.first?.actualState == .running)
    }

    @Test("Gate 7 & 11: Execution Failure & Device Recovery Lifecycle Test")
    func testDeviceRecoveryLifecycle() async throws {
        let (engine, devProvider, _, _) = await makeHarness()

        let snap = await engine.snapshot()
        guard let src = snap.sources.first,
              let dst = snap.destinations.first else {
            Issue.record("Expected source and destination")
            return
        }

        try await engine.send(AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: dst.id
        )))

        let activeSnap = await engine.snapshot()
        #expect(activeSnap.routes.count == 1)

        // Simulate device disconnect (e.g. AirPods unpair)
        devProvider.devicesList = []
        try await engine.send(AudioRouterCommand.reconcilePlatformState)

        let disconnectedSnap = await engine.snapshot()
        // Canonical route MUST remain intact in snapshot!
        #expect(disconnectedSnap.routes.count == 1)
        // Destination availability reports unavailable
        guard let destAfterDisconnect = disconnectedSnap.destinations.first else {
            Issue.record("Expected destination")
            return
        }
        #expect(!destAfterDisconnect.availability.isAvailable)

        // Simulate device reconnect
        let reconnectedSpeaker = DeviceRecord(
            uid: "MockSpeakerUID",
            objectID: 101,
            name: "Mock Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 44100.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.devicesList = [reconnectedSpeaker]
        try await engine.send(AudioRouterCommand.reconcilePlatformState)

        let reconnectedSnap = await engine.snapshot()
        #expect(reconnectedSnap.routes.count == 1)
        guard let destAfterReconnect = reconnectedSnap.destinations.first else {
            Issue.record("Expected destination")
            return
        }
        #expect(destAfterReconnect.availability.isAvailable)
    }

    @Test("Gate 14: Meter Isolation Test")
    func testMeterIsolation() async throws {
        let (engine, _, _, _) = await makeHarness()

        // Verify no polling task initially
        let initialSubs = await engine.hasMeterSubscribers()
        #expect(initialSubs == false)

        // Subscribe to meters
        let stream = engine.meters()
        let hasSubsNow = await engine.hasMeterSubscribers()
        #expect(hasSubsNow == true)

        // Read asynchronously without perturbing audio
        let task = Task {
            for await meter in stream {
                _ = meter.timestamp
                break
            }
        }
        task.cancel()

        // Ensure engine is running and valid
        let snap = await engine.snapshot()
        #expect(snap.revision.rawValue >= 1)
    }

    @Test("Gate 15: Parameter Isolation Test (Route-Local Gains)")
    func testParameterIsolation() async throws {
        let (engine, devProvider, _, _) = await makeHarness()

        // Add a second output device
        let headphones = DeviceRecord(
            uid: "MockHeadphonesUID",
            objectID: 102,
            name: "Mock Headphones",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 44100.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.devicesList.append(headphones)
        try await engine.send(AudioRouterCommand.reconcilePlatformState)

        let snap = await engine.snapshot()
        guard let src = snap.sources.first,
              let speakerDest = snap.destinations.first(where: { $0.displayName == "Mock Speakers" }),
              let phonesDest = snap.destinations.first(where: { $0.displayName == "Mock Headphones" }) else {
            Issue.record("Expected source and both destinations")
            return
        }

        // Create Route A (gain 0.5) and Route B (gain 1.0)
        try await engine.send(AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: speakerDest.id,
            gain: 0.5
        )))

        try await engine.send(AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: phonesDest.id,
            gain: 1.0
        )))

        let snapTwoRoutes = await engine.snapshot()
        #expect(snapTwoRoutes.routes.count == 2)

        guard let routeA = snapTwoRoutes.routes.first(where: { $0.destinationID == speakerDest.id }),
              let routeB = snapTwoRoutes.routes.first(where: { $0.destinationID == phonesDest.id }) else {
            Issue.record("Expected both routes")
            return
        }

        #expect(routeA.gain == 0.5)
        #expect(routeB.gain == 1.0)

        // Mutate Route A gain to 0.85
        try await engine.send(AudioRouterCommand.setRouteGain(routeID: routeA.id, gain: 0.85))

        let snapAfterMutation = await engine.snapshot()
        guard let updatedA = snapAfterMutation.routes.first(where: { $0.id == routeA.id }),
              let updatedB = snapAfterMutation.routes.first(where: { $0.id == routeB.id }) else {
            Issue.record("Expected both routes after mutation")
            return
        }

        // Parameter isolation assertion: Route A is updated; Route B remains exactly 1.0!
        #expect(updatedA.gain == 0.85)
        #expect(updatedB.gain == 1.0)
    }

    @Test("Gate 8: Backend Replacement Preserves Contracts Test")
    func testBackendReplacementPreservesContracts() async throws {
        // Swap runtime with a secondary mock runtime implementation
        actor SecondaryMockRuntime: AudioRuntimeControlling {
            var appliedCount = 0
            func apply(_ plan: ExecutionPlan) async throws { appliedCount += 1 }
            func stopAll() async {}
            func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
            var activeExecutorCount: Int { appliedCount }
        }

        let devProvider = MockDeviceProvider()
        let procProvider = MockProcessProvider()
        let capProvider = MockCaptureProvider()
        let secondaryRuntime = SecondaryMockRuntime()

        devProvider.devicesList = [
            DeviceRecord(
                uid: "AltSpeakerUID",
                objectID: 300,
                name: "Alternative Speakers",
                manufacturer: "Apple Inc.",
                transportType: .builtIn,
                direction: .output,
                nominalSampleRate: 48000.0,
                outputChannelCount: 2,
                isAlive: true
            )
        ]
        let musicProc = ProcessRecord(processObjectID: 400, pid: 5678, bundleID: "com.apple.Music", isRunning: true)
        procProvider.processesList = [musicProc]
        procProvider.applicationsList = [ApplicationIdentity(bundleID: "com.apple.Music", displayName: "Music", processInstances: [musicProc])]

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: secondaryRuntime
        )
        await engine.start()

        let snap = await engine.snapshot()
        let src = try #require(snap.sources.first)
        let dst = try #require(snap.destinations.first)

        try await engine.send(AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: dst.id
        )))

        let updatedSnap = await engine.snapshot()
        #expect(updatedSnap.routes.count == 1)
        let applied = await secondaryRuntime.appliedCount
        #expect(applied == 2) // 1 for start reconcile, 1 for createRoute
    }

    @Test("Gate 12: Process Recovery Lifecycle Test")
    func testProcessRecoveryLifecycle() async throws {
        let (engine, _, procProvider, _) = await makeHarness()

        let snap = await engine.snapshot()
        let src = try #require(snap.sources.first)
        let dst = try #require(snap.destinations.first)

        try await engine.send(AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: dst.id
        )))

        let activeSnap = await engine.snapshot()
        #expect(activeSnap.routes.count == 1)

        // Simulate source app termination
        procProvider.applicationsList = [
            ApplicationIdentity(
                bundleID: "com.spotify.client",
                displayName: "Spotify",
                processInstances: [] // PID terminated
            )
        ]
        try await engine.send(AudioRouterCommand.reconcilePlatformState)

        let terminatedSnap = await engine.snapshot()
        // Canonical route MUST remain intact in snapshot!
        #expect(terminatedSnap.routes.count == 1)
        let sourceAfterExit = try #require(terminatedSnap.sources.first)
        #expect(!sourceAfterExit.availability.isAvailable)

        // Simulate app relaunch with new PID 9999
        let relaunchedSpotify = ProcessRecord(processObjectID: 250, pid: 9999, bundleID: "com.spotify.client", isRunning: true)
        procProvider.processesList = [relaunchedSpotify]
        procProvider.applicationsList = [
            ApplicationIdentity(
                bundleID: "com.spotify.client",
                displayName: "Spotify",
                processInstances: [relaunchedSpotify]
            )
        ]
        try await engine.send(AudioRouterCommand.reconcilePlatformState)

        let relaunchedSnap = await engine.snapshot()
        #expect(relaunchedSnap.routes.count == 1)
        let sourceAfterRelaunch = try #require(relaunchedSnap.sources.first)
        #expect(sourceAfterRelaunch.availability.isAvailable)
    }

    @Test("Gate 16: Semantic Error Translation Test")
    func testSemanticErrorTranslation() {
        let missingSourceID = SourceID()
        let missingDestID = DestinationID()
        let missingRouteID = RouteID()

        let errSource = AudioRouterError.sourceUnavailable(missingSourceID)
        let errDest = AudioRouterError.destinationUnavailable(missingDestID)
        let errRoute = AudioRouterError.routeNotFound(missingRouteID)
        let errPlatform = AudioRouterError.platformFailure("Failed to allocate HAL device")

        #expect(errSource.description.contains(missingSourceID.rawValue.uuidString.prefix(8)))
        #expect(errDest.description.contains(missingDestID.rawValue.uuidString.prefix(8)))
        #expect(errRoute.description.contains(missingRouteID.rawValue.uuidString.prefix(8)))
        #expect(errPlatform.description.contains("Platform failure"))
    }
}
