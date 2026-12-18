import Testing
import Foundation
#if canImport(CoreAudio)
import CoreAudio
#endif
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("Dormant Route Lifecycle & Reconnection Tests")
struct DormantRouteLifecycleTests {

    // MARK: - Test Harness Helpers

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

        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerUID",
            objectID: 101,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 44100.0,
            outputChannelCount: 2,
            isAlive: true
        )
        let airPods = DeviceRecord(
            uid: "AirPodsUID",
            objectID: 102,
            name: "Arpit’s AirPods",
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.devicesList = [speaker, airPods]

        let spotifyProc = ProcessRecord(
            processObjectID: 201,
            pid: 1001,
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

    // MARK: - Tests

    @Test("Device disconnect preserves route intent and sets unavailable with actionable failure reason")
    func testDeviceDisconnectPreservesRouteIntentAndSetsUnavailableWithActionableFailureReason() async throws {
        let (engine, devProvider, _, _) = await makeHarness()
        let initialSnap = await engine.snapshot()

        let spotify = try #require(initialSnap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(initialSnap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))
        let airPods = try #require(initialSnap.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        // Create 2 routes: Spotify -> Speakers and Spotify -> AirPods
        try await engine.send(.createRoute(CreateRouteCommand(sourceID: spotify.id, destinationID: speaker.id)))
        try await engine.send(.createRoute(CreateRouteCommand(sourceID: spotify.id, destinationID: airPods.id)))

        let snapActive = await engine.snapshot()
        #expect(snapActive.routes.count == 2)
        let airPodsRouteBefore = try #require(snapActive.routes.first(where: { $0.destinationID == airPods.id }))
        #expect(airPodsRouteBefore.actualState == .running)
        #expect(airPodsRouteBefore.failureReason == nil)
        #expect(airPodsRouteBefore.failureReasonCode == nil)
        #expect(airPodsRouteBefore.retryCount == 0)
        let lastSuccessRev = try #require(airPodsRouteBefore.lastSuccessfulRevision)
        #expect(lastSuccessRev == snapActive.revision)

        // 1. Disconnect AirPods
        devProvider.devicesList = [
            DeviceRecord(
                uid: "BuiltInSpeakerUID",
                objectID: 101,
                name: "MacBook Speakers",
                manufacturer: "Apple Inc.",
                transportType: .builtIn,
                direction: .output,
                nominalSampleRate: 44100.0,
                outputChannelCount: 2,
                isAlive: true
            )
        ]
        try await engine.send(.reconcilePlatformState)

        // 2. Verify Dormant Route Preservation
        let snapDisconnected = await engine.snapshot()
        #expect(snapDisconnected.routes.count == 2, "Canonical routes must NOT be deleted on device disconnect")

        let airPodsRouteAfter = try #require(snapDisconnected.routes.first(where: { $0.destinationID == airPods.id }))
        #expect(airPodsRouteAfter.desiredState == .active, "User intent must remain active")
        #expect(airPodsRouteAfter.actualState == .unavailable)
        #expect(airPodsRouteAfter.failureReasonCode == .destinationDisconnected)
        #expect(airPodsRouteAfter.failureReason?.contains("Arpit’s AirPods") == true)
        #expect(airPodsRouteAfter.retryCount >= 1)
        #expect(airPodsRouteAfter.lastSuccessfulRevision == lastSuccessRev, "Last successful revision must be preserved")

        // Speaker route remains actively running
        let speakerRoute = try #require(snapDisconnected.routes.first(where: { $0.destinationID == speaker.id }))
        #expect(speakerRoute.actualState == .running)
        #expect(speakerRoute.failureReason == nil)
    }

    @Test("Device reconnect restores route and clears failure reason")
    func testDeviceReconnectRestoresRouteAndClearsFailureReason() async throws {
        let (engine, devProvider, _, _) = await makeHarness()
        let snap = await engine.snapshot()

        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let airPods = try #require(snap.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: spotify.id, destinationID: airPods.id)))

        // Disconnect AirPods
        devProvider.devicesList = []
        try await engine.send(.reconcilePlatformState)

        let snapDisc = await engine.snapshot()
        let routeDisc = try #require(snapDisc.routes.first)
        #expect(routeDisc.actualState == .unavailable)
        #expect(routeDisc.failureReasonCode == .destinationDisconnected)

        // Reconnect AirPods with a new HAL object ID
        let reconnectedAirPods = DeviceRecord(
            uid: "AirPodsUID",
            objectID: 299,
            name: "Arpit’s AirPods",
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.devicesList = [reconnectedAirPods]
        try await engine.send(.reconcilePlatformState)

        // Verify automatic restoration
        let snapReconnected = await engine.snapshot()
        let restoredRoute = try #require(snapReconnected.routes.first)
        #expect(restoredRoute.actualState == .running)
        #expect(restoredRoute.failureReason == nil)
        #expect(restoredRoute.failureReasonCode == nil)
        #expect(restoredRoute.retryCount == 0)
        #expect(restoredRoute.lastSuccessfulRevision == snapReconnected.revision)
    }

    @Test("Process termination preserves route intent and sets unavailable with actionable failure reason")
    func testProcessTerminationPreservesRouteIntentAndSetsUnavailableWithActionableFailureReason() async throws {
        let (engine, _, procProvider, _) = await makeHarness()
        let snap = await engine.snapshot()

        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: spotify.id, destinationID: speaker.id)))
        let activeSnap = await engine.snapshot()
        let activeRoute = try #require(activeSnap.routes.first)
        #expect(activeRoute.actualState == .running)
        let priorSuccessRev = try #require(activeRoute.lastSuccessfulRevision)

        // Terminate Spotify process
        procProvider.processesList = []
        procProvider.applicationsList = []
        try await engine.send(.reconcilePlatformState)

        let termSnap = await engine.snapshot()
        #expect(termSnap.routes.count == 1, "Route must not be deleted on application exit")

        let termRoute = try #require(termSnap.routes.first)
        #expect(termRoute.desiredState == .active)
        #expect(termRoute.actualState == .unavailable)
        #expect(termRoute.failureReasonCode == .sourceProcessTerminated)
        #expect(termRoute.failureReason?.contains("Spotify") == true)
        #expect(termRoute.retryCount >= 1)
        #expect(termRoute.lastSuccessfulRevision == priorSuccessRev)
    }

    @Test("Process relaunch with new PID rebinds and restores route")
    func testProcessRelaunchWithNewPIDRebindsAndRestoresRoute() async throws {
        let (engine, _, procProvider, mockRuntime) = await makeHarness()
        let snap = await engine.snapshot()

        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: spotify.id, destinationID: speaker.id)))

        // Terminate Spotify
        procProvider.processesList = []
        procProvider.applicationsList = []
        try await engine.send(.reconcilePlatformState)

        #expect((await engine.snapshot()).routes.first?.actualState == .unavailable)

        // Relaunch Spotify with new PID 4040 and new HAL object handle 555
        let relaunchedSpotify = ProcessRecord(
            processObjectID: 555,
            pid: 4040,
            bundleID: "com.spotify.client",
            isRunning: true
        )
        procProvider.processesList = [relaunchedSpotify]
        procProvider.applicationsList = [
            ApplicationIdentity(
                bundleID: "com.spotify.client",
                displayName: "Spotify",
                processInstances: [relaunchedSpotify]
            )
        ]
        try await engine.send(.reconcilePlatformState)

        let restoredSnap = await engine.snapshot()
        let restoredRoute = try #require(restoredSnap.routes.first)
        #expect(restoredRoute.actualState == .running)
        #expect(restoredRoute.failureReason == nil)
        #expect(restoredRoute.failureReasonCode == nil)
        #expect(restoredRoute.retryCount == 0)

        // Verify source PID updated
        let updatedSource = try #require(restoredSnap.sources.first(where: { $0.displayName == "Spotify" }))
        #expect(updatedSource.identity.processIdentifier == 4040)

        // Verify runtime plan bound to new object handle 555
        let lastPlan = try #require(await mockRuntime.appliedPlans.last)
        let routeSpec = try #require(lastPlan.routes.first(where: { $0.routeID == restoredRoute.id }))
        #expect(routeSpec.processObjectID == 555)
    }

    @Test("Explicit user disable transitions to stopped with nil failure reason")
    func testExplicitUserDisableTransitionsToStoppedWithNilFailureReason() async throws {
        let (engine, _, _, _) = await makeHarness()
        let snap = await engine.snapshot()

        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: spotify.id, destinationID: speaker.id)))
        let activeRoute = try #require((await engine.snapshot()).routes.first)
        #expect(activeRoute.actualState == .running)

        // Disable route
        try await engine.send(.setRouteEnabled(routeID: activeRoute.id, enabled: false))

        let disabledSnap = await engine.snapshot()
        let disabledRoute = try #require(disabledSnap.routes.first)
        #expect(disabledRoute.enabled == false)
        #expect(disabledRoute.desiredState == .disabled)
        #expect(disabledRoute.actualState == .stopped)
        #expect(disabledRoute.failureReason == nil)
        #expect(disabledRoute.failureReasonCode == nil)

        // Re-enable route
        try await engine.send(.setRouteEnabled(routeID: activeRoute.id, enabled: true))

        let reenabledSnap = await engine.snapshot()
        let reenabledRoute = try #require(reenabledSnap.routes.first)
        #expect(reenabledRoute.enabled == true)
        #expect(reenabledRoute.desiredState == .active)
        #expect(reenabledRoute.actualState == .running)
        #expect(reenabledRoute.failureReason == nil)
    }

    @Test("Transaction rollback on invalid mutation leaves existing routes untouched")
    func testTransactionRollbackOnInvalidMutationLeavesExistingRoutesUntouched() async throws {
        let (engine, _, _, _) = await makeHarness()
        let snap = await engine.snapshot()

        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: spotify.id, destinationID: speaker.id)))
        let snapBefore = await engine.snapshot()
        let revisionBefore = snapBefore.revision
        let validRoute = try #require(snapBefore.routes.first)
        #expect(validRoute.actualState == .running)

        // Attempt invalid command: invalid gain out of bounds (3.5 > 2.0)
        var caughtError = false
        do {
            try await engine.send(.setRouteGain(routeID: validRoute.id, gain: 3.5))
        } catch {
            caughtError = true
        }
        #expect(caughtError == true)

        // State revision and route parameters must remain completely untouched
        let snapAfter = await engine.snapshot()
        #expect(snapAfter.revision == revisionBefore)
        let routeAfter = try #require(snapAfter.routes.first)
        #expect(routeAfter.gain == 1.0)
        #expect(routeAfter.actualState == .running)
    }

    @Test("P1-C: Dormant route identity is stable across multiple profile activations")
    func testDormantRouteIdentityIsStableAcrossActivations() async throws {
        let (engine, _, _, _) = await makeHarness()

        let intentID = UUID()
        let profile = Profile(
            name: "Studio Disconnected",
            routingIntent: [
                RouteIntent(
                    id: intentID,
                    sourceSelector: .processName("Logic Pro"),
                    destinationSelector: .deviceName("External Interface (Disconnected)")
                )
            ]
        )
        try await engine.send(.createProfile(profile))

        // First activation with disconnected endpoints
        try await engine.send(.activateProfile(profile.id))
        let snap1 = await engine.snapshot()
        let route1 = try #require(snap1.routes.first)
        #expect(route1.id == RouteID(rawValue: intentID))
        #expect(route1.actualState == .unavailable)

        // Reactivate the same profile again (e.g. user toggles or reloads)
        try await engine.send(.activateProfile(profile.id))
        let snap2 = await engine.snapshot()
        let route2 = try #require(snap2.routes.first)
        #expect(route2.id == route1.id, "RouteID must remain stable across multiple activations")
        #expect(route2.sourceID == route1.sourceID, "Dormant SourceID must remain stable across activations")
        #expect(route2.destinationID == route1.destinationID, "Dormant DestinationID must remain stable across activations")
    }

    @Test("P1-D: Dormant endpoints have corresponding GraphNodes in canonical RoutingGraph")
    func testDormantEndpointHasCanonicalGraphNode() async throws {
        let (engine, _, _, _) = await makeHarness()

        let intentID = UUID()
        let profile = Profile(
            name: "Dormant Node Test",
            routingIntent: [
                RouteIntent(
                    id: intentID,
                    sourceSelector: .processName("Offline Podcast"),
                    destinationSelector: .deviceName("Offline Monitor")
                )
            ]
        )
        try await engine.send(.createProfile(profile))
        try await engine.send(.activateProfile(profile.id))

        let snap = await engine.snapshot()
        let dormantRoute = try #require(snap.routes.first)
        let graph = snap.graph

        // Invariant: every dormant source endpoint ID must have a matching .source node in nodeCatalog
        let srcNodeID = NodeID(rawValue: dormantRoute.sourceID.rawValue)
        let srcNode = try #require(graph.nodeCatalog[srcNodeID], "Canonical graph must contain GraphNode for dormant source")
        if case .source(let s) = srcNode {
            #expect(s.id == dormantRoute.sourceID)
        } else {
            Issue.record("Expected .source GraphNode but got \(srcNode)")
        }

        // Invariant: every dormant destination endpoint ID must have a matching .destination node in nodeCatalog
        let dstNodeID = NodeID(rawValue: dormantRoute.destinationID.rawValue)
        let dstNode = try #require(graph.nodeCatalog[dstNodeID], "Canonical graph must contain GraphNode for dormant destination")
        if case .destination(let d) = dstNode {
            #expect(d.id == dormantRoute.destinationID)
        } else {
            Issue.record("Expected .destination GraphNode but got \(dstNode)")
        }
    }
}
