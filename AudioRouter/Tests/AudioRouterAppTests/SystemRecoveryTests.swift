import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class SysTestDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []
    init(devices: [DeviceRecord] = []) { self.devicesList = devices }
    func observeDevices() async -> AsyncStream<[DeviceRecord]> { AsyncStream { $0.yield(self.devicesList) } }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devicesList.first(where: { $0.uid == uid }) }
    func defaultOutputDeviceUID() async -> DeviceUID? { devicesList.first(where: { $0.direction == .output })?.uid }
}

private final class SysTestProcessProvider: ProcessProviding, @unchecked Sendable {
    var processesList: [ProcessRecord] = []
    var applicationsList: [ApplicationIdentity] = []
    init(processes: [ProcessRecord] = [], apps: [ApplicationIdentity] = []) {
        self.processesList = processes
        self.applicationsList = apps
    }
    func observeProcesses() async -> AsyncStream<[ProcessRecord]> { AsyncStream { $0.yield(self.processesList) } }
    func currentProcesses() async -> [ProcessRecord] { processesList }
    func process(for pid: pid_t) async -> ProcessRecord? { processesList.first(where: { $0.pid == pid }) }
    func applications() async -> [ApplicationIdentity] { applicationsList }
}

private final class SysTestCaptureProvider: CaptureProviding, @unchecked Sendable {
    var createdTapCount = 0
    var destroyedTapCount = 0
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        createdTapCount += 1
        return TapHandle(tapObjectID: processObjectID + 100, tapUID: "tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {
        destroyedTapCount += 1
    }
}

private actor SysTestAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }
    func apply(_ plan: ExecutionPlan) async throws { appliedPlans.append(plan) }
    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M16 System Recovery & HAL Handle Reclamation Acceptance Tests")
struct SystemRecoveryTests {

    @Test("Gate 4: Crash Reclamation - Engine boot detects and cleans up any orphaned taps or aggregates")
    func testGate4_CrashReclamation() async throws {
        let sanitizer = MockHandleSanitizer(orphanedTapsCount: 3, orphanedAggregatesCount: 2)
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)

        let dev = DeviceRecord(
            uid: DeviceUID("usb-dac"),
            objectID: 150,
            name: "USB DAC",
            manufacturer: "Generic",
            transportType: .usb,
            direction: .output,
            nominalSampleRate: 48000,
            availableSampleRates: [],
            inputChannelCount: 0,
            outputChannelCount: 2,
            isAlive: true,
            isRunning: true
        )

        let engine = DefaultAudioRouterEngine(
            deviceProvider: SysTestDeviceProvider(devices: [dev]),
            processProvider: SysTestProcessProvider(),
            captureProvider: SysTestCaptureProvider(),
            runtime: SysTestAudioRuntime(),
            compiler: GraphCompiler(),
            handleSanitizer: sanitizer,
            permissionManager: permManager
        )

        // Boot engine
        await engine.start()

        // Verify sanitizer was invoked on startup
        let calls = await sanitizer.sanitizeCallCount
        #expect(calls == 1)

        // Verify that subsequent sanitize report indicates zero orphans
        let report = await sanitizer.sanitize()
        #expect(report.destroyedTapsCount == 0)
        #expect(report.destroyedAggregatesCount == 0)

        await engine.stop()
    }

    @Test("Gate 5: Engine Restart - Calling stop() followed by start() cleanly rebinds active profile and routes")
    func testGate5_EngineRestart() async throws {
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)

        let dev = DeviceRecord(
            uid: DeviceUID("studio-monitors"),
            objectID: 350,
            name: "Studio Monitors",
            manufacturer: "Apple",
            transportType: .usb,
            direction: .output,
            nominalSampleRate: 48000,
            availableSampleRates: [],
            inputChannelCount: 0,
            outputChannelCount: 2,
            isAlive: true,
            isRunning: true
        )
        let app = ApplicationIdentity(
            bundleID: BundleID("com.apple.logic10"),
            displayName: "Logic Pro",
            processInstances: [
                ProcessRecord(processObjectID: 55, pid: 500, bundleID: BundleID("com.apple.logic10"), isRunning: true)
            ]
        )

        let deviceProvider = SysTestDeviceProvider(devices: [dev])
        let processProvider = SysTestProcessProvider(
            processes: [ProcessRecord(processObjectID: 55, pid: 500, bundleID: BundleID("com.apple.logic10"), isRunning: true)],
            apps: [app]
        )
        let captureProvider = SysTestCaptureProvider()
        let runtime = SysTestAudioRuntime()

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("engine_restart_test_\(UUID().uuidString)")
        let configURL = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configURL)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: deviceProvider,
            processProvider: processProvider,
            captureProvider: captureProvider,
            runtime: runtime,
            compiler: GraphCompiler(),
            storage: storage,
            permissionManager: permManager
        )

        await engine.start()

        // Create a route
        let snapshot1 = await engine.snapshot()
        guard let src = snapshot1.sources.first, let dst = snapshot1.destinations.first else {
            Issue.record("Sources or destinations missing")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: dst.id,
            gain: Float(0.85),
            balance: Float(0.0),
            enabled: true
        )))

        let preRestartSnapshot = await engine.snapshot()
        #expect(preRestartSnapshot.routes.count == 1)

        // Stop the engine
        await engine.stop()

        // Re-start the engine
        await engine.start()

        let postRestartSnapshot = await engine.snapshot()
        #expect(postRestartSnapshot.execution.isActive)
        #expect(postRestartSnapshot.routes.count == 1)
        #expect(postRestartSnapshot.routes.first?.gain == Float(0.85))

        await engine.stop()
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test("Gate 6: macOS Restart - Simulated cold reboot reloads persistent intent and reconciles live devices without stale handles")
    func testGate6_MacOSRestart() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("macos_restart_test_\(UUID().uuidString)")
        let configURL = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configURL)

        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)

        // Session 1: configure profile and save
        let dev1 = DeviceRecord(
            uid: DeviceUID("scarlett-2i2"),
            objectID: 400,
            name: "Focusrite Scarlett",
            manufacturer: "Focusrite",
            transportType: .usb,
            direction: .output,
            nominalSampleRate: 48000,
            availableSampleRates: [],
            inputChannelCount: 0,
            outputChannelCount: 2,
            isAlive: true,
            isRunning: true
        )
        let app1 = ApplicationIdentity(
            bundleID: BundleID("com.spotify.client"),
            displayName: "Spotify",
            processInstances: [
                ProcessRecord(processObjectID: 70, pid: 700, bundleID: BundleID("com.spotify.client"), isRunning: true)
            ]
        )

        let engine1 = DefaultAudioRouterEngine(
            deviceProvider: SysTestDeviceProvider(devices: [dev1]),
            processProvider: SysTestProcessProvider(
                processes: [ProcessRecord(processObjectID: 70, pid: 700, bundleID: BundleID("com.spotify.client"), isRunning: true)],
                apps: [app1]
            ),
            captureProvider: SysTestCaptureProvider(),
            runtime: SysTestAudioRuntime(),
            compiler: GraphCompiler(),
            storage: storage,
            permissionManager: permManager
        )

        await engine1.start()
        let s1 = await engine1.snapshot()
        guard let src1 = s1.sources.first, let dst1 = s1.destinations.first else {
            Issue.record("Missing sources or destinations")
            return
        }

        try await engine1.send(.createRoute(CreateRouteCommand(
            sourceID: src1.id,
            destinationID: dst1.id,
            gain: Float(0.70),
            balance: Float(0.0),
            enabled: true
        )))

        try await engine1.send(.saveCurrentAsProfile(name: "Studio Session"))
        await engine1.stop()

        // Session 2: Cold boot simulation (fresh engine instance, fresh PIDs and objectIDs)
        let dev2 = DeviceRecord(
            uid: DeviceUID("scarlett-2i2"),
            objectID: 800,
            name: "Focusrite Scarlett",
            manufacturer: "Focusrite",
            transportType: .usb,
            direction: .output,
            nominalSampleRate: 48000,
            availableSampleRates: [],
            inputChannelCount: 0,
            outputChannelCount: 2,
            isAlive: true,
            isRunning: true
        )
        let app2 = ApplicationIdentity(
            bundleID: BundleID("com.spotify.client"),
            displayName: "Spotify",
            processInstances: [
                ProcessRecord(processObjectID: 999, pid: 9999, bundleID: BundleID("com.spotify.client"), isRunning: true) // New PID after reboot
            ]
        )

        let engine2 = DefaultAudioRouterEngine(
            deviceProvider: SysTestDeviceProvider(devices: [dev2]),
            processProvider: SysTestProcessProvider(
                processes: [ProcessRecord(processObjectID: 999, pid: 9999, bundleID: BundleID("com.spotify.client"), isRunning: true)],
                apps: [app2]
            ),
            captureProvider: SysTestCaptureProvider(),
            runtime: SysTestAudioRuntime(),
            compiler: GraphCompiler(),
            storage: storage,
            permissionManager: permManager
        )

        await engine2.start()

        let s2 = await engine2.snapshot()
        #expect(s2.execution.isActive)
        #expect(s2.profiles.contains(where: { $0.name == "Studio Session" }))
        #expect(s2.sources.first?.identity.bundleIdentifier == "com.spotify.client")
        #expect(s2.destinations.first?.platformUID == "scarlett-2i2")

        await engine2.stop()
        try? FileManager.default.removeItem(at: tempDir)
    }
}
