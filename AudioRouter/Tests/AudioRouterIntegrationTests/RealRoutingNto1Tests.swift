import Testing
import Foundation
import CoreAudio
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Real N→1 Mix-In CoreAudio Routing Integration Tests", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct RealRoutingNto1Tests {

    @Test("Real 2→1 Mix-In: Two Distinct Processes Stream to Shared Hardware Destination")
    func testReal2to1MixExecution() async throws {
        let permManager = CapturePermissionManager()
        guard await permManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission not granted. Cannot run live mix-in test.")
            return
        }

        let devReg = CoreAudioDeviceRegistry()
        let devices = await devReg.currentDevices()
        guard let outputDevice = devices.first(where: { $0.direction == .output && $0.isAlive && $0.outputChannelCount >= 2 }) else {
            Issue.record("No live output devices discovered. Cannot run live mix-in test.")
            return
        }

        let procReg = CoreAudioProcessRegistry()
        let processes = await procReg.currentProcesses()
        let validProcs = processes.filter { $0.bundleID != nil }

        guard validProcs.count >= 2 else {
            Issue.record("N→1 mix-in requires >= 2 running audio processes. Found \(validProcs.count). Cannot run multi-source test.")
            return
        }

        let procA = validProcs[0]
        let procB = validProcs[1]
        print("Using processes for N→1 mix-in: [\(procA.bundleID!.rawValue)] and [\(procB.bundleID!.rawValue)]")

        let sourceA = SourceEndpoint(
            bundleID: procA.bundleID!,
            processObjectID: procA.processObjectID,
            displayName: procA.bundleID!.rawValue
        )
        let sourceB = SourceEndpoint(
            bundleID: procB.bundleID!,
            processObjectID: procB.processObjectID,
            displayName: procB.bundleID!.rawValue
        )

        let dest = DestinationEndpoint(deviceUID: outputDevice.uid, displayName: outputDevice.name)

        let routeA = Route(
            source: sourceA,
            destination: dest,
            configuration: RouteConfiguration(gain: 0.7),
            desiredState: .active
        )
        let routeB = Route(
            source: sourceB,
            destination: dest,
            configuration: RouteConfiguration(gain: 0.9),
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

        try await coordinator.applyGraph(routes: [routeA, routeB])

        guard let execA = await runtime.executor(for: routeA.id) as? NativeRouteExecutor,
              let execB = await runtime.executor(for: routeB.id) as? NativeRouteExecutor else {
            Issue.record("Both mix-in routes must have active NativeRouteExecutors")
            await coordinator.stopAll()
            return
        }

        let stateA = await execA.state
        let stateB = await execB.state
        #expect(stateA == .running, "Route A must reach running state")
        #expect(stateB == .running, "Route B must reach running state")
        #expect(await runtime.activeExecutorCount == 2, "AudioRuntime must manage 2 active executors mixing into same destination")

        try? await Task.sleep(for: .seconds(1))

        let readingA = execA.currentMeterReading()
        let readingB = execB.currentMeterReading()
        print("Mix-in source A: callbacks=\(readingA.callbackCount), peak=\(readingA.peakLinear)")
        print("Mix-in source B: callbacks=\(readingB.callbackCount), peak=\(readingB.peakLinear)")

        await coordinator.stopAll()
        #expect(await runtime.activeExecutorCount == 0, "All executors must be stopped after teardown")
    }
}
