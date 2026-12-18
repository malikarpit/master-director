import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
import AudioRouterDiagnostics
@testable import AudioRouterAudio

@Suite("Phase 3 Shared Native Execution Acceptance Gate Tests")
struct Phase3AcceptanceGateTests {

    private func makeTestDevice(
        uid: String = "TestSpeakerUID",
        name: String = "Test Speaker",
        channels: Int = 2,
        sampleRate: Double = 48000.0
    ) -> DeviceRecord {
        DeviceRecord(
            uid: DeviceUID(uid),
            objectID: 1001,
            name: name,
            manufacturer: "AudioRouter Audio",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: sampleRate,
            outputChannelCount: channels,
            isAlive: true
        )
    }

    private func makeTestCoordinator(
        tapAllocations: ManagedCounter = ManagedCounter(),
        aggregateAllocations: ManagedCounter = ManagedCounter()
    ) async -> (SharedNativeExecutionCoordinator, ProcessTapManager, AggregateDeviceManager, EventBus) {
        let eventBus = EventBus()
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()

        await tapManager.setTapHooks(
            creator: { procID, name, mute in
                let count = tapAllocations.increment()
                return TapHandle(
                    tapObjectID: PlatformObjectHandle(10000 + count),
                    tapUID: "simulated-tap-\(procID.rawValue)-\(count)"
                )
            },
            destroyer: { _ in
                tapAllocations.decrement()
            }
        )

        await aggregateManager.setAggregateHooks(
            creator: { tapUIDs, outUID, name in
                let count = aggregateAllocations.increment()
                return AggregateHandle(
                    objectID: AudioObjectID(20000 + count),
                    tapUIDs: tapUIDs,
                    outputUID: outUID
                )
            },
            destroyer: { _ in
                aggregateAllocations.decrement()
            }
        )

        let coordinator = SharedNativeExecutionCoordinator(
            tapManager: tapManager,
            aggregateManager: aggregateManager,
            eventBus: eventBus,
            ioProcStarter: { _ in return destinationOutputIOProcCallback },
            ioProcStopper: { _, _ in }
        )

        return (coordinator, tapManager, aggregateManager, eventBus)
    }

    // MARK: - Exit Criterion 1: 1→N Fan-out Single Tap Sharing

    @Test("Criterion 1: 1→N Fan-out shares a single process tap with independent parameters")
    func testCriterion1_FanOutSharesSingleTap() async throws {
        let tapCounter = ManagedCounter()
        let aggCounter = ManagedCounter()
        let (coordinator, tapManager, _, _) = await makeTestCoordinator(
            tapAllocations: tapCounter,
            aggregateAllocations: aggCounter
        )

        let procID = PlatformObjectHandle(501)
        let source = Source(
            id: SourceID(),
            displayName: "Shared Source App",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.apple.Music", identityScope: .application)
        )
        let speaker = makeTestDevice(uid: "SpeakerUID", name: "Internal Speaker")
        let headphones = makeTestDevice(uid: "HeadphonesUID", name: "External Headphones")

        let dstSpeaker = Destination(id: DestinationID(), displayName: speaker.name, platformUID: speaker.uid.rawValue)
        let dstHeadphones = Destination(id: DestinationID(), displayName: headphones.name, platformUID: headphones.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(speaker)
        devProvider.attachDevice(headphones)

        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.apple.Music", displayName: "Shared Source App", pid: 1001, objectID: procID)

        let route1 = Route(
            sourceID: source.id,
            destinationID: dstSpeaker.id,
            gain: 0.8,
            balance: -0.5
        )
        let route2 = Route(
            sourceID: source.id,
            destinationID: dstHeadphones.id,
            gain: 1.0,
            balance: 0.0
        )

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [source.id: source],
            destinationEntities: [dstSpeaker.id: dstSpeaker, dstHeadphones.id: dstHeadphones],
            routeEntities: [route1.id: route1, route2.id: route2]
        )

        let compiler = GraphCompiler()
        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: devProvider,
            processProvider: procProvider
        )

        // 1. Verify Compiler grouped into exactly 1 SharedSourceExecution
        #expect(plan.sharedSources.count == 1)
        #expect(plan.sharedSources.first?.processObjectID == procID)
        #expect(plan.sharedDestinations.count == 2)
        #expect(plan.routeBindings.count == 2)

        // 2. Apply plan in coordinator
        try await coordinator.apply(plan: plan)

        // 3. Assert exactly ONE SourceCaptureSession was created for process 501
        #expect(await coordinator.activeSourceSessionCount == 1)
        #expect(await coordinator.activeDestinationSessionCount == 2)
        #expect(await coordinator.activeRouteCount == 2)
        #expect(await tapManager.consumerCount(for: procID) == 2)
        #expect(tapCounter.value == 1, "Only one physical process tap should be allocated in HAL")

        // 4. Assert independent parameter control
        let exec1 = await coordinator.executor(for: route1.id)
        let exec2 = await coordinator.executor(for: route2.id)
        #expect(exec1 != nil)
        #expect(exec2 != nil)
        #expect(exec1?.atomicParameters.current().gain == 0.8)
        #expect(exec2?.atomicParameters.current().gain == 1.0)
        #expect(exec1?.atomicParameters.current().pan == -0.5)
        #expect(exec2?.atomicParameters.current().pan == 0.0)

        // In-place parameter update on route 1 does not affect route 2
        var updatedRoute1 = route1
        updatedRoute1.gain = 0.4
        let graph2 = RoutingGraph(
            revision: StateRevision(rawValue: 2),
            sourceEntities: [source.id: source],
            destinationEntities: [dstSpeaker.id: dstSpeaker, dstHeadphones.id: dstHeadphones],
            routeEntities: [updatedRoute1.id: updatedRoute1, route2.id: route2]
        )
        let plan2 = try await compiler.compile(
            graph: graph2,
            deviceProvider: devProvider,
            processProvider: procProvider
        )
        try await coordinator.apply(plan: plan2)

        #expect(exec1?.atomicParameters.current().gain == 0.4)
        #expect(exec2?.atomicParameters.current().gain == 1.0)

        // 5. Detach Route 1: Route 2 continues running and tap is preserved
        let graph3 = RoutingGraph(
            revision: StateRevision(rawValue: 3),
            sourceEntities: [source.id: source],
            destinationEntities: [dstSpeaker.id: dstSpeaker, dstHeadphones.id: dstHeadphones],
            routeEntities: [route2.id: route2]
        )
        let plan3 = try await compiler.compile(
            graph: graph3,
            deviceProvider: devProvider,
            processProvider: procProvider
        )
        try await coordinator.apply(plan: plan3)

        #expect(await coordinator.activeRouteCount == 1)
        #expect(await coordinator.activeSourceSessionCount == 1)
        #expect(await coordinator.state(for: route2.id) == .running)
        #expect(await tapManager.consumerCount(for: procID) == 1)
        #expect(tapCounter.value == 1, "Process tap must remain alive while Route 2 is active")

        // 6. Detach Route 2: Reclaims tap completely
        let graph4 = RoutingGraph(
            revision: StateRevision(rawValue: 4),
            sourceEntities: [source.id: source],
            destinationEntities: [dstSpeaker.id: dstSpeaker, dstHeadphones.id: dstHeadphones],
            routeEntities: [:]
        )
        let plan4 = try await compiler.compile(
            graph: graph4,
            deviceProvider: devProvider,
            processProvider: procProvider
        )
        try await coordinator.apply(plan: plan4)

        #expect(await coordinator.activeRouteCount == 0)
        #expect(await coordinator.activeSourceSessionCount == 0)
        #expect(await tapManager.consumerCount(for: procID) == 0)
        #expect(tapCounter.value == 0, "Tap must be destroyed when last consumer detaches")

        await coordinator.stopAll()
    }

    // MARK: - Exit Criterion 2: N→1 Fan-in Single Destination Aggregation & Limiting

    @Test("Criterion 2: N→1 Fan-in mixes and sums correctly into single destination aggregate with safety limiting")
    func testCriterion2_FanInMixingAndSafetyLimiting() async throws {
        let tapCounter = ManagedCounter()
        let aggCounter = ManagedCounter()
        let (coordinator, _, _, _) = await makeTestCoordinator(
            tapAllocations: tapCounter,
            aggregateAllocations: aggCounter
        )

        let procA = PlatformObjectHandle(601)
        let procB = PlatformObjectHandle(602)
        let srcA = Source(id: SourceID(), displayName: "Tone Generator A", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.toneA", identityScope: .application))
        let srcB = Source(id: SourceID(), displayName: "Tone Generator B", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.toneB", identityScope: .application))
        let speaker = makeTestDevice(uid: "UnifiedSpeakerUID", name: "Studio Monitors")
        let dst = Destination(id: DestinationID(), displayName: speaker.name, platformUID: speaker.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(speaker)

        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.test.toneA", displayName: "Tone Generator A", pid: 1001, objectID: procA)
        procProvider.launchApplication(bundleID: "com.test.toneB", displayName: "Tone Generator B", pid: 1002, objectID: procB)

        let routeA = Route(sourceID: srcA.id, destinationID: dst.id, gain: 1.0)
        let routeB = Route(sourceID: srcB.id, destinationID: dst.id, gain: 1.0)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcA.id: srcA, srcB.id: srcB],
            destinationEntities: [dst.id: dst],
            routeEntities: [routeA.id: routeA, routeB.id: routeB]
        )

        let compiler = GraphCompiler()
        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: devProvider,
            processProvider: procProvider
        )

        // Verify compiler grouping: 2 sources, 1 destination
        #expect(plan.sharedSources.count == 2)
        #expect(plan.sharedDestinations.count == 1)
        #expect(plan.sharedDestinations.first?.deviceUID == speaker.uid)

        try await coordinator.apply(plan: plan)

        #expect(await coordinator.activeSourceSessionCount == 2)
        #expect(await coordinator.activeDestinationSessionCount == 1)
        #expect(await coordinator.activeRouteCount == 2)
        #expect(aggCounter.value == 1, "Only one aggregate device should be allocated for the destination")

        // Offline deterministic audio verification of multi-slot summation & limiter
        let context = DestinationIOProcContext(outputChannelCount: 2)
        let paramsA = AtomicRouteParameters()
        let paramsB = AtomicRouteParameters()
        let meterA = AtomicAudioMeter()
        let meterB = AtomicAudioMeter()

        context.attachRoute(
            routeID: routeA.id,
            sourceProcessObjectID: procA,
            tapUID: "tap-A",
            tapChannelOffset: 0,
            tapChannelCount: 2,
            parameters: paramsA,
            meter: meterA,
            channelMapping: .identity(channels: 2)
        )
        context.attachRoute(
            routeID: routeB.id,
            sourceProcessObjectID: procB,
            tapUID: "tap-B",
            tapChannelOffset: 2,
            tapChannelCount: 2,
            parameters: paramsB,
            meter: meterB,
            channelMapping: .identity(channels: 2)
        )

        // Case 1: Linear sum within headroom (0.3 + 0.4 = 0.7)
        let frames = 64
        let inputA = [Float](repeating: 0.3, count: frames)
        let inputB = [Float](repeating: 0.4, count: frames)
        let summedLinear = context.processOffline(
            inputs: [routeA.id: inputA, routeB.id: inputB],
            frameCount: frames
        )
        #expect(abs(summedLinear[0] - 0.7) < 1e-4)

        // Case 2: Overdriven hot sum exceeding 1.0 (0.8 + 0.8 = 1.6)
        let hotA = [Float](repeating: 0.8, count: frames)
        let hotB = [Float](repeating: 0.8, count: frames)
        let summedOverdriven = context.processOffline(
            inputs: [routeA.id: hotA, routeB.id: hotB],
            frameCount: frames
        )

        // Limiter clamps peak below 1.0
        #expect(summedOverdriven[0] < 1.0, "Limiter must clamp hot sum below 1.0")
        #expect(summedOverdriven[0] > 0.8, "Soft knee must preserve musical saturation without hard clipping")
        let expectedClamped = DestinationIOProcContext.softLimit(1.6)
        #expect(abs(summedOverdriven[0] - expectedClamped) < 1e-5)

        // Case 3: Soft limit behavior test
        #expect(DestinationIOProcContext.softLimit(0.5) == 0.5)
        #expect(DestinationIOProcContext.softLimit(-0.5) == -0.5)
        #expect(DestinationIOProcContext.softLimit(2.0) < 1.0)
        #expect(DestinationIOProcContext.softLimit(-2.0) > -1.0)

        await coordinator.stopAll()
    }

    // MARK: - Exit Criterion 3: Reference-Counted Source Muting

    @Test("Criterion 3: Reference-counted muteSource across multiple consumers")
    func testCriterion3_MuteSourceReferenceCounting() async throws {
        let tapCounter = ManagedCounter()
        let (coordinator, tapManager, _, _) = await makeTestCoordinator(tapAllocations: tapCounter)

        let procID = PlatformObjectHandle(701)
        let source = Source(id: SourceID(), displayName: "Mute Test App", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.app", identityScope: .application))
        let spk1 = makeTestDevice(uid: "Spk1", name: "Output 1")
        let spk2 = makeTestDevice(uid: "Spk2", name: "Output 2")
        let dst1 = Destination(id: DestinationID(), displayName: spk1.name, platformUID: spk1.uid.rawValue)
        let dst2 = Destination(id: DestinationID(), displayName: spk2.name, platformUID: spk2.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(spk1)
        devProvider.attachDevice(spk2)

        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.test.app", displayName: "Mute Test App", pid: 1001, objectID: procID)

        let routeUnmuted = Route(sourceID: source.id, destinationID: dst1.id, muteSource: false)
        let routeMuted = Route(sourceID: source.id, destinationID: dst2.id, muteSource: true)

        let compiler = GraphCompiler()

        // 1. Route with muteSource: false
        let graph1 = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [source.id: source],
            destinationEntities: [dst1.id: dst1, dst2.id: dst2],
            routeEntities: [routeUnmuted.id: routeUnmuted]
        )
        let plan1 = try await compiler.compile(graph: graph1, deviceProvider: devProvider, processProvider: procProvider)
        try await coordinator.apply(plan: plan1)

        #expect(await tapManager.consumerCount(for: procID) == 1)
        #expect(await tapManager.muteConsumerCount(for: procID) == 0)

        // 2. Add Route with muteSource: true
        let graph2 = RoutingGraph(
            revision: StateRevision(rawValue: 2),
            sourceEntities: [source.id: source],
            destinationEntities: [dst1.id: dst1, dst2.id: dst2],
            routeEntities: [routeUnmuted.id: routeUnmuted, routeMuted.id: routeMuted]
        )
        let plan2 = try await compiler.compile(graph: graph2, deviceProvider: devProvider, processProvider: procProvider)
        try await coordinator.apply(plan: plan2)

        #expect(await tapManager.consumerCount(for: procID) == 2)
        #expect(await tapManager.muteConsumerCount(for: procID) == 1)

        // 3. Remove muted route: mute count drops back to 0, tap remains active
        let graph3 = RoutingGraph(
            revision: StateRevision(rawValue: 3),
            sourceEntities: [source.id: source],
            destinationEntities: [dst1.id: dst1, dst2.id: dst2],
            routeEntities: [routeUnmuted.id: routeUnmuted]
        )
        let plan3 = try await compiler.compile(graph: graph3, deviceProvider: devProvider, processProvider: procProvider)
        try await coordinator.apply(plan: plan3)

        #expect(await tapManager.consumerCount(for: procID) == 1)
        #expect(await tapManager.muteConsumerCount(for: procID) == 0)
        #expect(tapCounter.value == 1)

        // 4. Remove unmuted route: tap destroyed
        let graph4 = RoutingGraph(
            revision: StateRevision(rawValue: 4),
            sourceEntities: [source.id: source],
            destinationEntities: [dst1.id: dst1, dst2.id: dst2],
            routeEntities: [:]
        )
        let plan4 = try await compiler.compile(graph: graph4, deviceProvider: devProvider, processProvider: procProvider)
        try await coordinator.apply(plan: plan4)

        #expect(await tapManager.consumerCount(for: procID) == 0)
        #expect(await tapManager.muteConsumerCount(for: procID) == 0)
        #expect(tapCounter.value == 0)

        await coordinator.stopAll()
    }

    // MARK: - Exit Criterion 4: Route Failure Isolation

    @Test("Criterion 4: Route failure isolation protects sibling and unrelated routes")
    func testCriterion4_RouteFailureIsolation() async throws {
        let (coordinator, _, _, _) = await makeTestCoordinator()

        let procA = PlatformObjectHandle(801)
        let procB = PlatformObjectHandle(802)
        let srcA = Source(id: SourceID(), displayName: "App A", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.a", identityScope: .application))
        let srcB = Source(id: SourceID(), displayName: "App B", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.b", identityScope: .application))
        let spk = makeTestDevice(uid: "IsolationSpk", name: "Speaker")
        let dst = Destination(id: DestinationID(), displayName: spk.name, platformUID: spk.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(spk)

        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.test.a", displayName: "App A", pid: 1001, objectID: procA)
        procProvider.launchApplication(bundleID: "com.test.b", displayName: "App B", pid: 1002, objectID: procB)

        let route1 = Route(sourceID: srcA.id, destinationID: dst.id)
        let route2 = Route(sourceID: srcB.id, destinationID: dst.id)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcA.id: srcA, srcB.id: srcB],
            destinationEntities: [dst.id: dst],
            routeEntities: [route1.id: route1, route2.id: route2]
        )

        let compiler = GraphCompiler()
        let plan = try await compiler.compile(graph: graph, deviceProvider: devProvider, processProvider: procProvider)

        try await coordinator.apply(plan: plan)

        #expect(await coordinator.state(for: route1.id) == .running)
        #expect(await coordinator.state(for: route2.id) == .running)

        // Inject failure on Route 1
        let injectedError = AudioRouterError.executionFailed("Simulated IOProc buffer underrun on Route 1")
        await coordinator.isolateRouteFailure(route1.id, error: injectedError)

        // Route 1 is marked failed with error reason
        #expect(await coordinator.state(for: route1.id) == .failed)
        #expect(await coordinator.failureReason(for: route1.id)?.contains("Simulated IOProc") == true)

        // Route 2 remains fully functional and running
        #expect(await coordinator.state(for: route2.id) == .running)
        #expect(await coordinator.failureReason(for: route2.id) == nil)

        await coordinator.stopAll()
    }

    // MARK: - Exit Criterion 5: Lifecycle State Machine Transitions

    @Test("Criterion 5: Route lifecycle state machine enforces legal transitions")
    func testCriterion5_LifecycleTransitions() {
        // Legal transitions
        #expect(RouteActualState.idle.canTransition(to: .preparing))
        #expect(RouteActualState.idle.canTransition(to: .starting))
        #expect(RouteActualState.preparing.canTransition(to: .running))
        #expect(RouteActualState.preparing.canTransition(to: .failed))
        #expect(RouteActualState.running.canTransition(to: .degraded))
        #expect(RouteActualState.running.canTransition(to: .stopping))
        #expect(RouteActualState.running.canTransition(to: .failed))
        #expect(RouteActualState.degraded.canTransition(to: .recovering))
        #expect(RouteActualState.degraded.canTransition(to: .failed))
        #expect(RouteActualState.recovering.canTransition(to: .running))
        #expect(RouteActualState.recovering.canTransition(to: .failed))
        #expect(RouteActualState.stopping.canTransition(to: .stopped))
        #expect(RouteActualState.stopped.canTransition(to: .preparing))
        #expect(RouteActualState.failed.canTransition(to: .preparing))
        #expect(RouteActualState.failed.canTransition(to: .stopped))

        // Illegal transitions
        #expect(!RouteActualState.idle.canTransition(to: .running))
        #expect(!RouteActualState.stopped.canTransition(to: .running))
        #expect(!RouteActualState.failed.canTransition(to: .running))
        #expect(!RouteActualState.running.canTransition(to: .idle))
        #expect(!RouteActualState.running.canTransition(to: .preparing))
    }

    // MARK: - Exit Criterion 6: Transport Contract Validation

    @Test("Criterion 6: Transport contract descriptor validates frame count, format, and ownership")
    func testCriterion6_TransportContractValidation() {
        // Valid transport descriptor
        let valid = AudioExecutionTransportDescriptor(
            sampleFormat: .standardProcessing,
            frameCountPerCallback: 512,
            timestampBasis: .hostTime,
            bufferOwnership: .ioProcProvided,
            conversionResponsibility: .none
        )
        #expect(valid.isValid)
        #expect(valid.frameCountPerCallback == 512)
        #expect(valid.sampleFormat.sampleRate == 48000.0)
        #expect(valid.sampleFormat.channelCount == 2)
        #expect(valid.sampleFormat.bitDepth == 32)
        #expect(valid.sampleFormat.isFloat == true)
        #expect(valid.sampleFormat.isInterleaved == false)
        #expect(valid.bufferOwnership == .ioProcProvided)

        // Invalid cases
        let invalidSampleRate = AudioExecutionTransportDescriptor(
            sampleFormat: AudioFormatDescriptor(sampleRate: 0.0, channelCount: 2)
        )
        #expect(!invalidSampleRate.isValid)

        let invalidChannels = AudioExecutionTransportDescriptor(
            sampleFormat: AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 0)
        )
        #expect(!invalidChannels.isValid)

        let invalidFrames = AudioExecutionTransportDescriptor(frameCountPerCallback: 256)
        #expect(!invalidFrames.isValid)
    }

    // MARK: - Exit Criterion 7: Zero-Leak Teardown Across Churn

    @Test("Criterion 7: Zero-leak teardown across high-frequency topology churn")
    func testCriterion7_ZeroLeakTeardownAcrossChurn() async throws {
        let tapCounter = ManagedCounter()
        let aggCounter = ManagedCounter()
        let (coordinator, tapManager, aggregateManager, _) = await makeTestCoordinator(
            tapAllocations: tapCounter,
            aggregateAllocations: aggCounter
        )

        let proc1 = PlatformObjectHandle(901)
        let proc2 = PlatformObjectHandle(902)
        let proc3 = PlatformObjectHandle(903)

        let src1 = Source(id: SourceID(), displayName: "Source 1", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.1", identityScope: .application))
        let src2 = Source(id: SourceID(), displayName: "Source 2", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.2", identityScope: .application))
        let src3 = Source(id: SourceID(), displayName: "Source 3", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.3", identityScope: .application))

        let devA = makeTestDevice(uid: "ChurnA", name: "Output A")
        let devB = makeTestDevice(uid: "ChurnB", name: "Output B")
        let dstA = Destination(id: DestinationID(), displayName: devA.name, platformUID: devA.uid.rawValue)
        let dstB = Destination(id: DestinationID(), displayName: devB.name, platformUID: devB.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(devA)
        devProvider.attachDevice(devB)

        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.test.1", displayName: "Source 1", pid: 1001, objectID: proc1)
        procProvider.launchApplication(bundleID: "com.test.2", displayName: "Source 2", pid: 1002, objectID: proc2)
        procProvider.launchApplication(bundleID: "com.test.3", displayName: "Source 3", pid: 1003, objectID: proc3)

        let compiler = GraphCompiler()

        // Perform 5 churn iterations alternating topologies
        for i in 1...5 {
            let rEntities: [RouteID: Route]
            if i % 2 == 1 {
                // Fan-out: src1 -> dstA and dstB
                let r1 = Route(sourceID: src1.id, destinationID: dstA.id, gain: 0.5)
                let r2 = Route(sourceID: src1.id, destinationID: dstB.id, gain: 0.7)
                rEntities = [r1.id: r1, r2.id: r2]
            } else {
                // Fan-in: src1, src2, src3 -> dstA
                let r1 = Route(sourceID: src1.id, destinationID: dstA.id, gain: 0.3)
                let r2 = Route(sourceID: src2.id, destinationID: dstA.id, gain: 0.4)
                let r3 = Route(sourceID: src3.id, destinationID: dstA.id, gain: 0.5)
                rEntities = [r1.id: r1, r2.id: r2, r3.id: r3]
            }

            let graph = RoutingGraph(
                revision: StateRevision(rawValue: UInt64(i)),
                sourceEntities: [src1.id: src1, src2.id: src2, src3.id: src3],
                destinationEntities: [dstA.id: dstA, dstB.id: dstB],
                routeEntities: rEntities
            )

            let plan = try await compiler.compile(graph: graph, deviceProvider: devProvider, processProvider: procProvider)
            try await coordinator.apply(plan: plan)
        }

        // Complete teardown
        await coordinator.stopAll()

        // Assert 0 leaked resources
        #expect(await coordinator.activeSourceSessionCount == 0)
        #expect(await coordinator.activeDestinationSessionCount == 0)
        #expect(await coordinator.activeRouteCount == 0)
        #expect(await tapManager.activeTapCount == 0)
        #expect(await aggregateManager.activeAggregateCount == 0)
        #expect(tapCounter.value == 0, "No leaked process taps after stopAll")
        #expect(aggCounter.value == 0, "No leaked aggregate devices after stopAll")
    }

    // MARK: - Re-Audit Criterion A: AudioRuntime delegates Phase 3 plans to coordinator

    @Test("Re-Audit A: AudioRuntime.apply() with routeBindings routes to coordinator, not legacy executors")
    func testReAuditA_AudioRuntimeDelegatesToCoordinator() async throws {
        let tapCounter = ManagedCounter()
        let eventBus = EventBus()
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()

        await tapManager.setTapHooks(
            creator: { procID, _, _ in
                let c = tapCounter.increment()
                return TapHandle(tapObjectID: PlatformObjectHandle(10000 + c), tapUID: "tap-\(procID.rawValue)-\(c)")
            },
            destroyer: { _ in tapCounter.decrement() }
        )
        await aggregateManager.setAggregateHooks(
            creator: { tapUIDs, outUID, _ in AggregateHandle(objectID: 20001, tapUIDs: tapUIDs, outputUID: outUID) },
            destroyer: { _ in }
        )

        let runtime = AudioRuntime(
            tapManager: tapManager,
            aggregateManager: aggregateManager,
            eventBus: eventBus,
            ioProcStarter: { _ in return destinationOutputIOProcCallback },
            ioProcStopper: { _, _ in }
        )

        let procID = PlatformObjectHandle(1001)
        let source = Source(id: SourceID(), displayName: "WireTestApp", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.wire.test", identityScope: .application))
        let dev = makeTestDevice(uid: "WireTestDev", name: "Wire Speaker")
        let dst = Destination(id: DestinationID(), displayName: dev.name, platformUID: dev.uid.rawValue)
        let route = Route(sourceID: source.id, destinationID: dst.id, gain: 0.9)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(dev)
        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.wire.test", displayName: "WireTestApp", pid: 1001, objectID: procID)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [source.id: source],
            destinationEntities: [dst.id: dst],
            routeEntities: [route.id: route]
        )
        let plan = try await GraphCompiler().compile(graph: graph, deviceProvider: devProvider, processProvider: procProvider)

        #expect(!plan.routeBindings.isEmpty, "GraphCompiler must populate routeBindings for Phase 3")

        try await runtime.apply(plan)

        // Legacy executor map must be empty — coordinator owns all Phase 3 routes
        let legacyCount = await runtime.activeExecutorCount
        #expect(legacyCount == 0, "Legacy activeExecutors must be empty for Phase 3 plans")

        let coordCount = await runtime.coordinator.activeRouteCount
        #expect(coordCount == 1, "Coordinator must own the active route")
        #expect(await runtime.coordinator.state(for: route.id) == .running)

        let status = await runtime.routeStatus(for: route.id)
        if case .running = status { } else {
            Issue.record("routeStatus must return .running for coordinator-managed route, got \(String(describing: status))")
        }

        await runtime.stopAll()
    }

    // MARK: - Re-Audit Criterion B: Per-destination tap isolation

    @Test("Re-Audit B: Each destination session receives only its own source taps (no cross-destination contamination)")
    func testReAuditB_DestinationSpecificTapIsolation() async throws {
        let capturedDstA = LockedArray<String>()
        let capturedDstB = LockedArray<String>()
        let tapCounter = ManagedCounter()
        let eventBus = EventBus()
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()

        await tapManager.setTapHooks(
            creator: { procID, _, _ in
                let c = tapCounter.increment()
                return TapHandle(tapObjectID: PlatformObjectHandle(10000 + c), tapUID: "tap-proc\(procID.rawValue)")
            },
            destroyer: { _ in tapCounter.decrement() }
        )
        await aggregateManager.setAggregateHooks(
            creator: { tapUIDs, outUID, _ in
                if outUID == "DevA" { capturedDstA.set(tapUIDs) }
                if outUID == "DevB" { capturedDstB.set(tapUIDs) }
                return AggregateHandle(objectID: 20001, tapUIDs: tapUIDs, outputUID: outUID)
            },
            destroyer: { _ in }
        )

        let coordinator = SharedNativeExecutionCoordinator(
            tapManager: tapManager,
            aggregateManager: aggregateManager,
            eventBus: eventBus,
            ioProcStarter: { _ in return destinationOutputIOProcCallback },
            ioProcStopper: { _, _ in }
        )

        let proc1 = PlatformObjectHandle(2001)
        let proc2 = PlatformObjectHandle(2002)
        let src1 = Source(id: SourceID(), displayName: "SrcA", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.tap.a", identityScope: .application))
        let src2 = Source(id: SourceID(), displayName: "SrcB", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.tap.b", identityScope: .application))
        let devA = makeTestDevice(uid: "DevA", name: "Output A")
        let devB = makeTestDevice(uid: "DevB", name: "Output B")
        let dstA = Destination(id: DestinationID(), displayName: devA.name, platformUID: devA.uid.rawValue)
        let dstB = Destination(id: DestinationID(), displayName: devB.name, platformUID: devB.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(devA)
        devProvider.attachDevice(devB)
        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.tap.a", displayName: "SrcA", pid: 2001, objectID: proc1)
        procProvider.launchApplication(bundleID: "com.tap.b", displayName: "SrcB", pid: 2002, objectID: proc2)

        let route1 = Route(sourceID: src1.id, destinationID: dstA.id)
        let route2 = Route(sourceID: src2.id, destinationID: dstB.id)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src1.id: src1, src2.id: src2],
            destinationEntities: [dstA.id: dstA, dstB.id: dstB],
            routeEntities: [route1.id: route1, route2.id: route2]
        )
        let plan = try await GraphCompiler().compile(graph: graph, deviceProvider: devProvider, processProvider: procProvider)
        try await coordinator.apply(plan: plan)

        let tapUIDs_dstA = capturedDstA.snapshot()
        let tapUIDs_dstB = capturedDstB.snapshot()
        #expect(tapUIDs_dstA.count == 1, "DestA must receive exactly 1 tap")
        #expect(tapUIDs_dstB.count == 1, "DestB must receive exactly 1 tap")
        #expect(tapUIDs_dstA.first == "tap-proc\(proc1.rawValue)", "DestA must only see proc1's tap")
        #expect(tapUIDs_dstB.first == "tap-proc\(proc2.rawValue)", "DestB must only see proc2's tap")
        #expect(Set(tapUIDs_dstA).isDisjoint(with: Set(tapUIDs_dstB)), "No cross-destination tap contamination")

        await coordinator.stopAll()
    }

    // MARK: - Re-Audit Criterion C: Dynamic mute state update via muteUpdater hook

    @Test("Re-Audit C: muteUpdater is called when effective mute state transitions on a shared tap")
    func testReAuditC_DynamicMuteStateTransitions() async throws {
        let muteUpdaterCalls = LockedArray<(tapUID: String, muted: Bool)>()
        let tapCounter = ManagedCounter()
        let eventBus = EventBus()
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()

        await tapManager.setTapHooks(
            creator: { procID, _, _ in
                let c = tapCounter.increment()
                return TapHandle(tapObjectID: PlatformObjectHandle(10000 + c), tapUID: "tap-\(procID.rawValue)")
            },
            destroyer: { _ in tapCounter.decrement() },
            muteUpdater: { handle, muted in
                muteUpdaterCalls.append((tapUID: handle.tapUID, muted: muted))
            } as @Sendable (TapHandle, Bool) throws -> Void
        )
        await aggregateManager.setAggregateHooks(
            creator: { tapUIDs, outUID, _ in AggregateHandle(objectID: 20001, tapUIDs: tapUIDs, outputUID: outUID) },
            destroyer: { _ in }
        )

        let coordinator = SharedNativeExecutionCoordinator(
            tapManager: tapManager,
            aggregateManager: aggregateManager,
            eventBus: eventBus,
            ioProcStarter: { _ in return destinationOutputIOProcCallback },
            ioProcStopper: { _, _ in }
        )

        let procID = PlatformObjectHandle(3001)
        let source = Source(id: SourceID(), displayName: "MuteApp", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.mute.test", identityScope: .application))
        let devA = makeTestDevice(uid: "MuteDevA", name: "Output A")
        let devB = makeTestDevice(uid: "MuteDevB", name: "Output B")
        let dstA = Destination(id: DestinationID(), displayName: devA.name, platformUID: devA.uid.rawValue)
        let dstB = Destination(id: DestinationID(), displayName: devB.name, platformUID: devB.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(devA)
        devProvider.attachDevice(devB)
        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.mute.test", displayName: "MuteApp", pid: 3001, objectID: procID)

        let compiler = GraphCompiler()

        // Step 1: Attach route A (muteSource: false). New tap — no muteUpdater call expected.
        let routeA = Route(sourceID: source.id, destinationID: dstA.id, muteSource: false)
        let graph1 = RoutingGraph(revision: StateRevision(rawValue: 1), sourceEntities: [source.id: source], destinationEntities: [dstA.id: dstA, dstB.id: dstB], routeEntities: [routeA.id: routeA])
        try await coordinator.apply(plan: try await compiler.compile(graph: graph1, deviceProvider: devProvider, processProvider: procProvider))
        #expect(muteUpdaterCalls.snapshot().isEmpty, "No muteUpdater call on initial tap creation")

        // Step 2: Attach route B (muteSource: true). Reuses tap → muteRefCount 0→1 → muteUpdater(muted: true).
        let routeB = Route(sourceID: source.id, destinationID: dstB.id, muteSource: true)
        let graph2 = RoutingGraph(revision: StateRevision(rawValue: 2), sourceEntities: [source.id: source], destinationEntities: [dstA.id: dstA, dstB.id: dstB], routeEntities: [routeA.id: routeA, routeB.id: routeB])
        try await coordinator.apply(plan: try await compiler.compile(graph: graph2, deviceProvider: devProvider, processProvider: procProvider))
        let callsAfterMute = muteUpdaterCalls.snapshot()
        #expect(callsAfterMute.count == 1, "muteUpdater must be called on 0→1 mute transition")
        #expect(callsAfterMute.last?.muted == true, "muteUpdater must receive muted: true")

        // Step 3: Remove muted route B. muteRefCount 1→0 → muteUpdater(muted: false).
        let graph3 = RoutingGraph(revision: StateRevision(rawValue: 3), sourceEntities: [source.id: source], destinationEntities: [dstA.id: dstA, dstB.id: dstB], routeEntities: [routeA.id: routeA])
        try await coordinator.apply(plan: try await compiler.compile(graph: graph3, deviceProvider: devProvider, processProvider: procProvider))
        let callsAfterUnmute = muteUpdaterCalls.snapshot()
        #expect(callsAfterUnmute.count == 2, "muteUpdater must be called on 1→0 mute transition")
        #expect(callsAfterUnmute.last?.muted == false, "muteUpdater must receive muted: false on unmute")

        await coordinator.stopAll()
    }

    // MARK: - Re-Audit Criterion D: Rollback correctness on mid-transaction failure

    @Test("Re-Audit D: Coordinator rolls back all newly created resources on mid-transaction failure")
    func testReAuditD_RollbackOnMidTransactionFailure() async throws {
        let tapCreationCount = ManagedCounter()
        let tapCounter = ManagedCounter()
        let eventBus = EventBus()
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()

        // Fail on the 2nd tap creation to simulate a mid-transaction error
        await tapManager.setTapHooks(
            creator: { procID, _, _ in
                let n = tapCreationCount.increment()
                if n == 2 {
                    throw AudioRouterError.tapCreationFailed(OSStatus(-10851))
                }
                let c = tapCounter.increment()
                return TapHandle(tapObjectID: PlatformObjectHandle(10000 + c), tapUID: "tap-\(procID.rawValue)")
            },
            destroyer: { _ in tapCounter.decrement() }
        )
        await aggregateManager.setAggregateHooks(
            creator: { tapUIDs, outUID, _ in AggregateHandle(objectID: 20001, tapUIDs: tapUIDs, outputUID: outUID) },
            destroyer: { _ in }
        )

        let coordinator = SharedNativeExecutionCoordinator(
            tapManager: tapManager,
            aggregateManager: aggregateManager,
            eventBus: eventBus,
            ioProcStarter: { _ in return destinationOutputIOProcCallback },
            ioProcStopper: { _, _ in }
        )

        let proc1 = PlatformObjectHandle(4001)
        let proc2 = PlatformObjectHandle(4002)
        let src1 = Source(id: SourceID(), displayName: "Stable", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.rollback.stable", identityScope: .application))
        let src2 = Source(id: SourceID(), displayName: "Failing", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.rollback.fail", identityScope: .application))
        let dev = makeTestDevice(uid: "RollbackDev", name: "Output")
        let dst = Destination(id: DestinationID(), displayName: dev.name, platformUID: dev.uid.rawValue)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(dev)
        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.rollback.stable", displayName: "Stable", pid: 4001, objectID: proc1)
        procProvider.launchApplication(bundleID: "com.rollback.fail", displayName: "Failing", pid: 4002, objectID: proc2)

        let route1 = Route(sourceID: src1.id, destinationID: dst.id)
        let route2 = Route(sourceID: src2.id, destinationID: dst.id)
        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src1.id: src1, src2.id: src2],
            destinationEntities: [dst.id: dst],
            routeEntities: [route1.id: route1, route2.id: route2]
        )
        let plan = try await GraphCompiler().compile(graph: graph, deviceProvider: devProvider, processProvider: procProvider)

        do {
            try await coordinator.apply(plan: plan)
            Issue.record("apply() must throw when mid-transaction tap creation fails")
        } catch {
            // Expected
        }

        // Coordinator must be fully empty — no partial state leaked
        #expect(await coordinator.activeRouteCount == 0, "No routes must remain after rollback")
        #expect(await coordinator.activeSourceSessionCount == 0, "No source sessions must remain after rollback")
        #expect(await coordinator.activeDestinationSessionCount == 0, "No destination sessions must remain after rollback")
        #expect(tapCounter.value == 0, "All newly created taps must be destroyed during rollback")

        // Subsequent apply with only the stable route must succeed cleanly
        tapCreationCount.reset()
        let graphStable = RoutingGraph(
            revision: StateRevision(rawValue: 2),
            sourceEntities: [src1.id: src1],
            destinationEntities: [dst.id: dst],
            routeEntities: [route1.id: route1]
        )
        let planStable = try await GraphCompiler().compile(graph: graphStable, deviceProvider: devProvider, processProvider: procProvider)
        try await coordinator.apply(plan: planStable)

        #expect(await coordinator.activeRouteCount == 1)
        #expect(await coordinator.state(for: route1.id) == .running)

        await coordinator.stopAll()
    }
}


/// Thread-safe atomic counter for allocation tracking in test suites.
private final class ManagedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int = 0

    var value: Int {
        lock.withLock { count }
    }

    @discardableResult
    func increment() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }

    @discardableResult
    func decrement() -> Int {
        lock.withLock {
            count = max(0, count - 1)
            return count
        }
    }

    func reset() {
        lock.withLock { count = 0 }
    }
}

/// Thread-safe locked array for capturing values across concurrency boundaries in tests.
private final class LockedArray<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var elements: [Element] = []

    func append(_ element: Element) {
        lock.withLock { elements.append(element) }
    }

    /// Replace all elements atomically (used for array-typed captures).
    func set(_ newElements: [Element]) {
        lock.withLock { elements = newElements }
    }

    func snapshot() -> [Element] {
        lock.withLock { elements }
    }
}
