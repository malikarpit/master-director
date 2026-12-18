import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class M18SafariDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []
    init(devices: [DeviceRecord] = []) { self.devicesList = devices }
    func observeDevices() async -> AsyncStream<[DeviceRecord]> { AsyncStream { $0.yield(self.devicesList) } }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devicesList.first(where: { $0.uid == uid }) }
    func defaultOutputDeviceUID() async -> DeviceUID? { devicesList.first(where: { $0.direction == .output })?.uid }
}

private final class M18SafariProcessProvider: ProcessProviding, @unchecked Sendable {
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

private final class M18SafariCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 100, tapUID: "tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor M18SafariAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }
    func apply(_ plan: ExecutionPlan) async throws { appliedPlans.append(plan) }
    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M18 Safari — Mock Model High-Concurrency & Process Resilience Tests")
struct M18SafariStressTests {

    @Test("Gate 17: 20+ Safari Tabs Concurrency - Heavy concurrent streaming maintains identity and stability")
    func testGate17_SafariTabConcurrency() async throws {
        let service = SafariIntegrationService()
        let hardware = HardwareAdapter.shared
        let speaker = hardware.createMockDevice(uid: "safari-speaker", name: "Speakers", transport: .builtIn)

        let devProvider = M18SafariDeviceProvider(devices: [speaker])
        let safariApp = ApplicationIdentity(
            bundleID: BundleID("com.apple.Safari"),
            displayName: "Safari",
            processInstances: [ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true)]
        )
        let procProvider = M18SafariProcessProvider(
            processes: [ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true)],
            apps: [safariApp]
        )

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: M18SafariCaptureProvider(),
            runtime: M18SafariAudioRuntime(),
            browserProvider: service
        )

        await engine.start()

        // 1. Open 25 concurrent Safari tabs with media playback
        let domains = [
            "youtube.com", "twitch.tv", "soundcloud.com", "netflix.com",
            "open.spotify.com", "meet.google.com", "vimeo.com", "apple.com"
        ]

        for i in 1...25 {
            let domain = domains[(i - 1) % domains.count]
            let isAudible = (i % 3 == 0) // Multiple tabs actively producing audio
            let tab = BrowserTabPayload(
                tabID: "tab-\(i)",
                origin: domain,
                title: "\(domain.capitalized) Stream #\(i)",
                isAudible: isAudible
            )
            let msg = BrowserIPCMessage(method: .tabOpened, tab: tab)
            await service.processIncomingMessage(msg)
            await engine.handleBrowserIPCMessage(msg)
        }

        let tabs = await service.activeIdentities()
        #expect(tabs.count == 25)

        // Verify audible state tracking
        let audibleCount = tabs.filter { $0.isAudible }.count
        #expect(audibleCount == 8)

        // 2. Tab churn storm: close 10 tabs, update 5 tabs
        for i in 1...10 {
            let tab = BrowserTabPayload(
                tabID: "tab-\(i)",
                origin: "closed",
                title: "closed",
                isAudible: false
            )
            let msg = BrowserIPCMessage(method: .tabClosed, tab: tab)
            await service.processIncomingMessage(msg)
            await engine.handleBrowserIPCMessage(msg)
        }

        let remainingTabs = await service.activeIdentities()
        #expect(remainingTabs.count == 15)

        await engine.stop()
    }

    @Test("Gate 18: WebKit GPU Process Termination - Killing WebKit GPU retains browser parent identity and re-binds")
    func testGate18_WebKitGPUTermination() async throws {
        let service = SafariIntegrationService()
        let hardware = HardwareAdapter.shared
        let speaker = hardware.createMockDevice(uid: "gpu-test-speaker", name: "Speakers", transport: .builtIn)

        let safariParent = ApplicationIdentity(
            bundleID: BundleID("com.apple.Safari"),
            displayName: "Safari",
            processInstances: [
                ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true),
                ProcessRecord(processObjectID: 151, pid: 9002, bundleID: BundleID("com.apple.WebKit.GPU"), isRunning: true)
            ]
        )
        let procProvider = M18SafariProcessProvider(
            processes: [
                ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true),
                ProcessRecord(processObjectID: 151, pid: 9002, bundleID: BundleID("com.apple.WebKit.GPU"), isRunning: true)
            ],
            apps: [safariParent]
        )

        let engine = DefaultAudioRouterEngine(
            deviceProvider: M18SafariDeviceProvider(devices: [speaker]),
            processProvider: procProvider,
            captureProvider: M18SafariCaptureProvider(),
            runtime: M18SafariAudioRuntime(),
            browserProvider: service
        )

        await engine.start()

        let snapshot1 = await engine.snapshot()
        guard let src = snapshot1.sources.first, let dst = snapshot1.destinations.first else {
            Issue.record("Missing sources or destinations")
            return
        }

        try await engine.send(.createRoute(CreateRouteCommand(sourceID: src.id, destinationID: dst.id, enabled: true)))

        // Open YouTube tab
        let tab = BrowserTabPayload(
            tabID: "tab-yt",
            origin: "youtube.com",
            title: "4K 60FPS Video",
            isAudible: true
        )
        let tabMsg = BrowserIPCMessage(method: .tabOpened, tab: tab)
        await service.processIncomingMessage(tabMsg)
        await engine.handleBrowserIPCMessage(tabMsg)

        var snapshot = await engine.snapshot()
        #expect(snapshot.routes.count == 1)

        // 2. INJECT FAILURE: WebKit GPU process crashes (SIGKILL)
        let churnAdapter = ProcessChurnAdapter()
        await churnAdapter.simulateWebKitGPUTermination(
            currentGPUPID: 9002,
            newGPUPID: 9005,
            onCrash: { deadPID in
                let updatedParent = ApplicationIdentity(
                    bundleID: BundleID("com.apple.Safari"),
                    displayName: "Safari",
                    processInstances: [ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true)]
                )
                procProvider.update(
                    processes: [ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true)],
                    apps: [updatedParent]
                )
                try? await engine.send(.reconcilePlatformState)
            },
            onRelaunch: { newPID in
                let updatedParent = ApplicationIdentity(
                    bundleID: BundleID("com.apple.Safari"),
                    displayName: "Safari",
                    processInstances: [
                        ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true),
                        ProcessRecord(processObjectID: 155, pid: newPID, bundleID: BundleID("com.apple.WebKit.GPU"), isRunning: true)
                    ]
                )
                procProvider.update(
                    processes: [
                        ProcessRecord(processObjectID: 150, pid: 9001, bundleID: BundleID("com.apple.Safari"), isRunning: true),
                        ProcessRecord(processObjectID: 155, pid: newPID, bundleID: BundleID("com.apple.WebKit.GPU"), isRunning: true)
                    ],
                    apps: [updatedParent]
                )
                try? await engine.send(.reconcilePlatformState)
            }
        )

        // Invariant: Parent Safari route and tab identity survive GPU crash
        snapshot = await engine.snapshot()
        #expect(snapshot.routes.count == 1)
        #expect(snapshot.routes.first?.destinationID == dst.id)

        let tabs = await service.activeIdentities()
        #expect(tabs.contains { $0.tabID == "tab-yt" })

        await engine.stop()
    }
}
