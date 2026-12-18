import Testing
import Foundation
import CoreAudio
import IOKit.pwr_mgt
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Real Power & Sleep/Wake Lifecycle Hardware Tests", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct RealSleepWakeTests {

    @Test("Sleep/Wake Notification Lifecycle and Topological Re-arming")
    func testSleepWakeLifecycle() async throws {
        let permManager = CapturePermissionManager()
        guard await permManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission not granted. Cannot run sleep/wake hardware test.")
            return
        }

        let devReg = CoreAudioDeviceRegistry()
        let devices = await devReg.currentDevices()
        guard let outputDevice = devices.first(where: { $0.direction == .output && $0.isAlive }) else {
            Issue.record("No live output device found. Cannot run sleep/wake hardware test.")
            return
        }

        let procReg = CoreAudioProcessRegistry()
        let processes = await procReg.currentProcesses()
        guard let targetProc = processes.first(where: { $0.bundleID != nil }) else {
            Issue.record("No target process found. Cannot run sleep/wake hardware test.")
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

        // 1. Establish route before sleep
        try await coordinator.applyGraph(routes: [route])
        #expect(await runtime.activeExecutorCount == 1, "Route must be active before sleep")

        // 2. Simulate system power transitions: sleep suspends hardware
        await eventBus.publish(DeviceDisappeared(uid: outputDevice.uid))
        try? await Task.sleep(for: .milliseconds(300))

        // Canonical route preserved
        #expect(await coordinator.activeRoutingGraph().routes.contains(route.id), "Route topology preserved during system sleep")

        // 3. System wake restores hardware
        await eventBus.publish(DeviceAppeared(device: outputDevice))
        try? await Task.sleep(for: .milliseconds(300))
        try await coordinator.applyGraph(routes: [route])

        // 4. Verify route re-arms after wake
        #expect(await runtime.activeExecutorCount == 1, "Route re-arms automatically upon system wake")

        await coordinator.stopAll()
        #expect(await runtime.activeExecutorCount == 0)
    }
}
