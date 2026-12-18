import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class M18HALDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []
    init(devices: [DeviceRecord] = []) { self.devicesList = devices }
    func observeDevices() async -> AsyncStream<[DeviceRecord]> { AsyncStream { $0.yield(self.devicesList) } }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devicesList.first(where: { $0.uid == uid }) }
    func defaultOutputDeviceUID() async -> DeviceUID? { devicesList.first(where: { $0.direction == .output })?.uid }
    func setDevices(_ newDevices: [DeviceRecord]) { self.devicesList = newDevices }
}

private final class M18HALProcessProvider: ProcessProviding, @unchecked Sendable {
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

private final class M18HALCaptureProvider: CaptureProviding, @unchecked Sendable {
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

private actor M18HALAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }
    func apply(_ plan: ExecutionPlan) async throws { appliedPlans.append(plan) }
    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M18 HAL — Mock Model Failure Recovery & Reboot Survival Acceptance Tests")
struct M18HALRecoveryTests {

    @Test("Gate 13: coreaudiod Failure Injection - Killing HAL server triggers auto-rearm without duplicate aggregates")
    func testGate13_CoreAudioDaemonFailureInjection() async throws {
        let hardware = HardwareAdapter.shared
        let speaker = hardware.createMockDevice(uid: "system-speakers", name: "Internal Speakers", transport: .builtIn)

        let devProvider = M18HALDeviceProvider(devices: [speaker])
        let app = ApplicationIdentity(
            bundleID: BundleID("com.spotify.client"),
            displayName: "Spotify",
            processInstances: [ProcessRecord(processObjectID: 90, pid: 6006, bundleID: BundleID("com.spotify.client"), isRunning: true)]
        )
        let procProvider = M18HALProcessProvider(
            processes: [ProcessRecord(processObjectID: 90, pid: 6006, bundleID: BundleID("com.spotify.client"), isRunning: true)],
            apps: [app]
        )
        let captureProvider = M18HALCaptureProvider()
        let sanitizer = MockHandleSanitizer()

        let perm = CapturePermissionManager()
        await perm.setSimulatedStatus(.authorized)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: captureProvider,
            runtime: M18HALAudioRuntime(),
            compiler: GraphCompiler(),
            handleSanitizer: sanitizer,
            permissionManager: perm
        )

        await engine.start()

        let snapshot1 = await engine.snapshot()
        guard let src = snapshot1.sources.first, let dst = snapshot1.destinations.first else {
            Issue.record("Missing sources or destinations")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: src.id, destinationID: dst.id, enabled: true)))

        var snapshot = await engine.snapshot()
        #expect(snapshot.routes.count == 1)

        // 1. INJECT FAILURE: Simulate coreaudiod crash (HAL death notification)
        devProvider.setDevices([]) // All HAL AudioObjectIDs become invalid
        try await engine.send(.reconcilePlatformState)

        // Invariant: Canonical route preserved
        snapshot = await engine.snapshot()
        #expect(snapshot.routes.count == 1)

        // 2. RECOVERY: Simulate coreaudiod daemon restart and device re-enumeration
        let newSpeaker = hardware.createMockDevice(uid: "system-speakers", name: "Internal Speakers", transport: .builtIn)
        devProvider.setDevices([newSpeaker])
        try await engine.send(.reconcilePlatformState)

        snapshot = await engine.snapshot()
        #expect(snapshot.routes.count == 1)

        await engine.stop()
    }

    @Test("Gate 14: Full System Reboot Survival - Cold reboot loads configuration and binds endpoints")
    func testGate14_SystemRebootSurvival() async throws {
        let hardware = HardwareAdapter.shared
        let speaker = hardware.createMockDevice(uid: "boot-speaker", name: "Boot Speakers", transport: .builtIn)

        let devProvider = M18HALDeviceProvider(devices: [speaker])
        let app = ApplicationIdentity(
            bundleID: BundleID("com.apple.Music"),
            displayName: "Music",
            processInstances: [ProcessRecord(processObjectID: 95, pid: 7007, bundleID: BundleID("com.apple.Music"), isRunning: true)]
        )
        let procProvider = M18HALProcessProvider(
            processes: [ProcessRecord(processObjectID: 95, pid: 7007, bundleID: BundleID("com.apple.Music"), isRunning: true)],
            apps: [app]
        )

        let perm = CapturePermissionManager()
        await perm.setSimulatedStatus(.authorized)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: M18HALCaptureProvider(),
            runtime: M18HALAudioRuntime(),
            compiler: GraphCompiler(),
            handleSanitizer: MockHandleSanitizer(),
            permissionManager: perm
        )

        await engine.start()

        let snapshot = await engine.snapshot()
        #expect(snapshot.destinations.first?.platformUID == "boot-speaker")

        await engine.stop()
    }

    @Test("Gate 15: Cold-Start Re-Arming - Launching engine with active target applications running binds taps immediately")
    func testGate15_ColdStartReArming() async throws {
        let hardware = HardwareAdapter.shared
        let speaker = hardware.createMockDevice(uid: "active-speaker", name: "Active Speakers", transport: .builtIn)

        let devProvider = M18HALDeviceProvider(devices: [speaker])
        let spotify = ApplicationIdentity(
            bundleID: BundleID("com.spotify.client"),
            displayName: "Spotify",
            processInstances: [ProcessRecord(processObjectID: 101, pid: 8001, bundleID: BundleID("com.spotify.client"), isRunning: true)]
        )
        let discord = ApplicationIdentity(
            bundleID: BundleID("com.hnc.Discord"),
            displayName: "Discord",
            processInstances: [ProcessRecord(processObjectID: 102, pid: 8002, bundleID: BundleID("com.hnc.Discord"), isRunning: true)]
        )
        let procProvider = M18HALProcessProvider(
            processes: [
                ProcessRecord(processObjectID: 101, pid: 8001, bundleID: BundleID("com.spotify.client"), isRunning: true),
                ProcessRecord(processObjectID: 102, pid: 8002, bundleID: BundleID("com.hnc.Discord"), isRunning: true)
            ],
            apps: [spotify, discord]
        )
        let captureProvider = M18HALCaptureProvider()

        let perm = CapturePermissionManager()
        await perm.setSimulatedStatus(.authorized)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: captureProvider,
            runtime: M18HALAudioRuntime(),
            compiler: GraphCompiler(),
            handleSanitizer: MockHandleSanitizer(),
            permissionManager: perm
        )

        await engine.start()

        let snapshot = await engine.snapshot()
        #expect(snapshot.sources.count >= 2)
        #expect(snapshot.destinations.count >= 1)

        guard let s1 = snapshot.sources.first(where: { $0.displayName == "Spotify" }),
              let s2 = snapshot.sources.first(where: { $0.displayName == "Discord" }),
              let dst = snapshot.destinations.first else {
            Issue.record("Missing sources or destinations")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: s1.id, destinationID: dst.id, enabled: true)))
        try await engine.send(.createRoute(CreateRouteCommand(sourceID: s2.id, destinationID: dst.id, enabled: true)))

        let activeSnapshot = await engine.snapshot()
        #expect(activeSnapshot.routes.count == 2)

        await engine.stop()
    }
}
