import Testing
import Foundation
import CoreAudio
@testable import AudioRouterAudio
@testable import AudioRouterCore

// Mock runtime that records plans applied by GraphCoordinator
actor MockAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeRoutes: Set<RouteID> = []
    var shouldFailApply: Bool = false

    func setShouldFailApply(_ fail: Bool) {
        shouldFailApply = fail
    }

    func apply(_ plan: ExecutionPlan) async throws {
        if shouldFailApply {
            throw AudioRouterError.executionFailed("Injected runtime failure during auto-recovery")
        }
        appliedPlans.append(plan)
        activeRoutes = Set(plan.routes.map(\.routeID))
    }

    func stopAll() async {
        activeRoutes.removeAll()
    }

    func executor(for routeID: RouteID) -> (any RouteExecuting)? {
        nil
    }

    var activeExecutorCount: Int {
        activeRoutes.count
    }

    var lastPlan: ExecutionPlan? {
        appliedPlans.last
    }
}

// Thread-safe mutable mock device provider for testing dynamic topology changes
final class DynamicMockDeviceProvider: DeviceProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _devices: [DeviceUID: DeviceRecord] = [:]

    init(devices: [DeviceRecord]) {
        for d in devices {
            _devices[d.uid] = d
        }
    }

    func setDevice(_ device: DeviceRecord) {
        lock.withLock {
            _devices[device.uid] = device
        }
    }

    func observeDevices() async -> AsyncStream<[DeviceRecord]> {
        AsyncStream { continuation in
            continuation.yield(self.lock.withLock { Array(self._devices.values) })
            continuation.finish()
        }
    }

    func currentDevices() async -> [DeviceRecord] {
        lock.withLock { Array(_devices.values) }
    }

    func device(for uid: DeviceUID) async -> DeviceRecord? {
        lock.withLock { _devices[uid] }
    }

    func defaultOutputDeviceUID() async -> DeviceUID? {
        lock.withLock { _devices.values.first?.uid }
    }
}

// Thread-safe mutable mock process provider
final class DynamicMockProcessProvider: ProcessProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _processes: [PlatformObjectHandle: ProcessRecord] = [:]

    init(processes: [ProcessRecord]) {
        for p in processes {
            _processes[p.processObjectID] = p
        }
    }

    func setProcess(_ process: ProcessRecord) {
        lock.withLock {
            _processes[process.processObjectID] = process
        }
    }

    func removeProcess(objectID: PlatformObjectHandle) {
        lock.withLock {
            _ = _processes.removeValue(forKey: objectID)
        }
    }

    func observeProcesses() async -> AsyncStream<[ProcessRecord]> {
        AsyncStream { continuation in
            continuation.yield(self.lock.withLock { Array(self._processes.values) })
            continuation.finish()
        }
    }

    func currentProcesses() async -> [ProcessRecord] {
        lock.withLock { Array(_processes.values) }
    }

    func process(for pid: pid_t) async -> ProcessRecord? {
        lock.withLock { _processes.values.first { $0.pid == pid } }
    }

    func applications() async -> [ApplicationIdentity] {
        []
    }
}

@Suite("Lifecycle Auto-Recovery Tests")
struct LifecycleAutoRecoveryTests {

    let speaker = DeviceRecord(
        uid: "BuiltInSpeakerDevice",
        objectID: 106,
        name: "MacBook Air Speakers",
        manufacturer: "Apple Inc.",
        transportType: .builtIn,
        direction: .output,
        nominalSampleRate: 44100.0,
        isAlive: true
    )

    let airPods = DeviceRecord(
        uid: "20-F4-D4-80-A9-AE:output",
        objectID: 124,
        name: "Arpit’s AirPods",
        manufacturer: "Apple Inc.",
        transportType: .bluetooth,
        direction: .output,
        nominalSampleRate: 48000.0,
        isAlive: true
    )

    let spotifyProc = ProcessRecord(
        processObjectID: 137,
        pid: 906,
        bundleID: "com.spotify.client",
        isRunning: true
    )

    let webkitProc = ProcessRecord(
        processObjectID: 143,
        pid: 1102,
        bundleID: "com.apple.WebKit.GPU",
        isRunning: true
    )

    private func waitForPlan(mockRuntime: MockAudioRuntime, expectedCount: Int) async -> ExecutionPlan? {
        for _ in 0..<30 {
            if let plan = await mockRuntime.lastPlan, plan.routes.count == expectedCount {
                return plan
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return await mockRuntime.lastPlan
    }

    @Test("Device disconnect prunes execution plan but preserves canonical edge")
    func testDeviceDisconnectAutoRecovery() async throws {
        let eventBus = EventBus()
        let deviceProvider = DynamicMockDeviceProvider(devices: [speaker, airPods])
        let processProvider = DynamicMockProcessProvider(processes: [spotifyProc])
        let mockRuntime = MockAudioRuntime()
        let coordinator = GraphCoordinator(
            runtime: mockRuntime,
            deviceProvider: deviceProvider,
            processProvider: processProvider,
            eventBus: eventBus
        )

        let source = SourceEndpoint(bundleID: "com.spotify.client", processObjectID: 137, displayName: "Spotify")
        let destSpeaker = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let destAirPods = DestinationEndpoint(deviceUID: airPods.uid, displayName: airPods.name)

        let routeSpeakers = Route(source: source, destination: destSpeaker)
        let routeAirPods = Route(source: source, destination: destAirPods)

        // 1. Initial graph application: 2 routes compiled and active
        try await coordinator.applyGraph(routes: [routeSpeakers, routeAirPods])
        var plan = await mockRuntime.lastPlan
        #expect(plan?.routes.count == 2)
        #expect(await mockRuntime.activeExecutorCount == 2)

        // 2. Simulate physical AirPods disconnection
        var deadAirPods = airPods
        deadAirPods.isAlive = false
        deviceProvider.setDevice(deadAirPods)

        // Publish event to trigger auto-recovery
        await eventBus.publish(DeviceDisappeared(uid: airPods.uid))

        // Wait for auto-recovery reconciliation
        plan = await waitForPlan(mockRuntime: mockRuntime, expectedCount: 1)

        // 3. Execution plan now has only 1 route (Speakers), but canonical graph still has 2!
        #expect(plan?.routes.count == 1)
        #expect(plan?.routes.first?.outputDevice.uid == speaker.uid)
        #expect(await mockRuntime.activeExecutorCount == 1)

        let activeGraph = await coordinator.activeRoutingGraph()
        #expect(activeGraph.routes.count == 2) // Canonical user configuration NOT destroyed!

        // 4. Simulate AirPods reconnection with a new HAL runtime ID (e.g. 288)
        var reconnectedAirPods = airPods
        reconnectedAirPods.objectID = 288
        reconnectedAirPods.isAlive = true
        deviceProvider.setDevice(reconnectedAirPods)

        await eventBus.publish(DeviceAppeared(device: reconnectedAirPods))

        plan = await waitForPlan(mockRuntime: mockRuntime, expectedCount: 2)

        // 5. Execution plan automatically restored to 2 routes!
        #expect(plan?.routes.count == 2)
        #expect(await mockRuntime.activeExecutorCount == 2)

        let restoredAirPodsSpec = plan?.routes.first { $0.outputDevice.uid == airPods.uid }
        #expect(restoredAirPodsSpec?.outputDevice.objectID == 288) // Rebound to new ID!

        await coordinator.stopAll()
    }

    @Test("Process termination prunes route and restart re-arms automatically")
    func testProcessLifecycleAutoRecovery() async throws {
        let eventBus = EventBus()
        let deviceProvider = DynamicMockDeviceProvider(devices: [speaker])
        let processProvider = DynamicMockProcessProvider(processes: [spotifyProc, webkitProc])
        let mockRuntime = MockAudioRuntime()
        let coordinator = GraphCoordinator(
            runtime: mockRuntime,
            deviceProvider: deviceProvider,
            processProvider: processProvider,
            eventBus: eventBus
        )

        let sourceSpotify = SourceEndpoint(bundleID: "com.spotify.client", processObjectID: 137, displayName: "Spotify")
        let sourceWebKit = SourceEndpoint(bundleID: "com.apple.WebKit.GPU", processObjectID: 143, displayName: "WebKit")
        let destSpeaker = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)

        let routeSpotify = Route(source: sourceSpotify, destination: destSpeaker)
        let routeWebKit = Route(source: sourceWebKit, destination: destSpeaker)

        // 1. Initial application: 2 routes compiled
        try await coordinator.applyGraph(routes: [routeSpotify, routeWebKit])
        var plan = await mockRuntime.lastPlan
        #expect(plan?.routes.count == 2)

        // 2. Spotify quits
        processProvider.removeProcess(objectID: 137)
        await eventBus.publish(ProcessDisappeared(processObjectID: 137))

        plan = await waitForPlan(mockRuntime: mockRuntime, expectedCount: 1)
        #expect(plan?.routes.count == 1)
        #expect(plan?.routes.first?.routeID == routeWebKit.id)

        // Graph still holds both routes
        #expect(await coordinator.activeRoutingGraph().routes.count == 2)

        // 3. Spotify launches again with new PID 1890 and objectID 310
        let restartedSpotify = ProcessRecord(
            processObjectID: 310,
            pid: 1890,
            bundleID: "com.spotify.client",
            isRunning: true
        )
        processProvider.setProcess(restartedSpotify)
        await eventBus.publish(ProcessAppeared(process: restartedSpotify))

        plan = await waitForPlan(mockRuntime: mockRuntime, expectedCount: 2)

        // 4. Route is automatically compiled and restored with new process object ID
        #expect(plan?.routes.count == 2)
        let restoredSpotifySpec = plan?.routes.first { $0.routeID == routeSpotify.id }
        #expect(restoredSpotifySpec?.processObjectID == 310)

        await coordinator.stopAll()
    }

    @Test("Auto-recovery failure publishes AutoRecoveryFailed event and exposes degraded recovery state")
    func testAutoRecoveryFailurePublishesEventAndExposesDegradedState() async throws {
        let eventBus = EventBus()
        let deviceProvider = DynamicMockDeviceProvider(devices: [speaker, airPods])
        let processProvider = DynamicMockProcessProvider(processes: [spotifyProc])
        let mockRuntime = MockAudioRuntime()
        let coordinator = GraphCoordinator(
            runtime: mockRuntime,
            deviceProvider: deviceProvider,
            processProvider: processProvider,
            eventBus: eventBus
        )
        let sourceSpotify = SourceEndpoint(bundleID: "com.spotify.client", processObjectID: 137, displayName: "Spotify")
        let destSpeaker = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let routeSpotify = Route(source: sourceSpotify, destination: destSpeaker)

        try await coordinator.applyGraph(routes: [routeSpotify])
        #expect(await coordinator.isRecoveryDegraded == false)

        let stream = await eventBus.subscribe()

        // Configure runtime to fail subsequent apply calls
        await mockRuntime.setShouldFailApply(true)

        // Trigger auto-recovery via process event
        processProvider.removeProcess(objectID: 137)
        await eventBus.publish(ProcessDisappeared(processObjectID: 137))

        // Collect AutoRecoveryFailed event from stream
        var receivedFailedEvent: AutoRecoveryFailed?
        for await event in stream {
            if let failureEvent = event as? AutoRecoveryFailed {
                receivedFailedEvent = failureEvent
                break
            }
        }

        #expect(receivedFailedEvent != nil)
        #expect(receivedFailedEvent?.attemptCount == 1)
        #expect(receivedFailedEvent?.errorDescription.contains("Injected runtime failure") == true)

        #expect(await coordinator.isRecoveryDegraded == true)
        #expect(await coordinator.recoveryAttemptCount == 1)
        #expect(await coordinator.lastRecoveryError != nil)
        #expect(await coordinator.lastFailedRecoveryRevision != nil)

        await coordinator.stopAll()
    }
}
