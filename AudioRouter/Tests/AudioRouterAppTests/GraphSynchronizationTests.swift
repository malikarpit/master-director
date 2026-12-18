import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio
@testable import AudioRouterUI

// MARK: - Mock Collaborators for UI Synchronization Tests

private final class SyncMockDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []

    func observeDevices() async -> AsyncStream<[DeviceRecord]> {
        AsyncStream { $0.yield(self.devicesList) }
    }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? {
        devicesList.first(where: { $0.uid == uid })
    }
    func defaultOutputDeviceUID() async -> DeviceUID? {
        devicesList.first(where: { $0.direction == .output })?.uid
    }
}

private final class SyncMockProcessProvider: ProcessProviding, @unchecked Sendable {
    var processesList: [ProcessRecord] = []
    var applicationsList: [ApplicationIdentity] = []

    func observeProcesses() async -> AsyncStream<[ProcessRecord]> {
        AsyncStream { $0.yield(self.processesList) }
    }
    func currentProcesses() async -> [ProcessRecord] { processesList }
    func process(for pid: pid_t) async -> ProcessRecord? {
        processesList.first(where: { $0.pid == pid })
    }
    func applications() async -> [ApplicationIdentity] { applicationsList }
}

private final class SyncMockCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 1000, tapUID: "mock-tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor SyncMockAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeRouteIDs: Set<RouteID> = []

    func apply(_ plan: ExecutionPlan) async throws {
        appliedPlans.append(plan)
        activeRouteIDs = Set(plan.routes.map(\.routeID))
    }
    func stopAll() async { activeRouteIDs.removeAll() }
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
    var activeExecutorCount: Int { activeRouteIDs.count }
}

// MARK: - Test Suite

@Suite("Mixer ↔ Graph View Live Snapshot Synchronization Tests")
struct GraphSynchronizationTests {

    @MainActor
    private func makeLiveHarness() async -> (
        engine: DefaultAudioRouterEngine,
        devices: SyncMockDeviceProvider,
        processes: SyncMockProcessProvider,
        mixerVM: MixerViewModel,
        graphVM: GraphViewModel
    ) {
        let devProvider = SyncMockDeviceProvider()
        let procProvider = SyncMockProcessProvider()
        let capProvider = SyncMockCaptureProvider()
        let mockRuntime = SyncMockAudioRuntime()
        let compiler = GraphCompiler()
        let eventBus = EventBus()

        let speaker = DeviceRecord(
            uid: "MacBookSpeakerUID",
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

        let mixerVM = MixerViewModel(engine: engine)
        let graphVM = GraphViewModel(engine: engine)

        await mixerVM.start()
        await graphVM.start()

        return (engine, devProvider, procProvider, mixerVM, graphVM)
    }

    // MARK: - Legacy Mock Synchronization Test

    @Test("Gate 11, 12, 13: Full Bidirectional Synchronization Between Mixer and Graph")
    @MainActor
    func testBidirectionalMixerGraphSynchronization() async {
        let srcID = SourceID()
        let dstID = DestinationID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(id: dstID, displayName: "AirPods", kind: .physicalOutput)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        )

        let sharedEngine = MockMixerEngine(initialSnapshot: initialSnapshot)

        let mixerVM = MixerViewModel(engine: sharedEngine)
        let graphVM = GraphViewModel(engine: sharedEngine)

        await mixerVM.start()
        await graphVM.start()

        #expect(mixerVM.channels.first?.activeRoutes.isEmpty == true)
        #expect(graphVM.connections.isEmpty)

        // Route Created in Graph Syncs to Mixer
        await graphVM.createRoute(sourceID: srcID, destinationID: dstID)
        try? await Task.sleep(nanoseconds: 20_000_000)

        #expect(graphVM.connections.count == 1)
        let createdRouteID = graphVM.connections.first!.id

        #expect(mixerVM.channels.first?.activeRoutes.count == 1)
        #expect(mixerVM.channels.first?.activeRoutes.first?.id == createdRouteID)

        graphVM.selection.select(routeID: createdRouteID)
        let conn = graphVM.connections.first!
        #expect(conn.gain == 1.0)
        #expect(conn.gainDB == 0.0)
        #expect(conn.isMuted == false)

        mixerVM.stop()
        graphVM.stop()
    }

    // MARK: - Live DefaultAudioRouterEngine Synchronization Tests

    @Test("Real Engine: Simultaneous Boot Parity between Mixer and Graph")
    @MainActor
    func testRealEngineMixerAndGraphBootParity() async throws {
        let (_, _, _, mixerVM, graphVM) = await makeLiveHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        #expect(mixerVM.revision == StateRevision(rawValue: 1))
        #expect(mixerVM.channels.count == 1)
        #expect(mixerVM.destinations.count == 2)
        #expect(mixerVM.channels.first?.activeRoutes.isEmpty == true)

        let sourceNodes = graphVM.nodes.filter { $0.kind == .source }
        let destNodes = graphVM.nodes.filter { $0.kind == .destination }
        #expect(sourceNodes.count == 1)
        #expect(destNodes.count == 2)
        #expect(graphVM.connections.isEmpty)
    }

    @Test("Real Engine: Route Creation Parity and Lifecycle State Synchronization")
    @MainActor
    func testRealEngineRouteCreationParity() async throws {
        let (engine, _, _, mixerVM, graphVM) = await makeLiveHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap = await engine.snapshot()
        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // Create route from Graph View
        await graphVM.createRoute(sourceID: spotify.id, destinationID: speaker.id)
        try? await Task.sleep(nanoseconds: 30_000_000)

        // Verify Graph Connection
        #expect(graphVM.connections.count == 1)
        let graphRoute = try #require(graphVM.connections.first)
        #expect(graphRoute.actualState == .running)
        #expect(graphRoute.desiredState == .active)
        #expect(graphRoute.failureReason == nil)
        #expect(graphRoute.failureReasonCode == nil)
        #expect(graphRoute.isDegraded == false)

        // Verify Mixer Channel Strip reflects the EXACT same route state
        let mixerChannel = try #require(mixerVM.channels.first)
        #expect(mixerChannel.activeRoutes.count == 1)
        let mixerRoute = try #require(mixerChannel.activeRoutes.first)

        #expect(mixerRoute.id == graphRoute.id)
        #expect(mixerRoute.actualState == .running)
        #expect(mixerRoute.desiredState == .active)
        #expect(mixerRoute.failureReason == nil)
        #expect(mixerRoute.failureReasonCode == nil)
        #expect(mixerRoute.gain == 1.0)
        #expect(mixerRoute.isMuted == false)
    }

    @Test("Real Engine: In-Flight Dynamic Parameter Synchronization")
    @MainActor
    func testRealEngineDynamicParameterSynchronization() async throws {
        let (engine, _, _, mixerVM, graphVM) = await makeLiveHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap = await engine.snapshot()
        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        await graphVM.createRoute(sourceID: spotify.id, destinationID: speaker.id)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let routeID = try #require(graphVM.connections.first?.id)

        // 1. Adjust Gain in Mixer
        await mixerVM.setGain(routeID: routeID, gain: 0.6)
        try? await Task.sleep(nanoseconds: 30_000_000)

        // Both views reflect gain 0.6
        let mixerRouteGain = try #require(mixerVM.channels.first?.activeRoutes.first)
        let graphRouteGain = try #require(graphVM.connections.first)
        #expect(mixerRouteGain.gain == 0.6)
        #expect(graphRouteGain.gain == 0.6)
        #expect(abs(mixerRouteGain.gainDB - graphRouteGain.gainDB) < 0.05)

        // 2. Adjust Mute in Graph
        await graphVM.setMute(routeID: routeID, isMuted: true)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let mixerRouteMute = try #require(mixerVM.channels.first?.activeRoutes.first)
        let graphRouteMute = try #require(graphVM.connections.first)
        #expect(mixerRouteMute.isMuted == true)
        #expect(graphRouteMute.isMuted == true)
    }

    @Test("Real Engine: Dormant Route and Device Disconnect Synchronization")
    @MainActor
    func testRealEngineDormantRouteSynchronization() async throws {
        let (engine, devProvider, _, mixerVM, graphVM) = await makeLiveHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap = await engine.snapshot()
        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))
        let airPods = try #require(snap.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        // Create 2 routes: Spotify -> Speakers and Spotify -> AirPods
        await graphVM.createRoute(sourceID: spotify.id, destinationID: speaker.id)
        await graphVM.createRoute(sourceID: spotify.id, destinationID: airPods.id)
        try? await Task.sleep(nanoseconds: 30_000_000)

        #expect(graphVM.connections.count == 2)
        #expect(mixerVM.channels.first?.activeRoutes.count == 2)

        // Disconnect AirPods
        devProvider.devicesList = [
            DeviceRecord(
                uid: "MacBookSpeakerUID",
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
        try? await Task.sleep(nanoseconds: 30_000_000)

        // Both views must preserve both routes
        #expect(graphVM.connections.count == 2, "Graph must retain dormant route")
        #expect(mixerVM.channels.first?.activeRoutes.count == 2, "Mixer must retain dormant route")

        // AirPods route state parity
        let airPodsGraphConn = try #require(graphVM.connections.first(where: { $0.destinationID == airPods.id }))
        let airPodsMixerRoute = try #require(mixerVM.channels.first?.activeRoutes.first(where: { $0.destinationID == airPods.id }))

        #expect(airPodsGraphConn.actualState == .unavailable)
        #expect(airPodsMixerRoute.actualState == .unavailable)

        #expect(airPodsGraphConn.failureReasonCode == .destinationDisconnected)
        #expect(airPodsMixerRoute.failureReasonCode == .destinationDisconnected)

        #expect(airPodsGraphConn.failureReason?.contains("Arpit’s AirPods") == true)
        #expect(airPodsMixerRoute.failureReason?.contains("Arpit’s AirPods") == true)

        #expect(airPodsGraphConn.isDegraded == true)

        // Speaker route remains actively running and healthy in both views
        let speakerGraphConn = try #require(graphVM.connections.first(where: { $0.destinationID == speaker.id }))
        let speakerMixerRoute = try #require(mixerVM.channels.first?.activeRoutes.first(where: { $0.destinationID == speaker.id }))
        #expect(speakerGraphConn.actualState == .running)
        #expect(speakerMixerRoute.actualState == .running)
        #expect(speakerGraphConn.isDegraded == false)
    }

    @Test("Real Engine: Hardware Reconnection and Route Re-Arming Synchronization")
    @MainActor
    func testRealEngineHardwareReconnectionSynchronization() async throws {
        let (engine, devProvider, _, mixerVM, graphVM) = await makeLiveHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap = await engine.snapshot()
        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let airPods = try #require(snap.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        await graphVM.createRoute(sourceID: spotify.id, destinationID: airPods.id)
        try? await Task.sleep(nanoseconds: 30_000_000)

        // Disconnect AirPods
        devProvider.devicesList = []
        try await engine.send(.reconcilePlatformState)
        try? await Task.sleep(nanoseconds: 30_000_000)

        #expect(graphVM.connections.first?.actualState == .unavailable)
        #expect(mixerVM.channels.first?.activeRoutes.first?.actualState == .unavailable)

        // Reconnect AirPods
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
        try? await Task.sleep(nanoseconds: 30_000_000)

        // Both views restore route to running
        let graphRouteRestored = try #require(graphVM.connections.first)
        let mixerRouteRestored = try #require(mixerVM.channels.first?.activeRoutes.first)

        #expect(graphRouteRestored.actualState == .running)
        #expect(mixerRouteRestored.actualState == .running)
        #expect(graphRouteRestored.failureReason == nil)
        #expect(mixerRouteRestored.failureReason == nil)
        #expect(graphRouteRestored.failureReasonCode == nil)
        #expect(mixerRouteRestored.failureReasonCode == nil)
        #expect(graphRouteRestored.isDegraded == false)
    }

    @Test("Real Engine: Explicit Disable and Enable Synchronization")
    @MainActor
    func testRealEngineExplicitDisableSynchronization() async throws {
        let (engine, _, _, mixerVM, graphVM) = await makeLiveHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap = await engine.snapshot()
        let spotify = try #require(snap.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        await graphVM.createRoute(sourceID: spotify.id, destinationID: speaker.id)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let routeID = try #require(graphVM.connections.first?.id)

        // Explicitly disable route in Mixer
        await mixerVM.setEnabled(routeID: routeID, isEnabled: false)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let mixerRouteDisabled = try #require(mixerVM.channels.first?.activeRoutes.first)
        let graphRouteDisabled = try #require(graphVM.connections.first)

        #expect(mixerRouteDisabled.isEnabled == false)
        #expect(graphRouteDisabled.isEnabled == false)
        #expect(mixerRouteDisabled.desiredState == .disabled)
        #expect(graphRouteDisabled.desiredState == .disabled)
        #expect(mixerRouteDisabled.actualState == .stopped)
        #expect(graphRouteDisabled.actualState == .stopped)
        #expect(mixerRouteDisabled.failureReason == nil)
        #expect(graphRouteDisabled.failureReason == nil)

        // Re-enable in Graph
        await graphVM.setEnabled(routeID: routeID, isEnabled: true)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let mixerRouteEnabled = try #require(mixerVM.channels.first?.activeRoutes.first)
        let graphRouteEnabled = try #require(graphVM.connections.first)

        #expect(mixerRouteEnabled.isEnabled == true)
        #expect(graphRouteEnabled.isEnabled == true)
        #expect(mixerRouteEnabled.desiredState == .active)
        #expect(graphRouteEnabled.desiredState == .active)
        #expect(mixerRouteEnabled.actualState == .running)
        #expect(graphRouteEnabled.actualState == .running)
    }
}
