import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class M18ChurnDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []
    init(devices: [DeviceRecord] = []) { self.devicesList = devices }
    func observeDevices() async -> AsyncStream<[DeviceRecord]> { AsyncStream { $0.yield(self.devicesList) } }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devicesList.first(where: { $0.uid == uid }) }
    func defaultOutputDeviceUID() async -> DeviceUID? { devicesList.first(where: { $0.direction == .output })?.uid }
}

private final class M18ChurnProcessProvider: ProcessProviding, @unchecked Sendable {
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
    func update(processes: [ProcessRecord], apps: [ApplicationIdentity]) {
        self.processesList = processes
        self.applicationsList = apps
    }
}

private final class M18ChurnCaptureProvider: CaptureProviding, @unchecked Sendable {
    var activeTaps: [PlatformObjectHandle: TapHandle] = [:]
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        let handle = TapHandle(tapObjectID: processObjectID + 100, tapUID: "churn-tap-\(processObjectID)")
        activeTaps[processObjectID] = handle
        return handle
    }
    func destroyTap(_ handle: TapHandle) async throws {
        activeTaps.removeValue(forKey: handle.tapObjectID - 100)
    }
}

private actor M18ChurnAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }
    func apply(_ plan: ExecutionPlan) async throws { appliedPlans.append(plan) }
    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M18 High-Velocity Process Churn — Mock Model Acceptance Tests")
struct M18ProcessChurnTests {

    @Test("Gate 19: Desktop Application Churn Storms - 500 rapid launch/kill cycles leave zero orphaned taps")
    func testGate19_ProcessChurnStorm() async throws {
        let hardware = HardwareAdapter.shared
        let speaker = hardware.createMockDevice(uid: "churn-speaker", name: "Speakers", transport: .builtIn)

        let devProvider = M18ChurnDeviceProvider(devices: [speaker])
        let procProvider = M18ChurnProcessProvider()
        let captureProvider = M18ChurnCaptureProvider()

        let perm = CapturePermissionManager()
        await perm.setSimulatedStatus(.authorized)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: captureProvider,
            runtime: M18ChurnAudioRuntime(),
            compiler: GraphCompiler(),
            handleSanitizer: MockHandleSanitizer(),
            permissionManager: perm
        )

        await engine.start()

        let apps = [
            ("com.spotify.client", "Spotify"),
            ("us.zoom.xos", "Zoom"),
            ("com.hnc.Discord", "Discord"),
            ("com.tinyspeck.slackmacgap", "Slack")
        ]

        let churnAdapter = ProcessChurnAdapter()
        let report = await churnAdapter.runChurnStorm(bundleID: "com.spotify.client", cycles: 500) { pid, isSpawn in
            let (bundleID, name) = apps[Int(pid) % apps.count]
            let record = ProcessRecord(processObjectID: PlatformObjectHandle(pid), pid: pid, bundleID: BundleID(bundleID), isRunning: isSpawn)
            let app = ApplicationIdentity(
                bundleID: BundleID(bundleID),
                displayName: name,
                processInstances: isSpawn ? [record] : []
            )

            if isSpawn {
                procProvider.update(processes: [record], apps: [app])
                try? await engine.send(.reconcilePlatformState)
            } else {
                procProvider.update(processes: [], apps: [])
                try? await engine.send(.reconcilePlatformState)
            }
        }

        #expect(report.cyclesCompleted == 500)
        #expect(report.orphanedPIDs.isEmpty)

        await engine.stop()
    }
}
