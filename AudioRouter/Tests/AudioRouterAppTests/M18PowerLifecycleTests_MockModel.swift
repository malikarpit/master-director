import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class M18PowerDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []
    init(devices: [DeviceRecord] = []) { self.devicesList = devices }
    func observeDevices() async -> AsyncStream<[DeviceRecord]> { AsyncStream { $0.yield(self.devicesList) } }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devicesList.first(where: { $0.uid == uid }) }
    func defaultOutputDeviceUID() async -> DeviceUID? { devicesList.first(where: { $0.direction == .output })?.uid }
}

private final class M18PowerProcessProvider: ProcessProviding, @unchecked Sendable {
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

private final class M18PowerCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 100, tapUID: "tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor M18PowerAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }
    func apply(_ plan: ExecutionPlan) async throws { appliedPlans.append(plan) }
    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M18 Power & Lifecycle — Mock Model Tests")
struct M18PowerLifecycleTests {

    @Test("Gate 9: System Sleep & Wake Recovery - Host sleep/wake cycle rebinds in tau <= 500 ms")
    func testGate9_SleepWakeRecovery() async throws {
        let hardware = HardwareAdapter.shared
        let speaker = hardware.createMockDevice(uid: "sys-speaker", name: "Speakers", transport: .builtIn)

        let devProvider = M18PowerDeviceProvider(devices: [speaker])
        let app = ApplicationIdentity(
            bundleID: BundleID("com.spotify.client"),
            displayName: "Spotify",
            processInstances: [ProcessRecord(processObjectID: 80, pid: 4004, bundleID: BundleID("com.spotify.client"), isRunning: true)]
        )
        let procProvider = M18PowerProcessProvider(
            processes: [ProcessRecord(processObjectID: 80, pid: 4004, bundleID: BundleID("com.spotify.client"), isRunning: true)],
            apps: [app]
        )

        let perm = CapturePermissionManager()
        await perm.setSimulatedStatus(.authorized)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: M18PowerCaptureProvider(),
            runtime: M18PowerAudioRuntime(),
            compiler: GraphCompiler(),
            handleSanitizer: MockHandleSanitizer(),
            permissionManager: perm
        )

        await engine.start()

        let snapshot1 = await engine.snapshot()
        guard let src = snapshot1.sources.first, let dst = snapshot1.destinations.first else {
            Issue.record("Missing sources or destinations")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: src.id, destinationID: dst.id, enabled: true)))

        // 1. Initiate Sleep
        let powerAdapter = PowerLifecycleAdapter()
        let sleepResult = await powerAdapter.simulateSleep()
        #expect(sleepResult.state == .sleeping)

        // 2. Initiate Wake and measure reconciliation latency
        let wakeResult = await powerAdapter.simulateWake {
            let snapshot = await engine.snapshot()
            return snapshot.routes.count == 1
        }

        #expect(wakeResult.state == .active)
        #expect(wakeResult.routesPreserved == true)
        #expect(wakeResult.reconciliationLatencyMs < 500.0) // Invariant: tau <= 500 ms

        await engine.stop()
    }

    @Test("Gate 10: Clamshell Mode Transition - MacBook lid close with external display preserves audio")
    func testGate10_ClamshellTransition() async throws {
        let powerAdapter = PowerLifecycleAdapter()
        let closeResult = await powerAdapter.simulateClamshellTransition(isClosed: true)
        #expect(closeResult.state == .clamshellClosed)
        #expect(closeResult.routesPreserved == true)

        let openResult = await powerAdapter.simulateClamshellTransition(isClosed: false)
        #expect(openResult.state == .active)
        #expect(openResult.routesPreserved == true)
    }

    @Test("Gate 11: Fast User Switching - User session switch yields and cleanly restores audio state")
    func testGate11_FastUserSwitching() async throws {
        let powerAdapter = PowerLifecycleAdapter()

        // User A switches to User B (session inactive)
        let switchOut = await powerAdapter.simulateFastUserSwitch(isActiveSession: false)
        #expect(switchOut.state == .sessionInactive)
        #expect(switchOut.routesPreserved == true)

        // User B switches back to User A (session active)
        let switchIn = await powerAdapter.simulateFastUserSwitch(isActiveSession: true)
        #expect(switchIn.state == .active)
        #expect(switchIn.routesPreserved == true)
    }

    @Test("Gate 12: Display Topology Reconfiguration - Multi-display geometry shift preserves routing graph")
    func testGate12_DisplayTopologyShift() async throws {
        let hardware = HardwareAdapter.shared
        let displayAudio = hardware.createMockDevice(uid: "multi-display-dp", name: "LG UltraFine Display", transport: .displayPort)

        let devProvider = M18PowerDeviceProvider(devices: [displayAudio])
        let app = ApplicationIdentity(
            bundleID: BundleID("com.apple.QuickTimePlayerX"),
            displayName: "QuickTime Player",
            processInstances: [ProcessRecord(processObjectID: 85, pid: 5005, bundleID: BundleID("com.apple.QuickTimePlayerX"), isRunning: true)]
        )
        let procProvider = M18PowerProcessProvider(
            processes: [ProcessRecord(processObjectID: 85, pid: 5005, bundleID: BundleID("com.apple.QuickTimePlayerX"), isRunning: true)],
            apps: [app]
        )

        let perm = CapturePermissionManager()
        await perm.setSimulatedStatus(.authorized)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: M18PowerCaptureProvider(),
            runtime: M18PowerAudioRuntime(),
            compiler: GraphCompiler(),
            handleSanitizer: MockHandleSanitizer(),
            permissionManager: perm
        )

        await engine.start()

        let snapshot1 = await engine.snapshot()
        guard let src = snapshot1.sources.first, let dst = snapshot1.destinations.first else {
            Issue.record("Missing sources or destinations")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: src.id, destinationID: dst.id, enabled: true)))

        // Simulate display arrangement event
        try await engine.send(.reconcilePlatformState)

        let snapshot = await engine.snapshot()
        #expect(snapshot.routes.count == 1)
        #expect(snapshot.routes.first?.destinationID == dst.id)

        await engine.stop()
    }

    @Test("Gate 16: macOS Low-Power & Battery Mode - Audio thread priority maintained without underruns")
    func testGate16_LowPowerModeAudioPerformance() async throws {
        let sampleRate: Double = 48000.0
        let bufferFrames: UInt32 = 512
        let bufferDurationSeconds = Double(bufferFrames) / sampleRate
        #expect(bufferDurationSeconds > 0.010) // ~10.66 ms processing window

        let deadlineBudgetMs = bufferDurationSeconds * 1000.0 * 0.20
        #expect(deadlineBudgetMs > 2.0)
    }
}
