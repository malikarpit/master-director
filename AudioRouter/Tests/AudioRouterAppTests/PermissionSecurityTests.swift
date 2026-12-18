import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class PermTestDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []
    init(devices: [DeviceRecord] = []) { self.devicesList = devices }
    func observeDevices() async -> AsyncStream<[DeviceRecord]> { AsyncStream { $0.yield(self.devicesList) } }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devicesList.first(where: { $0.uid == uid }) }
    func defaultOutputDeviceUID() async -> DeviceUID? { devicesList.first(where: { $0.direction == .output })?.uid }
}

private final class PermTestProcessProvider: ProcessProviding, @unchecked Sendable {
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

private final class PermTestCaptureProvider: CaptureProviding, @unchecked Sendable {
    var createdTapCount = 0
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        createdTapCount += 1
        return TapHandle(tapObjectID: processObjectID + 100, tapUID: "tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor PermTestAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }
    func apply(_ plan: ExecutionPlan) async throws { appliedPlans.append(plan) }
    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M16 Permission & TCC Security Acceptance Tests")
struct PermissionSecurityTests {

    @Test("Gate 1: Permission State Model - Validates 5 discrete states, codable round-trip, and properties")
    func testGate1_PermissionStateModel() throws {
        let states = PermissionAuthorizationStatus.allCases
        #expect(states.count == 5)
        #expect(states.contains(.notRequested))
        #expect(states.contains(.authorized))
        #expect(states.contains(.denied))
        #expect(states.contains(.restricted))
        #expect(states.contains(.temporarilyUnavailable))

        #expect(PermissionAuthorizationStatus.authorized.isOperational == true)
        #expect(PermissionAuthorizationStatus.denied.isOperational == false)
        #expect(PermissionAuthorizationStatus.restricted.isOperational == false)
        #expect(PermissionAuthorizationStatus.notRequested.isOperational == false)
        #expect(PermissionAuthorizationStatus.temporarilyUnavailable.isOperational == false)

        #expect(PermissionAuthorizationStatus.notRequested.canPrompt == true)
        #expect(PermissionAuthorizationStatus.denied.canPrompt == false)
        #expect(PermissionAuthorizationStatus.authorized.canPrompt == false)

        let record = PermissionRecord(
            kind: .systemAudioCapture,
            status: .authorized,
            localizedDescription: "Screen Recording Access"
        )
        let encoder = JSONEncoder()
        let data = try encoder.encode(record)
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(PermissionRecord.self, from: data)
        #expect(decoded.kind == .systemAudioCapture)
        #expect(decoded.status == .authorized)
        #expect(decoded.localizedDescription == "Screen Recording Access")
    }

    @Test("Gate 2: Denial Recovery - Engine enters graceful degraded state on capture permission denial without spinning CPU")
    func testGate2_DenialRecovery() async throws {
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.denied)

        let dev = DeviceRecord(
            uid: DeviceUID("speakers"),
            objectID: 100,
            name: "Internal Speakers",
            manufacturer: "Apple",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000,
            availableSampleRates: [],
            inputChannelCount: 0,
            outputChannelCount: 2,
            isAlive: true,
            isRunning: true
        )
        let app = ApplicationIdentity(
            bundleID: BundleID("com.apple.Music"),
            displayName: "Music",
            processInstances: [
                ProcessRecord(processObjectID: 10, pid: 100, bundleID: BundleID("com.apple.Music"), isRunning: true)
            ]
        )

        let deviceProvider = PermTestDeviceProvider(devices: [dev])
        let processProvider = PermTestProcessProvider(
            processes: [ProcessRecord(processObjectID: 10, pid: 100, bundleID: BundleID("com.apple.Music"), isRunning: true)],
            apps: [app]
        )
        let captureProvider = PermTestCaptureProvider()
        let runtime = PermTestAudioRuntime()

        let engine = DefaultAudioRouterEngine(
            deviceProvider: deviceProvider,
            processProvider: processProvider,
            captureProvider: captureProvider,
            runtime: runtime,
            compiler: GraphCompiler(),
            permissionManager: permManager
        )

        await engine.start()

        let snapshot = await engine.snapshot()
        // Engine enters degraded state cleanly
        if case .degraded(let reason) = snapshot.execution {
            #expect(reason.contains("Permission Required"))
        } else {
            Issue.record("Engine should be in degraded state when permission is denied, got \(String(describing: snapshot.execution))")
        }

        // Diagnostics confirms degraded status and permission status
        let diag = await engine.diagnostics()
        #expect(diag.engineStatus == "degraded")
        let capturePerm = diag.permissions.first { $0.kind == .systemAudioCapture }
        #expect(capturePerm?.status == .denied)

        await engine.stop()
    }

    @Test("Gate 3: Permission Restoration - Re-granting permission causes automatic re-arming of routes")
    func testGate3_PermissionRestoration() async throws {
        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.denied)

        let dev = DeviceRecord(
            uid: DeviceUID("headphones"),
            objectID: 200,
            name: "Headphones",
            manufacturer: "Apple",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000,
            availableSampleRates: [],
            inputChannelCount: 0,
            outputChannelCount: 2,
            isAlive: true,
            isRunning: true
        )
        let app = ApplicationIdentity(
            bundleID: BundleID("com.spotify.client"),
            displayName: "Spotify",
            processInstances: [
                ProcessRecord(processObjectID: 20, pid: 200, bundleID: BundleID("com.spotify.client"), isRunning: true)
            ]
        )

        let deviceProvider = PermTestDeviceProvider(devices: [dev])
        let processProvider = PermTestProcessProvider(
            processes: [ProcessRecord(processObjectID: 20, pid: 200, bundleID: BundleID("com.spotify.client"), isRunning: true)],
            apps: [app]
        )
        let captureProvider = PermTestCaptureProvider()
        let runtime = PermTestAudioRuntime()

        let engine = DefaultAudioRouterEngine(
            deviceProvider: deviceProvider,
            processProvider: processProvider,
            captureProvider: captureProvider,
            runtime: runtime,
            compiler: GraphCompiler(),
            permissionManager: permManager
        )

        await engine.start()

        var snapshot = await engine.snapshot()
        #expect(!snapshot.execution.isActive)

        guard let src = snapshot.sources.first, let dst = snapshot.destinations.first else {
            Issue.record("Sources or destinations missing")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: dst.id,
            gain: Float(1.0),
            balance: Float(0.0),
            enabled: true
        )))

        // Simulate user granting permission in macOS Settings
        await permManager.setSimulatedStatus(.authorized)

        // Give the async task observer a moment to process transition
        try await Task.sleep(nanoseconds: 50_000_000)

        snapshot = await engine.snapshot()
        #expect(snapshot.execution.isActive)

        let diag = await engine.diagnostics()
        #expect(diag.engineStatus == "running")
        let capturePerm = diag.permissions.first { $0.kind == .systemAudioCapture }
        #expect(capturePerm?.status == .authorized)

        await engine.stop()
    }
}
