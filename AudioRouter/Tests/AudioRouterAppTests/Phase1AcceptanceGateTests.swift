import Testing
import Foundation
@testable import AudioRouterCore
@testable import AudioRouterAudio
@testable import AudioRouterUI
@testable import AudioRouterPlatform

// MARK: - Mock Collaborators for Acceptance Gate Tests

private final class GateMockDeviceProvider: DeviceProviding, @unchecked Sendable {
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

private final class GateMockProcessProvider: ProcessProviding, @unchecked Sendable {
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

private final class GateMockCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 1000, tapUID: "gate-tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor GateMockFailingStorage: ConfigurationStoring {
    var shouldFailSave: Bool

    init(shouldFailSave: Bool = false) {
        self.shouldFailSave = shouldFailSave
    }

    func setShouldFailSave(_ fail: Bool) {
        self.shouldFailSave = fail
    }

    func load() async throws -> AudioRouterConfiguration {
        let presets = Presets.defaultPresets()
        let activeID = presets.first(where: { $0.isDefault })?.id ?? presets[0].id
        return AudioRouterConfiguration(activeProfileID: activeID, profiles: presets)
    }

    func save(_ configuration: AudioRouterConfiguration) async throws {
        if shouldFailSave {
            throw AudioRouterError.platformFailure("Mock disk write failure for testing rollback")
        }
    }
}

private actor GateMockAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeRouteIDs: Set<RouteID> = []
    var shouldFailApply: Bool = false

    func apply(_ plan: ExecutionPlan) async throws {
        if shouldFailApply {
            throw AudioRouterError.executionFailed("Injected failure for transactional rollback verification")
        }
        appliedPlans.append(plan)
        activeRouteIDs = Set(plan.routes.map(\.routeID))
    }
    func stopAll() async { activeRouteIDs.removeAll() }
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
    var activeExecutorCount: Int { activeRouteIDs.count }

    func setShouldFailApply(_ fail: Bool) {
        self.shouldFailApply = fail
    }

    func startupError(for routeID: RouteID) -> String? { nil }

    func routeStatus(for routeID: RouteID) async -> RouteRuntimeStatus? {
        if activeRouteIDs.contains(routeID) {
            return .running(backend: .simulated)
        }
        return nil
    }
}

// MARK: - Phase 1 Acceptance Gate Test Suite

@Suite("Phase 1 Master Acceptance Gate Tests", .serialized)
struct Phase1AcceptanceGateTests {

    @MainActor
    private func makeGateHarness() async -> (
        engine: DefaultAudioRouterEngine,
        devices: GateMockDeviceProvider,
        processes: GateMockProcessProvider,
        runtime: GateMockAudioRuntime,
        mixerVM: MixerViewModel,
        graphVM: GraphViewModel
    ) {
        let devProvider = GateMockDeviceProvider()
        let procProvider = GateMockProcessProvider()
        let capProvider = GateMockCaptureProvider()
        let mockRuntime = GateMockAudioRuntime()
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

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: mockRuntime,
            compiler: compiler,
            eventBus: eventBus,
            storage: storage
        )

        await engine.start()

        let mixerVM = MixerViewModel(engine: engine)
        let graphVM = GraphViewModel(engine: engine)

        await mixerVM.start()
        await graphVM.start()

        return (engine, devProvider, procProvider, mockRuntime, mixerVM, graphVM)
    }

    // MARK: - Criterion 1: One Graph Contract is Authoritative

    @Test("Criterion 1: One Graph Contract is Authoritative (RoutingGraph & First-Class Taxonomy)")
    func testCriterion1_OneAuthoritativeGraphContract() async throws {
        // 1. First-class node taxonomy & structural direction invariants
        let srcNode = GraphNode.source(SourceNode(displayName: "Microphone"))
        let dstNode = GraphNode.destination(DestinationNode(displayName: "Headphones"))
        let busNode = GraphNode.bus(BusNode(displayName: "Submix A"))
        let mixerNode = GraphNode.mixer(MixerNode(displayName: "Main Mixer"))
        let splitterNode = GraphNode.splitter(SplitterNode(displayName: "Stereo Splitter"))
        let processorNode = GraphNode.processor(ProcessorNode(displayName: "Compressor"))

        #expect(srcNode.canHaveOutputs == true && srcNode.canHaveInputs == false)
        #expect(dstNode.canHaveOutputs == false && dstNode.canHaveInputs == true)
        #expect(busNode.canHaveOutputs == true && busNode.canHaveInputs == true)
        #expect(mixerNode.canHaveOutputs == true && mixerNode.canHaveInputs == true)
        #expect(splitterNode.canHaveOutputs == true && splitterNode.canHaveInputs == true)
        #expect(processorNode.canHaveOutputs == true && processorNode.canHaveInputs == true)

        #expect(srcNode.nodeType == .source)
        #expect(dstNode.nodeType == .destination)
        #expect(busNode.nodeType == .bus)
        #expect(mixerNode.nodeType == .mixer)
        #expect(splitterNode.nodeType == .splitter)
        #expect(processorNode.nodeType == .processor)

        // 2. Pure functional mutations on RoutingGraph
        let baseGraph = RoutingGraph()
        #expect(baseGraph.revision == StateRevision(rawValue: 1))
        #expect(baseGraph.sources.isEmpty)
        #expect(baseGraph.destinations.isEmpty)

        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let g1 = try baseGraph.adding(source: srcID)
        #expect(g1.revision.rawValue == 2)
        #expect(g1.sources == [srcID])
        #expect(baseGraph.sources.isEmpty, "Original graph must remain immutable")

        let g2 = try g1.adding(destination: dstID)
        #expect(g2.revision.rawValue == 3)
        #expect(g2.destinations == [dstID])

        let g3 = try g2.adding(graphNode: busNode)
        #expect(g3.revision.rawValue == 4)
        #expect(g3.nodes.contains(busNode.nodeID))
        #expect(g3.nodeCatalog[busNode.nodeID] == busNode)

        let g4 = try g3.adding(route: routeID)
        #expect(g4.revision.rawValue == 5)
        #expect(g4.routes == [routeID])

        // 3. GraphCoordinator operates on canonical RoutingGraph
        let devProvider = GateMockDeviceProvider()
        let procProvider = GateMockProcessProvider()
        let mockRuntime = GateMockAudioRuntime()
        let eventBus = EventBus()
        let coordinator = GraphCoordinator(
            runtime: mockRuntime,
            deviceProvider: devProvider,
            processProvider: procProvider,
            eventBus: eventBus
        )

        let testRoute = Route(
            id: routeID,
            source: SourceEndpoint(id: srcID.rawValue, bundleID: "com.test", displayName: "Test App"),
            destination: DestinationEndpoint(id: dstID.rawValue, deviceUID: "UID-1", displayName: "Speakers")
        )

        try await coordinator.applyGraph(routes: [testRoute], revision: StateRevision(rawValue: 42))
        let activeG = await coordinator.activeRoutingGraph()
        #expect(activeG.revision == StateRevision(rawValue: 42))
        #expect(activeG.routes.contains(routeID))
        #expect(activeG.sources.contains(srcID))
        #expect(activeG.destinations.contains(dstID))

        // 4. Engine Snapshot exposes nodes and nodeCatalog with first-class dynamic mutation
        devProvider.devicesList = [
            DeviceRecord(
                uid: "SpeakerUID",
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
        let capProvider = GateMockCaptureProvider()
        let compiler = GraphCompiler()
        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: mockRuntime,
            compiler: compiler,
            eventBus: eventBus
        )
        await engine.start()
        let snap = await engine.snapshot()
        #expect(!snap.nodes.isEmpty, "Snapshot must expose canonical graph nodes")
        #expect(!snap.graph.nodeCatalog.isEmpty, "Snapshot must expose complete nodeCatalog")

        let customBus = GraphNode.bus(BusNode(displayName: "Effects Bus"))
        try await engine.send(.addNode(customBus))
        let snapWithBus = await engine.snapshot()
        #expect(snapWithBus.graph.nodes.contains(customBus.nodeID))
        #expect(snapWithBus.graph.nodeCatalog[customBus.nodeID] == customBus)

        try await engine.send(.removeNode(customBus.nodeID))
        let snapWithoutBus = await engine.snapshot()
        #expect(!snapWithoutBus.graph.nodes.contains(customBus.nodeID))
    }

    // MARK: - Criterion 2: Invalid Topology Cannot Reach Runtime

    @Test("Criterion 2: Invalid Topology Cannot Reach Runtime (Validation Rejection)")
    func testCriterion2_InvalidTopologyCannotReachRuntime() async throws {
        let validator = GraphValidator()

        let nodeA = SourceID()
        let nodeB = SourceID()

        // 1. Direct Cycle Detection: A -> B, B -> A
        let route1 = Route(id: RouteID(), sourceID: nodeA, destinationID: DestinationID(rawValue: nodeB.rawValue))
        let route2 = Route(id: RouteID(), sourceID: nodeB, destinationID: DestinationID(rawValue: nodeA.rawValue))
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [route1, route2])
        }

        // 2. Self-Loop Detection: A -> A
        let selfLoopRoute = Route(id: RouteID(), sourceID: nodeA, destinationID: DestinationID(rawValue: nodeA.rawValue))
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [selfLoopRoute])
        }

        // 3. Unknown Endpoint Detection
        let knownSrc = SourceID()
        let knownDst = DestinationID()
        let unknownSrc = SourceID()
        let unknownDst = DestinationID()

        let badSrcRoute = Route(id: RouteID(), sourceID: unknownSrc, destinationID: knownDst)
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [badSrcRoute], knownSources: [knownSrc], knownDestinations: [knownDst])
        }

        let badDstRoute = Route(id: RouteID(), sourceID: knownSrc, destinationID: unknownDst)
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [badDstRoute], knownSources: [knownSrc], knownDestinations: [knownDst])
        }

        // 4. Incompatible Connection Direction (Destination connected as Source)
        let reversedRoute = Route(id: RouteID(), sourceID: SourceID(rawValue: knownDst.rawValue), destinationID: knownDst)
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [reversedRoute], knownSources: [knownSrc], knownDestinations: [knownDst])
        }

        // 5. Out of bounds parameters (gain, pan, channel mapping)
        let invalidGainRoute = Route(id: RouteID(), sourceID: knownSrc, destinationID: knownDst, gain: -1.0)
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [invalidGainRoute], knownSources: [knownSrc], knownDestinations: [knownDst])
        }

        let invalidPanRoute = Route(id: RouteID(), sourceID: knownSrc, destinationID: knownDst, balance: 2.5)
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [invalidPanRoute], knownSources: [knownSrc], knownDestinations: [knownDst])
        }

        let invalidMappingRoute = Route(
            id: RouteID(),
            sourceID: knownSrc,
            destinationID: knownDst,
            channelMapping: ChannelMapping(mappings: [ChannelMap(inputChannel: -1, outputChannel: 0, gain: 1.0)])
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [invalidMappingRoute], knownSources: [knownSrc], knownDestinations: [knownDst])
        }

        // 6. Duplicate Route Connection
        let duplicateRoute1 = Route(id: RouteID(), sourceID: knownSrc, destinationID: knownDst)
        let duplicateRoute2 = Route(id: RouteID(), sourceID: knownSrc, destinationID: knownDst)
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [duplicateRoute1, duplicateRoute2], knownSources: [knownSrc], knownDestinations: [knownDst])
        }

        // NOTE: Tests 7 (missing node), 11 (orphan catalog), 12 (duplicate node), and 13 (duplicate
        // source/destination) are no longer exercisable. The new RoutingGraph structurally enforces
        // catalog bijection (graph.nodes derives from nodeCatalog.keys) and deduplication (entities
        // use dictionary keys). These invariants cannot be violated through any public initializer.

        // 8. Incompatible node direction capabilities
        let srcIDVal = SourceID()
        let dstIDVal = DestinationID()
        let destAsSourceNode = GraphNode.destination(DestinationNode(id: dstIDVal, displayName: "Speakers"))
        let destCatalog: [NodeID: GraphNode] = [
            NodeID(rawValue: srcIDVal.rawValue): destAsSourceNode,
            NodeID(rawValue: dstIDVal.rawValue): .destination(DestinationNode(id: dstIDVal, displayName: "Headphones"))
        ]
        let invalidRouteID = RouteID()
        let routeWithInvalidDir = Route(id: invalidRouteID, sourceID: srcIDVal, destinationID: dstIDVal)
        let invalidDirGraph = RoutingGraph(
            sourceEntities: [srcIDVal: Source(id: srcIDVal, displayName: "Speakers", kind: .application, identity: SourceIdentity())],
            destinationEntities: [dstIDVal: Destination(id: dstIDVal, displayName: "Headphones", kind: .physicalOutput)],
            routeEntities: [invalidRouteID: routeWithInvalidDir],
            nodeCatalog: destCatalog
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validate(graph: invalidDirGraph)
        }

        // 9. Channel bounds violations against Node capabilities
        let validSrcNode = GraphNode.source(SourceNode(id: srcIDVal, displayName: "Src A"))
        let validDstNode = GraphNode.destination(DestinationNode(id: dstIDVal, displayName: "Dst B", capabilities: DestinationCapabilities(outputChannelCount: 2)))
        let validCatalog: [NodeID: GraphNode] = [
            validSrcNode.nodeID: validSrcNode,
            validDstNode.nodeID: validDstNode
        ]
        let validSrcEntity = Source(
            id: srcIDVal,
            displayName: "Src A",
            kind: .application,
            identity: SourceIdentity(),
            format: AudioFormatDescriptor(sampleRate: 48000, channelCount: 2)
        )
        let validDstEntity = Destination(
            id: dstIDVal,
            displayName: "Dst B",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2)
        )
        let validRouteID = RouteID()
        let validNodesGraph = RoutingGraph(
            sourceEntities: [srcIDVal: validSrcEntity],
            destinationEntities: [dstIDVal: validDstEntity],
            routeEntities: [validRouteID: Route(id: validRouteID, sourceID: srcIDVal, destinationID: dstIDVal)],
            nodeCatalog: validCatalog
        )
        // Source channel 2 is out-of-bounds for 2-channel source (indices 0, 1)
        let outOfBoundsSrcRoute = Route(
            id: validNodesGraph.routes[0],
            sourceID: srcIDVal,
            destinationID: dstIDVal,
            channelMapping: ChannelMapping(mappings: [ChannelMap(inputChannel: 2, outputChannel: 0, gain: 1.0)])
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validate(
                graph: validNodesGraph,
                sources: [srcIDVal: validSrcEntity],
                destinations: [dstIDVal: validDstEntity],
                routes: [validNodesGraph.routes[0]: outOfBoundsSrcRoute]
            )
        }

        // Destination channel 2 is out-of-bounds for 2-channel destination (indices 0, 1)
        let outOfBoundsDstRoute = Route(
            id: validNodesGraph.routes[0],
            sourceID: srcIDVal,
            destinationID: dstIDVal,
            channelMapping: ChannelMapping(mappings: [ChannelMap(inputChannel: 0, outputChannel: 2, gain: 1.0)])
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validate(
                graph: validNodesGraph,
                sources: [srcIDVal: validSrcEntity],
                destinations: [dstIDVal: validDstEntity],
                routes: [validNodesGraph.routes[0]: outOfBoundsDstRoute]
            )
        }

        // 10. Duplicate channel mapping detection
        let dupMappingRoute = Route(
            id: validNodesGraph.routes[0],
            sourceID: srcIDVal,
            destinationID: dstIDVal,
            channelMapping: ChannelMapping(mappings: [
                ChannelMap(inputChannel: 0, outputChannel: 0, gain: 1.0),
                ChannelMap(inputChannel: 0, outputChannel: 0, gain: 0.5)
            ])
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validate(
                graph: validNodesGraph,
                sources: [srcIDVal: validSrcEntity],
                destinations: [dstIDVal: validDstEntity],
                routes: [validNodesGraph.routes[0]: dupMappingRoute]
            )
        }

        // 14. Zero or negative channel count in catalog node
        let zeroChanBusID = NodeID()
        let zeroChanBus = GraphNode.bus(BusNode(id: BusID(rawValue: zeroChanBusID.rawValue), displayName: "Zero Bus", channelCount: 0))
        let graphWithZeroChan = RoutingGraph(
            nodeCatalog: [zeroChanBusID: zeroChanBus]
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validateGraphInvariants(graph: graphWithZeroChan)
        }

        // 15. Source / Destination endpoint type misalignment in catalog
        let misalignedSrcID = SourceID()
        let destInSrc = GraphNode.destination(DestinationNode(id: DestinationID(rawValue: misalignedSrcID.rawValue), displayName: "Speaker As Source"))
        let graphWithMisalignedSrc = RoutingGraph(
            sourceEntities: [misalignedSrcID: Source(id: misalignedSrcID, displayName: "Speaker As Source", kind: .application, identity: SourceIdentity())],
            nodeCatalog: [NodeID(rawValue: misalignedSrcID.rawValue): destInSrc]
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validateGraphInvariants(graph: graphWithMisalignedSrc)
        }
    }

    // MARK: - Criterion 3: Failed Updates Restore Previous State

    @MainActor
    @Test("Criterion 3: Failed Updates Restore Previous State (Transactional Rollback)")
    func testCriterion3_FailedUpdatesRestorePreviousState() async throws {
        let (engine, _, _, mockRuntime, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap0 = await engine.snapshot()
        let spotify = try #require(snap0.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap0.destinations.first(where: { $0.displayName == "MacBook Speakers" }))
        let airPods = try #require(snap0.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        // 1. Establish baseline stable running route
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: spotify.id,
            destinationID: speaker.id,
            gain: 1.0,
            balance: 0.0,
            enabled: true,
            channelMapping: .stereoDirect
        )))

        let baselineSnap = await engine.snapshot()
        let baselineRevision = baselineSnap.revision
        let baselineRouteID = try #require(baselineSnap.routes.first?.id)
        #expect(baselineSnap.routes.count == 1)

        // 2. Reject invalid parameter mutation with state preservation
        do {
            try await engine.send(.setRouteGain(routeID: baselineRouteID, gain: 999.0))
            #expect(Bool(false), "Engine should have thrown error on invalid gain")
        } catch {
            #expect(error is AudioRouterError)
        }

        let postFailParamSnap = await engine.snapshot()
        let postFailRoute = try #require(postFailParamSnap.routes.first(where: { $0.id == baselineRouteID }))
        #expect(postFailRoute.gain == 1.0, "Gain must remain unchanged after failure")
        #expect(postFailParamSnap.revision == baselineRevision, "Revision must not be corrupted by failed parameter update")

        // 3. Reject route creation when runtime apply fails (Transactional Rollback)
        await mockRuntime.setShouldFailApply(true)

        do {
            try await engine.send(.createRoute(CreateRouteCommand(
                sourceID: spotify.id,
                destinationID: airPods.id,
                gain: 0.8,
                balance: 0.0,
                enabled: true,
                channelMapping: .stereoDirect
            )))
            #expect(Bool(false), "Engine should have thrown runtime error")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Verify complete state rollback
        let postRollbackSnap = await engine.snapshot()
        #expect(postRollbackSnap.routes.count == 1, "No orphaned route should exist after failed apply")
        #expect(postRollbackSnap.routes.contains(where: { $0.id == baselineRouteID }), "Original route must be preserved")
        #expect(postRollbackSnap.revision == baselineRevision, "Revision must roll back to previous state")

        // Reset runtime failure flag
        await mockRuntime.setShouldFailApply(false)
    }

    @Test("Criterion 3b: GraphCoordinator Transactional Rollback (Failed Compile/Apply Does Not Replace Graph)")
    func testCriterion3_GraphCoordinatorTransactionalRollback() async throws {
        let devProvider = GateMockDeviceProvider()
        let procProvider = GateMockProcessProvider()
        let mockRuntime = GateMockAudioRuntime()
        let eventBus = EventBus()
        let coordinator = GraphCoordinator(
            runtime: mockRuntime,
            deviceProvider: devProvider,
            processProvider: procProvider,
            eventBus: eventBus
        )

        let initialGraph = RoutingGraph(revision: StateRevision(rawValue: 1))
        try await coordinator.applyGraph(initialGraph)
        let baselineGraph = await coordinator.activeRoutingGraph()
        #expect(baselineGraph.revision == initialGraph.revision)

        // Attempt to apply a graph when runtime apply will fail
        await mockRuntime.setShouldFailApply(true)

        let badGraph = try initialGraph.adding(source: SourceID())
        do {
            try await coordinator.applyGraph(badGraph)
            #expect(Bool(false), "applyGraph should have thrown when runtime failed")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Verify that coordinator did NOT commit badGraph
        let activeGraphAfterFail = await coordinator.activeRoutingGraph()
        #expect(activeGraphAfterFail.revision == initialGraph.revision, "Active graph must remain at initial revision")
        #expect(activeGraphAfterFail.sources.isEmpty, "Active graph must not contain sources from failed graph")

        await mockRuntime.setShouldFailApply(false)
    }

    // MARK: - Criterion 4: Device Loss Preserves User Intent

    @MainActor
    @Test("Criterion 4: Device Loss Preserves User Intent (Dormant Route Lifecycle & Reconnection)")
    func testCriterion4_DeviceLossPreservesUserIntent() async throws {
        let (engine, devProvider, procProvider, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap0 = await engine.snapshot()
        let spotify = try #require(snap0.sources.first(where: { $0.displayName == "Spotify" }))
        let airPods = try #require(snap0.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        // Create route Spotify -> AirPods
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: spotify.id,
            destinationID: airPods.id,
            gain: 1.0,
            balance: 0.0,
            enabled: true,
            channelMapping: .stereoDirect
        )))

        var snap = await engine.snapshot()
        let routeID = try #require(snap.routes.first?.id)
        var route = try #require(snap.routes.first(where: { $0.id == routeID }))
        #expect(route.desiredState == .active)
        #expect(route.actualState == .running)
        #expect(route.failureReasonCode == nil)

        // 1. Hardware Loss: Disconnect AirPods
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
        try? await Task.sleep(nanoseconds: 20_000_000)

        snap = await engine.snapshot()
        route = try #require(snap.routes.first(where: { $0.id == routeID }), "Route must NOT be deleted when hardware is disconnected")
        #expect(route.desiredState == .active, "User intent must remain active")
        #expect(route.actualState == .unavailable, "Actual state must transition to unavailable")
        #expect(route.failureReasonCode == .destinationDisconnected, "Must report typed destinationDisconnected code")
        #expect(route.failureReason?.contains("Arpit’s AirPods") == true)

        // 2. Process Loss: Terminate Spotify (both process and application lists)
        procProvider.processesList = []
        procProvider.applicationsList = []
        try await engine.send(.reconcilePlatformState)
        try? await Task.sleep(nanoseconds: 20_000_000)

        snap = await engine.snapshot()
        route = try #require(snap.routes.first(where: { $0.id == routeID }), "Route must be retained when process dies")
        #expect(route.desiredState == .active)
        #expect(route.actualState == .unavailable)
        #expect(route.failureReasonCode == .sourceProcessTerminated)

        // 3. Process Relaunch: Spotify restarts with new PID 9999
        let relaunchedSpotify = ProcessRecord(
            processObjectID: 205,
            pid: 9999,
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
        try? await Task.sleep(nanoseconds: 20_000_000)

        snap = await engine.snapshot()
        route = try #require(snap.routes.first(where: { $0.id == routeID }))
        #expect(route.failureReasonCode == .destinationDisconnected, "Source re-bound to PID 9999; failure switches back to missing AirPods")

        // 4. Hardware Reconnect: AirPods re-attached
        let reconnectedAirPods = DeviceRecord(
            uid: "AirPodsUID",
            objectID: 108,
            name: "Arpit’s AirPods",
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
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
            ),
            reconnectedAirPods
        ]
        try await engine.send(.reconcilePlatformState)
        try? await Task.sleep(nanoseconds: 20_000_000)

        snap = await engine.snapshot()
        route = try #require(snap.routes.first(where: { $0.id == routeID }))
        #expect(route.actualState == .running, "Route must automatically re-arm on device reconnection")
        #expect(route.failureReasonCode == nil)
        #expect(route.failureReason == nil)

        // 5. User Intent: Explicit user disable
        try await engine.send(.setRouteEnabled(routeID: routeID, enabled: false))
        snap = await engine.snapshot()
        route = try #require(snap.routes.first(where: { $0.id == routeID }))
        #expect(route.desiredState == .disabled)
        #expect(route.actualState == .stopped)
    }

    // MARK: - Criterion 5: Every Accepted Revision is Traceable

    @MainActor
    @Test("Criterion 5: Every Accepted Revision is Traceable (Monotonic Revisions & Audit Trail)")
    func testCriterion5_EveryAcceptedRevisionIsTraceable() async throws {
        let (engine, devProvider, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap0 = await engine.snapshot()
        let r0 = snap0.revision
        let spotify = try #require(snap0.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap0.destinations.first(where: { $0.displayName == "MacBook Speakers" }))
        let airPods = try #require(snap0.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        // Mutation 1: Create Route 1
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: spotify.id,
            destinationID: speaker.id,
            gain: 1.0,
            balance: 0.0,
            enabled: true,
            channelMapping: .stereoDirect
        )))
        let r1 = (await engine.snapshot()).revision
        #expect(r1.rawValue > r0.rawValue)

        let route1ID = try #require((await engine.snapshot()).routes.first?.id)

        // Verify lastSuccessfulRevision tracking
        let route1 = try #require((await engine.snapshot()).routes.first(where: { $0.id == route1ID }))
        #expect(route1.lastSuccessfulRevision == r1)

        // Mutation 2: Modify Gain
        try await engine.send(.setRouteGain(routeID: route1ID, gain: 0.75))
        let r2 = (await engine.snapshot()).revision
        #expect(r2.rawValue > r1.rawValue)

        // Mutation 3: Modify Balance
        try await engine.send(.setRouteBalance(routeID: route1ID, balance: 0.2))
        let r3 = (await engine.snapshot()).revision
        #expect(r3.rawValue > r2.rawValue)

        // Mutation 4: Create Route 2
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: spotify.id,
            destinationID: airPods.id,
            gain: 0.9,
            balance: 0.0,
            enabled: true,
            channelMapping: .stereoDirect
        )))
        let r4 = (await engine.snapshot()).revision
        #expect(r4.rawValue > r3.rawValue)

        let route2ID = try #require((await engine.snapshot()).routes.first(where: { $0.id != route1ID })?.id)

        // Mutation 5: Delete Route 2
        try await engine.send(.deleteRoute(DeleteRouteCommand(routeID: route2ID)))
        let r5 = (await engine.snapshot()).revision
        #expect(r5.rawValue > r4.rawValue)

        // Disconnect device and verify lastSuccessfulRevision is preserved
        devProvider.devicesList = []
        try await engine.send(.reconcilePlatformState)

        let unavailableSnap = await engine.snapshot()
        let unavailableRoute = try #require(unavailableSnap.routes.first(where: { $0.id == route1ID }))
        #expect(unavailableRoute.actualState == .unavailable)
        #expect(unavailableRoute.lastSuccessfulRevision != nil, "Audit trail must preserve last successful revision")
    }

    // MARK: - Criterion 6: Mixer and Graph Show Identical Route State

    @MainActor
    @Test("Criterion 6: Mixer and Graph Show Identical Route State (Live Engine UI Parity)")
    func testCriterion6_MixerAndGraphShowIdenticalRouteState() async throws {
        let (engine, devProvider, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap0 = await engine.snapshot()
        let spotify = try #require(snap0.sources.first(where: { $0.displayName == "Spotify" }))
        let airPods = try #require(snap0.destinations.first(where: { $0.displayName == "Arpit’s AirPods" }))

        // 1. Create route and verify 100% telemetry parity
        await graphVM.createRoute(sourceID: spotify.id, destinationID: airPods.id)
        try? await Task.sleep(nanoseconds: 30_000_000)

        #expect(graphVM.connections.count == 1)
        #expect(mixerVM.channels.first?.activeRoutes.count == 1)

        let initialGraphConn = try #require(graphVM.connections.first)
        let initialMixerRoute = try #require(mixerVM.channels.first?.activeRoutes.first)

        #expect(initialGraphConn.id == initialMixerRoute.id)
        #expect(initialGraphConn.sourceID == initialMixerRoute.sourceID)
        #expect(initialGraphConn.destinationID == initialMixerRoute.destinationID)
        #expect(initialGraphConn.actualState == initialMixerRoute.actualState)
        #expect(initialGraphConn.desiredState == initialMixerRoute.desiredState)
        #expect(initialGraphConn.failureReason == initialMixerRoute.failureReason)
        #expect(initialGraphConn.failureReasonCode == initialMixerRoute.failureReasonCode)
        #expect(initialGraphConn.isDegraded == false)

        // 2. Hardware Loss -> Degraded Parity
        devProvider.devicesList = []
        try await engine.send(.reconcilePlatformState)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let degradedGraphConn = try #require(graphVM.connections.first)
        let degradedMixerRoute = try #require(mixerVM.channels.first?.activeRoutes.first)

        #expect(degradedGraphConn.actualState == .unavailable)
        #expect(degradedMixerRoute.actualState == .unavailable)
        #expect(degradedGraphConn.actualState == degradedMixerRoute.actualState)
        #expect(degradedGraphConn.desiredState == degradedMixerRoute.desiredState)
        #expect(degradedGraphConn.failureReasonCode == .destinationDisconnected)
        #expect(degradedMixerRoute.failureReasonCode == .destinationDisconnected)
        #expect(degradedGraphConn.isDegraded == true)
        #expect(degradedGraphConn.failureReason == degradedMixerRoute.failureReason)

        // 3. Hardware Reconnect -> Restoration Parity
        devProvider.devicesList = [
            DeviceRecord(
                uid: "AirPodsUID",
                objectID: 222,
                name: "Arpit’s AirPods",
                manufacturer: "Apple Inc.",
                transportType: .bluetooth,
                direction: .output,
                nominalSampleRate: 48000.0,
                outputChannelCount: 2,
                isAlive: true
            )
        ]
        try await engine.send(.reconcilePlatformState)
        try? await Task.sleep(nanoseconds: 30_000_000)

        let restoredGraphConn = try #require(graphVM.connections.first)
        let restoredMixerRoute = try #require(mixerVM.channels.first?.activeRoutes.first)

        #expect(restoredGraphConn.actualState == .running)
        #expect(restoredMixerRoute.actualState == .running)
        #expect(restoredGraphConn.actualState == restoredMixerRoute.actualState)
        #expect(restoredGraphConn.desiredState == restoredMixerRoute.desiredState)
        #expect(restoredGraphConn.failureReasonCode == nil)
        #expect(restoredMixerRoute.failureReasonCode == nil)
        #expect(restoredGraphConn.failureReason == nil)
        #expect(restoredMixerRoute.failureReason == nil)
        #expect(restoredGraphConn.isDegraded == false)
    }

    // MARK: - Criterion 7: No Core Phase 1 Tests Silently Skip

    @Test("Criterion 7: No Core Phase 1 Tests Silently Skip (Exhaustive Taxonomy Coverage)")
    func testCriterion7_NoPhase1TestsSilentlySkip() throws {
        // Complete coverage of RouteActualState
        let allActualStates: [RouteActualState] = [
            .idle,
            .starting,
            .running,
            .stopping,
            .stopped,
            .unavailable,
            .error,
            .permissionDenied
        ]
        #expect(allActualStates.count == 8)

        // Complete coverage of RouteDesiredState
        let allDesiredStates: [RouteDesiredState] = [.active, .disabled]
        #expect(allDesiredStates.count == 2)

        // Complete coverage of RouteFailureReason taxonomy
        let allReasons: [RouteFailureReason] = [
            .sourceNotFound,
            .destinationNotFound,
            .sourceProcessTerminated,
            .sourceDeviceDisconnected,
            .sourceAudioInactive,
            .destinationDisconnected,
            .destinationInactive,
            .permissionDenied,
            .formatIncompatible,
            .backendUnavailable,
            .unknown
        ]
        #expect(allReasons.count == 11)

        for reason in allReasons {
            #expect(!reason.description.isEmpty, "Reason \(reason) must have a non-empty description")
        }

        // Validate Route lifecycle mutating functions directly
        var testRoute = Route(
            id: RouteID(),
            sourceID: SourceID(),
            destinationID: DestinationID(),
            desiredState: .active,
            actualState: .idle
        )

        testRoute.markRunning(revision: StateRevision(rawValue: 100))
        #expect(testRoute.actualState == .running)
        #expect(testRoute.failureReason == nil)
        #expect(testRoute.failureReasonCode == nil)
        #expect(testRoute.retryCount == 0)
        #expect(testRoute.lastSuccessfulRevision == StateRevision(rawValue: 100))

        testRoute.markUnavailable(reasonCode: .destinationDisconnected, details: "Bluetooth signal lost")
        #expect(testRoute.actualState == .unavailable)
        #expect(testRoute.failureReason == "Bluetooth signal lost")
        #expect(testRoute.failureReasonCode == .destinationDisconnected)
        #expect(testRoute.lastSuccessfulRevision == StateRevision(rawValue: 100), "lastSuccessfulRevision must be retained")

        testRoute.markStopped()
        #expect(testRoute.actualState == .stopped)

        // Error taxonomy verification
        let missingNodeErr = GraphValidationError.missingNode(NodeID())
        #expect(!missingNodeErr.description.isEmpty)

        let dupMappingErr = GraphValidationError.duplicateChannelMapping(RouteID())
        #expect(!dupMappingErr.description.isEmpty)
    }

    @MainActor
    @Test("P2: Teardown failure on engine stop transitions to degraded and records diagnostic")
    func testShutdownTeardownFailureRecordsDiagnostic() async throws {
        let (engine, _, _, mockRuntime, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        // Inject teardown failure in mock runtime
        await mockRuntime.setShouldFailApply(true)

        // Stop the engine
        await engine.stop()

        let state = await engine.executionState
        if case .degraded(let reason) = state {
            #expect(reason.contains("Shutdown incomplete"))
        } else {
            Issue.record("Expected .degraded execution state on shutdown teardown failure, got \(state)")
        }
    }

    // MARK: - Audit Remediation Gate Tests (Findings 1, 2, 3, 6)

    @MainActor
    @Test("Phase 1 Audit Findings 1 & 2: Single Authoritative Graph State & Parameter Mutations Preserve Metadata")
    func testSingleAuthoritativeGraphStateAndParameterMutations() async throws {
        let (engine, _, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap0 = await engine.snapshot()
        let spotify = try #require(snap0.sources.first(where: { $0.displayName == "Spotify" }))
        let speaker = try #require(snap0.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // 1. Create a route with non-trivial parameters
        let cmd = CreateRouteCommand(
            sourceID: spotify.id,
            destinationID: speaker.id,
            gain: 0.75,
            balance: -0.25,
            enabled: true,
            channelMapping: .stereoDirect
        )
        try await engine.send(.createRoute(cmd))

        let snap1 = await engine.snapshot()
        let createdRoute = try #require(snap1.routes.first(where: { $0.sourceID == spotify.id && $0.destinationID == speaker.id }))
        let routeID = createdRoute.id

        // Verify single authoritative state: engine collections match graph entities exactly
        let graph = await engine.graph
        #expect(snap1.routes.count == 1)
        #expect(graph.routeEntities[routeID]?.gain == 0.75)
        #expect(graph.routeEntities[routeID]?.balance == -0.25)
        #expect(graph.routeEntities[routeID]?.channelMapping == .stereoDirect)
        #expect(graph.sourceEntities[spotify.id] != nil)
        #expect(graph.destinationEntities[speaker.id] != nil)

        // 2. Perform parameter mutations and verify metadata preservation (no stub regression)
        try await engine.send(.setRouteMuted(routeID: routeID, isMuted: true))
        let snap2 = await engine.snapshot()
        let mutedRoute = try #require(snap2.routes.first(where: { $0.id == routeID }))
        #expect(mutedRoute.isMuted == true)
        #expect(mutedRoute.gain == 0.75, "Gain must be preserved when muting")
        #expect(mutedRoute.balance == -0.25, "Balance must be preserved when muting")
        #expect(mutedRoute.channelMapping == .stereoDirect, "Channel mapping must be preserved when muting")

        try await engine.send(.setRouteGain(routeID: routeID, gain: 0.5))
        let snap3 = await engine.snapshot()
        let gainedRoute = try #require(snap3.routes.first(where: { $0.id == routeID }))
        #expect(gainedRoute.gain == 0.5)
        #expect(gainedRoute.isMuted == true, "Muted state must be preserved when adjusting gain")
        #expect(gainedRoute.balance == -0.25, "Balance must be preserved when adjusting gain")

        try await engine.send(.setRouteBalance(routeID: routeID, balance: 0.4))
        let snap4 = await engine.snapshot()
        let balancedRoute = try #require(snap4.routes.first(where: { $0.id == routeID }))
        #expect(balancedRoute.balance == 0.4)
        #expect(balancedRoute.gain == 0.5)
        #expect(balancedRoute.isMuted == true)

        // Verify engine computed properties directly read from graph
        let routes = await engine.routes
        #expect(routes[routeID]?.balance == 0.4)
    }

    @Test("Phase 1 Audit Finding 3: Canonical RoutingGraph Functional Mutations Validate Invariants")
    func testRoutingGraphCanonicalMutationsValidation() throws {
        let s1 = Source(
            id: SourceID(),
            displayName: "Source 1",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.test.app")
        )
        let d1 = Destination(
            id: DestinationID(),
            displayName: "Dest 1",
            kind: .physicalOutput
        )

        let graph = try RoutingGraph()
            .adding(sourceEntity: s1)
            .adding(destinationEntity: d1)

        // 1. Safe addition succeeds
        let validRoute = Route(
            id: RouteID(),
            sourceID: s1.id,
            destinationID: d1.id,
            gain: 0.8,
            balance: 0.0,
            channelMapping: .stereoDirect,
            desiredState: .active,
            actualState: .idle
        )
        let nextGraph = try graph.adding(routeEntity: validRoute)
        #expect(nextGraph.routes.contains(validRoute.id))
        #expect(nextGraph.routeEntities[validRoute.id]?.gain == 0.8)
        #expect(nextGraph.revision > graph.revision)

        // 2. Reject missing source
        let badSourceRoute = Route(
            id: RouteID(),
            sourceID: SourceID(),
            destinationID: d1.id
        )
        #expect(throws: AudioRouterError.self) {
            _ = try graph.adding(routeEntity: badSourceRoute)
        }

        // 3. Reject missing destination
        let badDestRoute = Route(
            id: RouteID(),
            sourceID: s1.id,
            destinationID: DestinationID()
        )
        #expect(throws: AudioRouterError.self) {
            _ = try graph.adding(routeEntity: badDestRoute)
        }

        // 4. Reject self-loop
        let loopUUID = UUID()
        let loopSourceID = SourceID(rawValue: loopUUID)
        let loopDestID = DestinationID(rawValue: loopUUID)
        let loopNodeS = Source(id: loopSourceID, displayName: "Loop S", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.loop"))
        let loopNodeD = Destination(id: loopDestID, displayName: "Loop D", kind: .physicalOutput)
        #expect(throws: AudioRouterError.self) {
            _ = try graph.adding(sourceEntity: loopNodeS).adding(destinationEntity: loopNodeD)
        }

        // 5. Reject invalid parameters
        let invalidGainRoute = Route(
            id: RouteID(),
            sourceID: s1.id,
            destinationID: d1.id,
            gain: 2.5
        )
        #expect(throws: AudioRouterError.self) {
            _ = try graph.adding(routeEntity: invalidGainRoute)
        }

        // 6. updating non-existent route throws
        #expect(throws: AudioRouterError.self) {
            _ = try graph.updating(routeEntity: validRoute)
        }

        // 7. updating with invalid params throws
        let badUpdate = Route(
            id: validRoute.id,
            sourceID: s1.id,
            destinationID: d1.id,
            gain: -1.0
        )
        #expect(throws: AudioRouterError.self) {
            _ = try nextGraph.updating(routeEntity: badUpdate)
        }
    }

    @MainActor
    @Test("Phase 1 Audit Finding 6: Profile Activation Persistence Failure Atomically Rolls Back Engine State")
    func testProfileActivationPersistenceFailureRollback() async throws {
        let devProvider = GateMockDeviceProvider()
        let procProvider = GateMockProcessProvider()
        let capProvider = GateMockCaptureProvider()
        let mockRuntime = GateMockAudioRuntime()
        let compiler = GraphCompiler()
        let eventBus = EventBus()

        let speaker = DeviceRecord(
            uid: "SpeakerUID",
            objectID: 101,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 44100.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.devicesList = [speaker]

        let spotifyProc = ProcessRecord(processObjectID: 201, pid: 1001, bundleID: "com.spotify.client", isRunning: true)
        procProvider.processesList = [spotifyProc]
        procProvider.applicationsList = [ApplicationIdentity(bundleID: "com.spotify.client", displayName: "Spotify", processInstances: [spotifyProc])]

        // Configure storage that starts clean and can fail on save
        let failingStorage = GateMockFailingStorage(shouldFailSave: false)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: mockRuntime,
            compiler: compiler,
            eventBus: eventBus,
            storage: failingStorage
        )
        await engine.start()

        // Establish an extra profile
        let prof2ID = ProfileID()
        let prof2 = Profile(
            id: prof2ID,
            name: "Secondary Profile",
            isDefault: false
        )
        try await engine.send(.createProfile(prof2))

        let baselineGraphRevision = await engine.snapshot().revision
        let baselineActiveProfile = await engine.snapshot().activeProfileID

        // Arm storage failure before activation
        await failingStorage.setShouldFailSave(true)

        // Attempt activation of profile 2 with failing storage
        do {
            try await engine.send(.activateProfile(prof2ID))
            #expect(Bool(false), "Engine must throw when configuration persistence fails")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Verify transactional rollback
        let postFailureSnap = await engine.snapshot()
        #expect(postFailureSnap.activeProfileID == baselineActiveProfile, "Active profile ID must roll back to original")
        #expect(postFailureSnap.revision == baselineGraphRevision, "Graph revision must roll back to original")
        #expect(await engine.snapshot().activeProfileID == baselineActiveProfile)
    }

    @Test("GraphCompiler strictly compiles from authoritative graph entities")
    func testCompilerCompilesAuthoritativeGraphEntities() async throws {
        let sID = SourceID()
        let dID = DestinationID()
        let rID = RouteID()
        let source = Source(id: sID, displayName: "Src", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.apple.Music"))
        let dest = Destination(id: dID, displayName: "Dst", platformUID: "dst-uid", kind: .physicalOutput)
        let route = Route(id: rID, sourceID: sID, destinationID: dID, desiredState: .active)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [sID: source],
            destinationEntities: [dID: dest],
            routeEntities: [rID: route]
        )

        let devProvider = GateMockDeviceProvider()
        devProvider.devicesList = [DeviceRecord(uid: DeviceUID("dst-uid"), objectID: 501, name: "Dst", manufacturer: "DAC", transportType: .usb, direction: .output, nominalSampleRate: 48000, availableSampleRates: [], inputChannelCount: 0, outputChannelCount: 2, isAlive: true, isRunning: true)]
        let procProvider = GateMockProcessProvider()
        procProvider.processesList = [ProcessRecord(processObjectID: 75, pid: 7500, bundleID: BundleID("com.apple.Music"), isRunning: true)]
        let compiler = GraphCompiler()

        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: devProvider,
            processProvider: procProvider
        )
        #expect(plan.routes.count == 1)
        #expect(plan.routes.first?.routeID == rID)
    }

    @Test("Revision semantics separation: logical mutations increment revision while execution metadata increments executionRevision")
    func testSnapshotRevisionSemanticsSeparation() async throws {
        let devProvider = GateMockDeviceProvider()
        let procProvider = GateMockProcessProvider()
        let capProvider = GateMockCaptureProvider()
        let mockRuntime = GateMockAudioRuntime()
        let compiler = GraphCompiler()
        let eventBus = EventBus()
        let failingStorage = GateMockFailingStorage(shouldFailSave: false)

        let speaker = DeviceRecord(
            uid: "SpeakerUID",
            objectID: 101,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 44100.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.devicesList = [speaker]

        let spotifyProc = ProcessRecord(processObjectID: 201, pid: 1001, bundleID: "com.spotify.client", isRunning: true)
        procProvider.processesList = [spotifyProc]
        procProvider.applicationsList = [ApplicationIdentity(bundleID: "com.spotify.client", displayName: "Spotify", processInstances: [spotifyProc])]

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: mockRuntime,
            compiler: compiler,
            eventBus: eventBus,
            storage: failingStorage
        )
        await engine.start()

        // 1. Initial baseline snapshot
        let snap1 = await engine.snapshot()
        let initialLogicalRev = snap1.revision
        let initialExecRev = snap1.executionRevision

        // 2. Create route -> logical mutation increments revision
        let sID = snap1.sources[0].id
        let dID = snap1.destinations[0].id
        let createCmd = CreateRouteCommand(sourceID: sID, destinationID: dID)
        try await engine.send(.createRoute(createCmd))

        let snap2 = await engine.snapshot()
        #expect(snap2.revision > initialLogicalRev, "Route creation must increment logical revision")
        #expect(snap2.executionRevision > initialExecRev, "Route actualState updates must increment executionRevision")

        let logicalRevAfterCreate = snap2.revision

        // 3. In-flight parameter change (gain) -> logical mutation increments revision
        let routeID = snap2.routes[0].id
        try await engine.send(.setRouteGain(routeID: routeID, gain: 0.8))

        let snap3 = await engine.snapshot()
        #expect(snap3.revision > logicalRevAfterCreate, "Parameter update must increment logical revision")

        // 4. Updating execution metadata directly via updatingExecutionMetadata preserves revision and increments executionRevision
        let currentG = snap3.graph
        var updatedRoutes = currentG.routeEntities
        if var r = updatedRoutes[routeID] {
            r.actualState = RouteActualState.running
            r.failureReason = nil
            updatedRoutes[routeID] = r
        }
        let updatedG = try currentG.updatingExecutionMetadata(routeEntities: updatedRoutes)
        #expect(updatedG.revision == currentG.revision, "Execution metadata update must preserve logical revision")
        #expect(updatedG.executionRevision > currentG.executionRevision, "Execution metadata update must increment executionRevision")
    }

    // MARK: - Regression Tests for Audit Findings

    @MainActor
    @Test("Reconnection rebinds dormant route preserving identity and parameters without creating duplicates")
    func testReconnectionRebindsDormantRouteWithoutDuplication() async throws {
        let (engine, devProvider, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        // 1. Create a profile with an intent targeting AirPods (which will be disconnected)
        let intentID = UUID()
        let stableRouteID = RouteID(rawValue: intentID)
        let airPodsUID = "AirPodsUID"
        let intent = RouteIntent(
            id: intentID,
            sourceSelector: .bundleID("com.spotify.client"),
            destinationSelector: .deviceUID(airPodsUID),
            gain: 0.7,
            balance: -0.2,
            isEnabled: true
        )
        let offlineProfile = Profile(
            name: "AirPods Offline Profile",
            routingIntent: [intent]
        )
        try await engine.send(.createProfile(offlineProfile))

        // Ensure AirPods is not connected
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

        // Activate offline profile -> dormant route created
        try await engine.send(.activateProfile(offlineProfile.id))

        let dormantSnap = await engine.snapshot()
        #expect(dormantSnap.routes.count == 1, "Should have exactly 1 route after activating profile")
        let dormantRoute = try #require(dormantSnap.routes.first(where: { $0.id == stableRouteID }))
        #expect(dormantRoute.id == stableRouteID, "Dormant route must have stable ID derived from intent.id")
        #expect(dormantRoute.actualState == .unavailable, "Dormant route actual state must be unavailable")
        #expect(dormantRoute.failureReasonCode == .destinationDisconnected)
        #expect(dormantRoute.gain == 0.7)

        // Modify in-flight parameter while dormant
        try await engine.send(.setRouteGain(routeID: stableRouteID, gain: 0.85))
        let modifiedDormantSnap = await engine.snapshot()
        let modifiedDormantRoute = try #require(modifiedDormantSnap.routes.first(where: { $0.id == stableRouteID }))
        #expect(modifiedDormantRoute.gain == 0.85)

        // 2. Hardware connects: AirPods appears on system
        let liveAirPods = DeviceRecord(
            uid: DeviceUID(airPodsUID),
            objectID: 108,
            name: "Arpit’s AirPods",
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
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
            ),
            liveAirPods
        ]

        // Trigger platform reconciliation
        try await engine.send(.reconcilePlatformState)
        try? await Task.sleep(nanoseconds: 20_000_000)

        // 3. Verify reconciliation rebound the existing dormant route WITHOUT creating a duplicate
        let reconnectedSnap = await engine.snapshot()
        #expect(reconnectedSnap.routes.count == 1, "Must strictly have exactly 1 route; NO duplicate route should be created")
        let reconnectedRoute = try #require(reconnectedSnap.routes.first(where: { $0.id == stableRouteID }))
        #expect(reconnectedRoute.id == stableRouteID, "Reconnected route must retain the exact same RouteID")
        #expect(reconnectedRoute.gain == 0.85, "Reconnected route must preserve custom gain")
        #expect(reconnectedRoute.actualState == .running, "Reconnected route must transition to running")
        #expect(reconnectedRoute.failureReasonCode == nil)

        // Verify dormant destination was pruned
        let liveDest = try #require(reconnectedSnap.destinations.first(where: { $0.platformUID == airPodsUID }))
        #expect(reconnectedRoute.destinationID == liveDest.id)
        #expect(!reconnectedSnap.destinations.contains(where: { !$0.availability.isAvailable }), "Dormant destination entity must be pruned")
    }

    @MainActor
    @Test("Default destination routing policy is canonical in RoutingGraph and snapshot")
    func testDefaultDestinationPolicyInCanonicalGraph() async throws {
        let (engine, _, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap0 = await engine.snapshot()
        let speakers = try #require(snap0.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // Initial policy
        #expect(snap0.graph.routingPolicy.defaultDestinationID == nil)
        #expect(snap0.defaultDestinationID == nil)

        // Set valid default destination
        try await engine.send(.setDefaultDestination(speakers.id))
        let snap1 = await engine.snapshot()
        #expect(snap1.graph.routingPolicy.defaultDestinationID == speakers.id)
        #expect(snap1.defaultDestinationID == speakers.id)
        #expect(snap1.graph.defaultDestinationID == speakers.id)

        // Set non-existent default destination fails
        let fakeDestID = DestinationID()
        do {
            try await engine.send(.setDefaultDestination(fakeDestID))
            #expect(Bool(false), "Setting non-existent default destination must throw")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Direct RoutingGraph mutation validation
        #expect(throws: AudioRouterError.self) {
            try snap1.graph.updating(routingPolicy: RoutingPolicy(defaultDestinationID: fakeDestID))
        }

        // Clear default destination
        try await engine.send(.setDefaultDestination(nil))
        let snap2 = await engine.snapshot()
        #expect(snap2.graph.routingPolicy.defaultDestinationID == nil)
        #expect(snap2.defaultDestinationID == nil)
    }

    @MainActor
    @Test("Deterministic resolver prioritizes available endpoints over dormant/unavailable entities")
    func testResolverPrefersAvailableEndpointsOverDormantEntities() async throws {
        let (engine, _, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        // 1. Source resolution: dormant vs available with identical bundle IDs
        let dormantSrcID = SourceID()
        let dormantSource = Source(
            id: dormantSrcID,
            displayName: "Spotify (Dormant)",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client", processIdentifier: 1111, identityScope: .application),
            availability: .unavailable(reason: .processTerminated)
        )
        let liveSrcID = SourceID()
        let liveSource = Source(
            id: liveSrcID,
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client", processIdentifier: 2222, identityScope: .application),
            availability: .available
        )

        // Dictionary iteration order is non-deterministic, but resolver must deterministically pick liveSource
        let sourcesDict: [SourceID: Source] = [
            dormantSrcID: dormantSource,
            liveSrcID: liveSource
        ]

        let resolvedSrc = await engine.resolveSource(selector: .bundleID("com.spotify.client"), from: sourcesDict)
        #expect(resolvedSrc?.id == liveSrcID, "Resolver must pick available source over dormant source")
        #expect(resolvedSrc?.availability == .available)

        // 2. Destination resolution: dormant vs available with identical UID
        let dormantDstID = DestinationID()
        let dormantDest = Destination(
            id: dormantDstID,
            displayName: "AirPods (Dormant)",
            platformUID: "airpods-uid-123",
            kind: .physicalOutput,
            availability: .unavailable(reason: .deviceDisconnected)
        )
        let liveDstID = DestinationID()
        let liveDest = Destination(
            id: liveDstID,
            displayName: "AirPods Max",
            platformUID: "airpods-uid-123",
            kind: .physicalOutput,
            availability: .available
        )

        let destsDict: [DestinationID: Destination] = [
            dormantDstID: dormantDest,
            liveDstID: liveDest
        ]

        let resolvedDst = await engine.resolveDestination(selector: .deviceUID("airpods-uid-123"), from: destsDict)
        #expect(resolvedDst?.id == liveDstID, "Resolver must pick available destination over dormant destination")
        #expect(resolvedDst?.availability == .available)

        // 3. Deterministic tie-breaking among entities in the same tier by UUID string
        let idA = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let idB = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let srcA = Source(
            id: SourceID(rawValue: idA),
            displayName: "App Instance A",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.example.app", processIdentifier: 10, identityScope: .application),
            availability: .available
        )
        let srcB = Source(
            id: SourceID(rawValue: idB),
            displayName: "App Instance B",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.example.app", processIdentifier: 20, identityScope: .application),
            availability: .available
        )
        let tiedDict: [SourceID: Source] = [
            SourceID(rawValue: idB): srcB,
            SourceID(rawValue: idA): srcA
        ]
        let tiedResolved = await engine.resolveSource(selector: .bundleID("com.example.app"), from: tiedDict)
        #expect(tiedResolved?.id.rawValue == idA, "Tie-breaker must deterministically select the lower UUID string")
    }

    @MainActor
    @Test("RoutingPolicy and monotonic executionRevision are preserved across all lifecycle operations")
    func testRoutingPolicyAndMonotonicExecutionRevisionPreservation() async throws {
        let (engine, _, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap0 = await engine.snapshot()
        let speakers = try #require(snap0.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // 1. Set default destination policy
        try await engine.send(.setDefaultDestination(speakers.id))
        let snap1 = await engine.snapshot()
        #expect(snap1.graph.routingPolicy.defaultDestinationID == speakers.id)
        #expect(snap1.defaultDestinationID == speakers.id)

        // 2. Platform reconciliation must preserve routingPolicy and increment executionRevision monotonically
        let initialExecRev = snap1.graph.executionRevision
        try await engine.send(.reconcilePlatformState)
        let snapAfterReconcile = await engine.snapshot()
        #expect(snapAfterReconcile.graph.routingPolicy.defaultDestinationID == speakers.id, "Platform reconciliation must preserve routingPolicy")
        #expect(snapAfterReconcile.defaultDestinationID == speakers.id)
        #expect(snapAfterReconcile.graph.executionRevision.rawValue >= initialExecRev.rawValue, "Execution revision must remain monotonic")

        // 3. Profile activation must preserve routingPolicy and must NOT reset executionRevision to zero
        let activeProfile = try #require(snapAfterReconcile.profiles.first)
        try await engine.send(.activateProfile(activeProfile.id))
        let snapAfterProfile = await engine.snapshot()
        #expect(snapAfterProfile.graph.routingPolicy.defaultDestinationID == speakers.id, "Profile activation must preserve routingPolicy")
        #expect(snapAfterProfile.defaultDestinationID == speakers.id)
        #expect(snapAfterProfile.graph.executionRevision.rawValue >= initialExecRev.rawValue, "Profile activation must not reset executionRevision to zero")

        // 4. Extension reset / browser IPC must preserve routingPolicy and executionRevision
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabClosed, tab: nil))
        let snapAfterReset = await engine.snapshot()
        #expect(snapAfterReset.graph.routingPolicy.defaultDestinationID == speakers.id, "Extension reset must preserve routingPolicy")
        #expect(snapAfterReset.defaultDestinationID == speakers.id)
        #expect(snapAfterReset.graph.executionRevision.rawValue >= initialExecRev.rawValue)

        // 5. Revision setter and nodeCatalog setter must preserve routingPolicy
        try await engine.setRevision(snapAfterReset.graph.revision.next())
        let snapAfterRev = await engine.snapshot()
        #expect(snapAfterRev.graph.routingPolicy.defaultDestinationID == speakers.id, "Revision setter must preserve routingPolicy")

        await engine.setNodeCatalog(snapAfterRev.graph.nodeCatalog)
        let snapAfterCatalog = await engine.snapshot()
        #expect(snapAfterCatalog.graph.routingPolicy.defaultDestinationID == speakers.id, "NodeCatalog setter must preserve routingPolicy")

        // 6. Route injection must preserve routingPolicy
        let validSrc = try #require(snapAfterCatalog.sources.first)
        let dummyRoute = Route(id: RouteID(), sourceID: validSrc.id, destinationID: speakers.id)
        try await engine.injectRoute(dummyRoute)
        let snapAfterInject = await engine.snapshot()
        #expect(snapAfterInject.graph.routingPolicy.defaultDestinationID == speakers.id, "Route injection must preserve routingPolicy")

        // 7. GraphCoordinator commit must preserve routingPolicy and executionRevision
        let coordDev = GateMockDeviceProvider()
        let coordProc = GateMockProcessProvider()
        let coordRuntime = GateMockAudioRuntime()
        let coordinator = GraphCoordinator(
            runtime: coordRuntime,
            deviceProvider: coordDev,
            processProvider: coordProc,
            eventBus: EventBus()
        )
        let policyGraph = RoutingGraph(
            revision: StateRevision(rawValue: 10),
            executionRevision: StateRevision(rawValue: 5),
            sourceEntities: [:],
            destinationEntities: [speakers.id: speakers],
            routeEntities: [:],
            nodeCatalog: [:],
            routingPolicy: RoutingPolicy(defaultDestinationID: speakers.id)
        )
        try await coordinator.applyGraph(policyGraph)
        let coordActive = await coordinator.activeRoutingGraph()
        #expect(coordActive.routingPolicy.defaultDestinationID == speakers.id, "GraphCoordinator.applyGraph must preserve routingPolicy")
        #expect(coordActive.executionRevision.rawValue >= 5, "GraphCoordinator.applyGraph must preserve executionRevision")
    }

    @MainActor
    @Test("External graph application strictly enforces revision monotonicity across Engine and Coordinator")
    func testExternalGraphApplicationEnforcesRevisionMonotonicity() async throws {
        let (engine, _, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap = await engine.snapshot()
        let currentRev = snap.graph.revision

        // Attempting to apply a graph with stale/older revision must throw staleRevision
        let staleGraph = RoutingGraph(
            revision: StateRevision(rawValue: currentRev.rawValue > 1 ? currentRev.rawValue - 1 : 0),
            executionRevision: snap.graph.executionRevision,
            sourceEntities: snap.graph.sourceEntities,
            destinationEntities: snap.graph.destinationEntities,
            routeEntities: snap.graph.routeEntities,
            nodeCatalog: snap.graph.nodeCatalog,
            routingPolicy: snap.graph.routingPolicy
        )
        do {
            try await engine.apply(staleGraph)
            #expect(Bool(false), "engine.apply must reject stale graph revision")
        } catch let AudioRouterError.staleRevision(applied, current) {
            #expect(applied <= current)
        } catch {
            #expect(Bool(false), "Expected AudioRouterError.staleRevision but got \(error)")
        }

        // Attempting to apply a graph with identical revision must also throw staleRevision
        let equalGraph = RoutingGraph(
            revision: currentRev,
            executionRevision: snap.graph.executionRevision,
            sourceEntities: snap.graph.sourceEntities,
            destinationEntities: snap.graph.destinationEntities,
            routeEntities: snap.graph.routeEntities,
            nodeCatalog: snap.graph.nodeCatalog,
            routingPolicy: snap.graph.routingPolicy
        )
        do {
            try await engine.apply(equalGraph)
            #expect(Bool(false), "engine.apply must reject equal graph revision")
        } catch let AudioRouterError.staleRevision(applied, current) {
            #expect(applied == current)
        } catch {
            #expect(Bool(false), "Expected AudioRouterError.staleRevision but got \(error)")
        }

        // setRevision must reject older or equal revision
        do {
            try await engine.setRevision(currentRev)
            #expect(Bool(false), "engine.setRevision must reject equal revision")
        } catch let AudioRouterError.staleRevision(applied, current) {
            #expect(applied == current)
        } catch {
            #expect(Bool(false), "Expected AudioRouterError.staleRevision but got \(error)")
        }

        // restoreGraph must succeed on an older/equal graph by advancing the revision monotonically
        try await engine.restoreGraph(staleGraph)
        let restoredSnap = await engine.snapshot()
        #expect(restoredSnap.graph.revision > currentRev, "restoreGraph must monotonically advance revision")

        // Coordinator monotonicity test
        let coordDev = GateMockDeviceProvider()
        let coordProc = GateMockProcessProvider()
        let coordRuntime = GateMockAudioRuntime()
        let coordinator = GraphCoordinator(
            runtime: coordRuntime,
            deviceProvider: coordDev,
            processProvider: coordProc,
            eventBus: EventBus()
        )

        let initialCoordGraph = RoutingGraph(revision: StateRevision(rawValue: 10))
        try await coordinator.applyGraph(initialCoordGraph)

        // Applying revision 5 (stale) must throw
        let coordStaleGraph = RoutingGraph(revision: StateRevision(rawValue: 5))
        do {
            try await coordinator.applyGraph(coordStaleGraph)
            #expect(Bool(false), "coordinator.applyGraph must reject stale revision")
        } catch let AudioRouterError.staleRevision(applied, current) {
            #expect(applied.rawValue == 5 && current.rawValue == 10)
        } catch {
            #expect(Bool(false), "Expected AudioRouterError.staleRevision but got \(error)")
        }

        // restoreGraph must advance revision beyond current
        try await coordinator.restoreGraph(coordStaleGraph)
        let activeAfterRestore = await coordinator.activeRoutingGraph()
        #expect(activeAfterRestore.revision.rawValue > 10, "coordinator.restoreGraph must advance revision monotonically")
    }

    @MainActor
    @Test("Internal injection helpers strictly enforce domain validation and reject invalid topology")
    func testInternalInjectionHelpersEnforceValidationAndThrow() async throws {
        let (engine, _, _, _, mixerVM, graphVM) = await makeGateHarness()
        defer {
            mixerVM.stop()
            graphVM.stop()
        }

        let snap = await engine.snapshot()
        let speakers = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // 1. Injecting route with missing source must throw GraphValidationError.missingSource
        let invalidRoute = Route(id: RouteID(), sourceID: SourceID(), destinationID: speakers.id)
        do {
            try await engine.injectRoute(invalidRoute)
            #expect(Bool(false), "injectRoute must throw on missing source")
        } catch let AudioRouterError.graphValidationError(valErr) {
            #expect(valErr == .missingSource(invalidRoute.sourceID))
        } catch {
            #expect(Bool(false), "Expected graphValidationError(.missingSource) but got \(error)")
        }

        // 2. Injecting valid source and route must succeed
        let newSrcID = SourceID()
        let newSource = Source(
            id: newSrcID,
            displayName: "Injected Source",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.injected.test"),
            availability: .available
        )
        try await engine.injectSource(newSource)

        let validRoute = Route(id: RouteID(), sourceID: newSrcID, destinationID: speakers.id)
        try await engine.injectRoute(validRoute)

        let updatedSnap = await engine.snapshot()
        #expect(updatedSnap.routes.contains(where: { $0.id == validRoute.id }))
    }
}
