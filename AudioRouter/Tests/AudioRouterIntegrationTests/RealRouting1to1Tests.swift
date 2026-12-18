import Testing
import Foundation
import CoreAudio
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio
@testable import AudioRouterDiagnostics

@Suite("Real 1→1 CoreAudio Routing Integration Tests", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct RealRouting1to1Tests {

    private func checkPreconditions() async -> (CoreAudioDeviceRegistry, CoreAudioProcessRegistry, DeviceRecord, ProcessRecord)? {
        let permManager = CapturePermissionManager()
        guard await permManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission not granted. Cannot run real CoreAudio integration test.")
            return nil
        }

        let devReg = CoreAudioDeviceRegistry()
        let devices = await devReg.currentDevices()
        guard let outputDevice = devices.first(where: { $0.direction == .output && $0.isAlive && $0.outputChannelCount >= 2 }) else {
            Issue.record("No live stereo output devices discovered. Cannot run real CoreAudio integration test.")
            return nil
        }

        let procReg = CoreAudioProcessRegistry()
        let processes = await procReg.currentProcesses()
        guard let targetProc = processes.first(where: { $0.isRunning && $0.bundleID != nil }) ?? processes.first(where: { $0.bundleID != nil }) else {
            Issue.record("No target audio processes discovered. Cannot run real CoreAudio integration test.")
            return nil
        }

        return (devReg, procReg, outputDevice, targetProc)
    }

    @Test("Real 1→1 Route Creates IOProc and Enters Running State")
    func testReal1to1RouteExecution() async throws {
        guard let (devReg, procReg, outputDevice, targetProc) = await checkPreconditions() else { return }

        let dest = DestinationEndpoint(deviceUID: outputDevice.uid, displayName: outputDevice.name)
        let source = SourceEndpoint(
            bundleID: targetProc.bundleID!,
            processObjectID: targetProc.processObjectID,
            displayName: targetProc.bundleID!.rawValue
        )
        let route = Route(
            source: source,
            destination: dest,
            configuration: RouteConfiguration(gain: 1.0, isMuted: false, muteSource: false),
            desiredState: .active
        )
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

        try await coordinator.applyGraph(routes: [route])

        guard let executor = await runtime.executor(for: route.id) as? NativeRouteExecutor else {
            Issue.record("Failed to obtain NativeRouteExecutor for active route")
            await coordinator.stopAll()
            return
        }

        let state = await executor.state
        #expect(state == .running, "NativeRouteExecutor must enter running state with real CoreAudio")

        // Allow real CoreAudio IOProc callbacks to execute
        try? await Task.sleep(for: .seconds(1))
        let meter = executor.currentMeterReading()
        print("Real 1→1 Route: callbacks=\(meter.callbackCount), frames=\(meter.framesProcessed), peak=\(meter.peakLinear)")

        if targetProc.isRunning {
            #expect(meter.callbackCount > 0, "Active audio process must generate IOProc callbacks")
            #expect(meter.framesProcessed > 0, "Active route must process audio frames")
        }

        await coordinator.stopAll()
        #expect(await runtime.activeExecutorCount == 0, "Executor count must be 0 after teardown")
    }

    @Test("Real Route Volume and Mute Control Dispatches to Atomic Parameters")
    func testRealRouteVolumeAndMute() async throws {
        guard let (devReg, procReg, outputDevice, targetProc) = await checkPreconditions() else { return }

        let dest = DestinationEndpoint(deviceUID: outputDevice.uid, displayName: outputDevice.name)
        let source = SourceEndpoint(
            bundleID: targetProc.bundleID!,
            processObjectID: targetProc.processObjectID,
            displayName: targetProc.bundleID!.rawValue
        )
        let route = Route(
            source: source,
            destination: dest,
            configuration: RouteConfiguration(gain: 0.5, isMuted: false, pan: 0.0),
            desiredState: .active
        )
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

        try await coordinator.applyGraph(routes: [route])

        guard let executor = await runtime.executor(for: route.id) as? NativeRouteExecutor else {
            Issue.record("Missing executor")
            await coordinator.stopAll()
            return
        }

        // Test volume fader
        executor.atomicParameters.update(gain: 0.0, isMuted: false, pan: 0.0)
        #expect(executor.atomicParameters.current().gain == 0.0)
        #expect(executor.atomicParameters.effectiveVolume() == 0.0)

        executor.atomicParameters.update(gain: 0.75, isMuted: false, pan: 0.0)
        #expect(executor.atomicParameters.current().gain == 0.75)
        #expect(executor.atomicParameters.effectiveVolume() == 0.75)

        // Test mute
        executor.atomicParameters.update(gain: 0.75, isMuted: true, pan: 0.0)
        #expect(executor.atomicParameters.current().isMuted == true)
        #expect(executor.atomicParameters.effectiveVolume() == 0.0, "Effective volume must be 0.0 when muted")

        executor.atomicParameters.update(gain: 0.75, isMuted: false, pan: 0.0)
        #expect(executor.atomicParameters.effectiveVolume() == 0.75)

        await coordinator.stopAll()
    }

    @Test("Real Route Teardown Reclaims Mach Ports and File Descriptors")
    func testRealRouteTeardownResourceIntegrity() async throws {
        guard let (devReg, procReg, outputDevice, targetProc) = await checkPreconditions() else { return }

        let profiler = ResourceProfiler()
        let baselineFDs = profiler.openFileDescriptorCount()
        let baselinePorts = profiler.machPortCount()

        let dest = DestinationEndpoint(deviceUID: outputDevice.uid, displayName: outputDevice.name)
        let source = SourceEndpoint(
            bundleID: targetProc.bundleID!,
            processObjectID: targetProc.processObjectID,
            displayName: targetProc.bundleID!.rawValue
        )
        let route = Route(source: source, destination: dest)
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

        try await coordinator.applyGraph(routes: [route])
        try? await Task.sleep(for: .milliseconds(500))

        await coordinator.stopAll()
        try? await Task.sleep(for: .milliseconds(500))

        #expect(await runtime.activeExecutorCount == 0, "All executors must be torn down")
        #expect(await tapMgr.activeTapCount == 0, "All taps must be destroyed")
        #expect(await aggMgr.activeAggregateCount == 0, "All aggregate devices must be destroyed")

        let finalFDs = profiler.openFileDescriptorCount()
        let finalPorts = profiler.machPortCount()

        let fdGrowth = finalFDs - baselineFDs
        let portGrowth = finalPorts - baselinePorts

        #expect(fdGrowth <= 5, "File descriptors must not leak (growth was \(fdGrowth))")
        #expect(portGrowth <= 25, "Mach ports must not leak (growth was \(portGrowth))")
    }
}
