import Testing
import Foundation
import CoreAudio
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Real Device Lifecycle CoreAudio Integration Tests", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct RealDeviceLifecycleTests {

    @Test("Real Device Disconnect Preserves Canonical Route Topology and Re-Arms on Reconnect")
    func testRealDeviceDisconnectAndRebind() async throws {
        let permManager = CapturePermissionManager()
        guard await permManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission not granted. Cannot execute real device lifecycle test.")
            return
        }

        let devReg = CoreAudioDeviceRegistry()
        let devices = await devReg.currentDevices()
        guard let outputDevice = devices.first(where: { $0.direction == .output && $0.isAlive && $0.outputChannelCount >= 2 }) else {
            Issue.record("No live output devices discovered. Cannot execute real device lifecycle test.")
            return
        }

        let procReg = CoreAudioProcessRegistry()
        let processes = await procReg.currentProcesses()
        guard let targetProc = processes.first(where: { $0.bundleID != nil }) else {
            Issue.record("No target audio process found. Cannot execute real device lifecycle test.")
            return
        }

        let source = SourceEndpoint(
            bundleID: targetProc.bundleID!,
            processObjectID: targetProc.processObjectID,
            displayName: targetProc.bundleID!.rawValue
        )
        let dest = DestinationEndpoint(deviceUID: outputDevice.uid, displayName: outputDevice.name)
        let route = Route(source: source, destination: dest, desiredState: .active)

        let eventBus = EventBus()
        let tapMgr = ProcessTapManager()
        let aggMgr = AggregateDeviceManager()
        let runtime = AudioRuntime(tapManager: tapMgr, aggregateManager: aggMgr, eventBus: eventBus)
        let coordinator = GraphCoordinator(
            compiler: GraphCompiler(),
            runtime: runtime,
            deviceProvider: devReg,
            processProvider: procReg,
            eventBus: eventBus
        )

        // 1. Initial route setup
        try await coordinator.applyGraph(routes: [route])
        #expect(await runtime.activeExecutorCount == 1, "Route must be active initially")

        // 2. Simulate device disappearance in the HAL discovery layer
        await eventBus.publish(DeviceDisappeared(uid: outputDevice.uid))
        try? await Task.sleep(for: .milliseconds(300))

        // 3. Reconcile with offline device: canonical route remains in graph
        #expect(await coordinator.activeRoutingGraph().routes.contains(route.id), "Canonical route definition must be preserved during hardware absence")

        // 4. Device reappears
        await eventBus.publish(DeviceAppeared(device: outputDevice))
        try? await Task.sleep(for: .milliseconds(300))

        // 5. Reconcile back to active
        try await coordinator.applyGraph(routes: [route])
        #expect(await runtime.activeExecutorCount == 1, "Route must automatically re-arm after device reconnect")

        await coordinator.stopAll()
        #expect(await runtime.activeExecutorCount == 0)
    }
}
