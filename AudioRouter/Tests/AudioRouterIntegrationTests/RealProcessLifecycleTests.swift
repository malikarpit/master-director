import Testing
import Foundation
import CoreAudio
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Real Process Lifecycle CoreAudio Integration Tests", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct RealProcessLifecycleTests {

    @Test("Process Lifecycle: Process Exit Preserves Route and Re-Arms Automatically on Relaunch")
    func testRealProcessLifecycleTransitions() async throws {
        let permManager = CapturePermissionManager()
        guard await permManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission not granted. Cannot run process lifecycle test.")
            return
        }

        let devReg = CoreAudioDeviceRegistry()
        let devices = await devReg.currentDevices()
        guard let outputDevice = devices.first(where: { $0.direction == .output && $0.isAlive && $0.outputChannelCount >= 2 }) else {
            Issue.record("No live output devices discovered. Cannot run process lifecycle test.")
            return
        }

        let procReg = CoreAudioProcessRegistry()
        let processes = await procReg.currentProcesses()
        guard let targetProc = processes.first(where: { $0.bundleID != nil }) else {
            Issue.record("No target audio process found. Cannot run process lifecycle test.")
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

        // 1. Initial route active
        try await coordinator.applyGraph(routes: [route])
        #expect(await runtime.activeExecutorCount == 1, "Route must start initially")

        // 2. Process exits: send ProcessDisappeared
        await eventBus.publish(ProcessDisappeared(processObjectID: targetProc.processObjectID))
        try? await Task.sleep(for: .milliseconds(300))

        // Canonical graph retains the route
        #expect(await coordinator.activeRoutingGraph().routes.contains(route.id), "Canonical route remains preserved when process exits")

        // 3. Process relaunches with a new volatile object handle
        let newHandle = targetProc.processObjectID + 50
        let relaunchedProc = ProcessRecord(
            processObjectID: newHandle,
            pid: targetProc.pid + 1,
            bundleID: targetProc.bundleID,
            isRunning: true
        )
        await eventBus.publish(ProcessAppeared(process: relaunchedProc))
        try? await Task.sleep(for: .milliseconds(300))

        // 4. Update source endpoint with new handle and re-arm
        var updatedSource = source
        updatedSource.processObjectID = newHandle
        let updatedRoute = Route(source: updatedSource, destination: dest, desiredState: .active)
        try await coordinator.applyGraph(routes: [updatedRoute])

        #expect(await runtime.activeExecutorCount == 1, "Route re-arms automatically for relaunched process instance")

        await coordinator.stopAll()
        #expect(await runtime.activeExecutorCount == 0)
    }
}
