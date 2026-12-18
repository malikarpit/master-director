import Testing
import Foundation
import CoreAudio
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("FirstRoute Integration Test", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct FirstRouteIntegrationTest {

    @Test("End-to-end device discovery and graph pipeline")
    func testEndToEndPipeline() async throws {
        // 1. Discover physical devices
        let deviceRegistry = CoreAudioDeviceRegistry()
        let devices = await deviceRegistry.currentDevices()
        #expect(!devices.isEmpty, "Device registry must find at least one device")

        guard let speaker = devices.first(where: { $0.uid.rawValue == "BuiltInSpeakerDevice" }) ?? devices.first(where: { $0.direction == .output && $0.outputChannelCount >= 2 }) else {
            Issue.record("No stereo output device found")
            return
        }
        #expect(speaker.outputChannelCount >= 2)

        // 2. Discover processes
        let processRegistry = CoreAudioProcessRegistry()
        let processes = await processRegistry.currentProcesses()
        print("Discovered \(processes.count) Core Audio process objects")

        // Process taps require the user's Screen & System Audio Recording grant.
        // This is an external TCC precondition, so retain the discovery/compiler
        // coverage on unprovisioned machines and exercise the real route only
        // when macOS confirms authorization.
        let permissionManager = CapturePermissionManager()
        guard await permissionManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission is not granted; cannot execute live route pipeline.")
            return
        }

        // 3. Build canonical graph
        let dest = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)

        if let runningProcess = processes.first(where: { $0.isRunning && $0.bundleID != nil }) {
            let bundleID = runningProcess.bundleID!
            print("Found live running audio process: \(bundleID.rawValue) (PID: \(runningProcess.pid))")

            let source = SourceEndpoint(
                bundleID: bundleID,
                processObjectID: runningProcess.processObjectID,
                displayName: bundleID.rawValue
            )
            let route = Route(
                source: source,
                destination: dest,
                configuration: RouteConfiguration(gain: 1.0, isMuted: false, muteSource: false),
                desiredState: .active
            )
            // 4. Initialize engine components
            let eventBus = EventBus()
            let tapMgr = ProcessTapManager(permissionManager: permissionManager)
            let aggMgr = AggregateDeviceManager()
            let runtime = AudioRuntime(tapManager: tapMgr, aggregateManager: aggMgr, eventBus: eventBus)
            let compiler = GraphCompiler()
            let coordinator = GraphCoordinator(
                compiler: compiler,
                runtime: runtime,
                deviceProvider: deviceRegistry,
                processProvider: processRegistry,
                eventBus: eventBus
            )

            // 5. Apply graph
            try await coordinator.applyGraph(routes: [route])

            guard let executor = await runtime.executor(for: route.id) as? NativeRouteExecutor else {
                Issue.record("The compiled route did not create an executor")
                await coordinator.stopAll()
                return
            }

            let state = await executor.state
            print("Live route executor state: \(state)")
            guard state == .running else {
                Issue.record("Route executor did not enter the running state")
                await coordinator.stopAll()
                return
            }

            // Observe engine callbacks. If the target process is actively rendering
            // audio, callbacks and frames will flow immediately. If the process is
            // running but currently idle/silent, callbacks will be 0 until it renders.
            try? await Task.sleep(for: .seconds(1))
            let reading = executor.currentMeterReading()
            print("Observed callbacks: \(reading.callbackCount), frames: \(reading.framesProcessed), peak: \(reading.peakLinear)")
            if reading.callbackCount > 0 {
                #expect(reading.framesProcessed > 0)
            } else {
                print("Notice: Target process \(bundleID.rawValue) is currently idle (no active audio frames rendered during 1s test window). Pipeline is fully active in running state.")
            }

            // 6. Clean teardown
            await coordinator.stopAll()
            #expect(await runtime.activeExecutorCount == 0)
        } else {
            print("Notice: No actively running audio processes found during test run. Validating compilation against dormant process if available.")
            if let firstProc = processes.first, let bundleID = firstProc.bundleID {
                let source = SourceEndpoint(bundleID: bundleID, processObjectID: firstProc.processObjectID, displayName: bundleID.rawValue)
                let route = Route(source: source, destination: dest)
                let compiler = GraphCompiler()
                let plan = try await compiler.compile(routes: [route], deviceProvider: deviceRegistry, processProvider: processRegistry)
                #expect(plan.routes.count == 1)
            }
        }
    }
}
