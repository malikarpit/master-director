import Testing
import Foundation
import CoreAudio
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Real 1→N Fan-Out CoreAudio Routing Integration Tests", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct RealRouting1toNTests {

    @Test("Real 1→2 Fan-Out: Single Source Streams to Multiple Live Hardware Endpoints")
    func testReal1to2FanOutExecution() async throws {
        let permManager = CapturePermissionManager()
        guard await permManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission not granted. Cannot run live fan-out test.")
            return
        }

        let devReg = CoreAudioDeviceRegistry()
        let devices = await devReg.currentDevices()
        let outputDevices = devices.filter { $0.direction == .output && $0.isAlive && $0.outputChannelCount >= 2 }

        guard outputDevices.count >= 2 else {
            Issue.record("1→N fan-out requires >= 2 physical output devices. Found \(outputDevices.count). Cannot run live multi-device test.")
            return
        }

        let devA = outputDevices[0]
        let devB = outputDevices[1]
        print("Using output devices for 1→N fan-out: [\(devA.name)] and [\(devB.name)]")

        let procReg = CoreAudioProcessRegistry()
        let processes = await procReg.currentProcesses()
        guard let targetProc = processes.first(where: { $0.isRunning && $0.bundleID != nil }) ?? processes.first(where: { $0.bundleID != nil }) else {
            Issue.record("No audio process found. Cannot run live fan-out test.")
            return
        }

        let source = SourceEndpoint(
            bundleID: targetProc.bundleID!,
            processObjectID: targetProc.processObjectID,
            displayName: targetProc.bundleID!.rawValue
        )

        let destA = DestinationEndpoint(deviceUID: devA.uid, displayName: devA.name)
        let destB = DestinationEndpoint(deviceUID: devB.uid, displayName: devB.name)

        let routeA = Route(
            source: source,
            destination: destA,
            configuration: RouteConfiguration(gain: 0.8, isMuted: false),
            desiredState: .active
        )
        let routeB = Route(
            source: source,
            destination: destB,
            configuration: RouteConfiguration(gain: 0.5, isMuted: false),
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
            Issue.record("Both fan-out routes must have active NativeRouteExecutors")
            await coordinator.stopAll()
            return
        }

        let stateA = await execA.state
        let stateB = await execB.state
        #expect(stateA == .running, "Route A must reach running state")
        #expect(stateB == .running, "Route B must reach running state")
        #expect(await runtime.activeExecutorCount == 2, "AudioRuntime must have 2 concurrent executors")

        try? await Task.sleep(for: .seconds(1))

        let readingA = execA.currentMeterReading()
        let readingB = execB.currentMeterReading()
        print("Fan-out A (\(devA.name)): callbacks=\(readingA.callbackCount), peak=\(readingA.peakLinear)")
        print("Fan-out B (\(devB.name)): callbacks=\(readingB.callbackCount), peak=\(readingB.peakLinear)")

        // Both executors have independent atomic volume parameters
        #expect(execA.atomicParameters.current().gain == 0.8)
        #expect(execB.atomicParameters.current().gain == 0.5)

        await coordinator.stopAll()
        #expect(await runtime.activeExecutorCount == 0, "All executors must be stopped after teardown")
    }
}
