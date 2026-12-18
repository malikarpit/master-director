import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

// Mock providers for engine lifecycle testing
private final class LifecycleMockDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []

    init(devices: [DeviceRecord] = []) {
        self.devicesList = devices
    }

    func observeDevices() async -> AsyncStream<[DeviceRecord]> {
        AsyncStream { $0.yield(self.devicesList) }
    }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? {
        devicesList.first(where: { $0.uid == uid })
    }
    func defaultOutputDeviceUID() async -> DeviceUID? {
        devicesList.first(where: { $0.direction == .output })?.uid
    }
}

private final class LifecycleMockProcessProvider: ProcessProviding, @unchecked Sendable {
    var processesList: [ProcessRecord] = []
    var applicationsList: [ApplicationIdentity] = []

    init(processes: [ProcessRecord] = []) {
        self.processesList = processes
    }

    func observeProcesses() async -> AsyncStream<[ProcessRecord]> {
        AsyncStream { $0.yield(self.processesList) }
    }
    func currentProcesses() async -> [ProcessRecord] { processesList }
    func process(for pid: pid_t) async -> ProcessRecord? {
        processesList.first(where: { $0.pid == pid })
    }
    func applications() async -> [ApplicationIdentity] { applicationsList }
}

private final class LifecycleMockCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 1000, tapUID: "mock-tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor LifecycleMockAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { 0 }

    func apply(_ plan: ExecutionPlan) async throws {
        appliedPlans.append(plan)
    }

    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M14 Safari Lifecycle & Identity Stability Tests")
struct SafariLifecycleTests {

    private func createTestEngine(service: SafariIntegrationService) async throws -> (DefaultAudioRouterEngine, DestinationID) {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            isAlive: true
        )
        let devProvider = LifecycleMockDeviceProvider(devices: [speaker])
        let procProvider = LifecycleMockProcessProvider()
        let capProvider = LifecycleMockCaptureProvider()
        let runtime = LifecycleMockAudioRuntime()

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: runtime,
            browserProvider: service
        )

        let destID = DestinationID()
        let dest = Destination(
            id: destID,
            displayName: "MacBook Speakers",
            platformUID: "BuiltInSpeakerDevice",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2, supportedSampleRates: [48000]),
            availability: .available
        )
        try await engine.injectDestination(dest)

        return (engine, destID)
    }

    @Test("Gate 6: Tab Close Marks Source Unavailable While Preserving Canonical Routes")
    func testTabClosePreservesCanonicalRoute() async throws {
        let service = SafariIntegrationService()
        let (engine, destID) = try await createTestEngine(service: service)
        await engine.start()

        // 1. Open tab
        let tabPayload = BrowserTabPayload(
            tabID: "tab-close-test",
            origin: "youtube.com",
            title: "YouTube Music",
            isAudible: true
        )
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: tabPayload))

        var snap = await engine.snapshot()
        let tabSource = try #require(snap.sources.first(where: { $0.identity.browserIdentity?.tabID == "tab-close-test" }))
        #expect(tabSource.availability.isAvailable == true)

        // 2. Create canonical route
        let cmd = CreateRouteCommand(
            sourceID: tabSource.id,
            destinationID: destID,
            gain: 1.0,
            balance: 0.0,
            enabled: true,
            channelMapping: ChannelMapping.stereoDirect
        )
        try await engine.send(.createRoute(cmd))

        snap = await engine.snapshot()
        #expect(snap.routes.count == 1)
        let route = try #require(snap.routes.first)
        #expect(route.sourceID == tabSource.id)

        // 3. Tab is closed
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabClosed, tab: tabPayload))

        snap = await engine.snapshot()
        let closedSource = try #require(snap.sources.first(where: { $0.identity.browserIdentity?.tabID == "tab-close-test" }))
        #expect(closedSource.availability.isAvailable == false)

        // Canonical route MUST still be preserved in domain state
        #expect(snap.routes.count == 1, "Canonical route must be preserved even when browser tab closes.")
        #expect(snap.routes.first?.id == route.id)

        await engine.stop()
    }

    @Test("Gate 7: Safari Relaunch Rebinds Active Tabs")
    func testSafariRelaunchRebindsTabs() async throws {
        let service = SafariIntegrationService()
        let (engine, _) = try await createTestEngine(service: service)
        await engine.start()

        // Tab opened in initial session
        let initialTab = BrowserTabPayload(tabID: "tab-relaunch", origin: "netflix.com", title: "Netflix", isAudible: true)
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: initialTab))

        var snap = await engine.snapshot()
        let initialSource = try #require(snap.sources.first(where: { $0.identity.browserIdentity?.tabID == "tab-relaunch" }))
        let initialID = initialSource.id
        #expect(initialSource.availability.isAvailable == true)

        // Safari closes/disconnects: all tabs marked unavailable
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabClosed, tab: nil))

        snap = await engine.snapshot()
        let disconnectedSource = try #require(snap.sources.first(where: { $0.id == initialID }))
        #expect(disconnectedSource.availability.isAvailable == false)

        // Safari relaunches and extension sends tabOpened again for the same tab
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: initialTab))

        snap = await engine.snapshot()
        let reboundSource = try #require(snap.sources.first(where: { $0.id == initialID }))
        #expect(reboundSource.availability.isAvailable == true)
        #expect(reboundSource.id == initialID, "Source ID must remain stable across browser relaunches.")

        await engine.stop()
    }

    @Test("Gate 8: Extension Restart Restores Session and Reconciles Open Tabs")
    func testExtensionRestartReconcilesTabs() async throws {
        let service = SafariIntegrationService()
        let (engine, _) = try await createTestEngine(service: service)
        await engine.start()

        // Tab 1 & Tab 2 opened
        let tab1 = BrowserTabPayload(tabID: "tab-1", origin: "a.com", title: "A", isAudible: true)
        let tab2 = BrowserTabPayload(tabID: "tab-2", origin: "b.com", title: "B", isAudible: false)
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: tab1))
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: tab2))

        var snap = await engine.snapshot()
        #expect(snap.sources.filter { $0.identity.identityScope == .browserTab }.count == 2)

        // Extension resets (e.g. reload or crash)
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabClosed, tab: nil))
        snap = await engine.snapshot()
        #expect(snap.sources.filter { $0.identity.identityScope == .browserTab && !$0.availability.isAvailable }.count == 2)

        // Extension restarts and syncs current state: Tab 1 was retained, Tab 3 is new
        let tab3 = BrowserTabPayload(tabID: "tab-3", origin: "c.com", title: "C", isAudible: true)
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: tab1))
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: tab3))

        snap = await engine.snapshot()
        let activeTabs = snap.sources.filter { $0.identity.identityScope == .browserTab && $0.availability.isAvailable }
        #expect(activeTabs.count == 2)
        let activeTabIDs = Set(activeTabs.compactMap { $0.identity.browserIdentity?.tabID })
        #expect(activeTabIDs == ["tab-1", "tab-3"])

        await engine.stop()
    }

    @Test("Gate 9: Rapid Duplicate Tab Updates Prevent Duplicate SourceIDs")
    func testRapidDuplicateTabUpdates() async throws {
        let service = SafariIntegrationService()
        let (engine, _) = try await createTestEngine(service: service)
        await engine.start()

        let tabPayload = BrowserTabPayload(
            tabID: "tab-rapid-42",
            origin: "youtube.com",
            title: "YouTube Video",
            isAudible: true
        )

        // Rapid burst of 50 updates
        for _ in 0..<50 {
            await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabUpdated, tab: tabPayload))
        }

        let snap = await engine.snapshot()
        let matchingSources = snap.sources.filter { $0.identity.browserIdentity?.tabID == "tab-rapid-42" }
        #expect(matchingSources.count == 1, "Duplicate tab notifications must never create duplicate sources.")

        await engine.stop()
    }

    @Test("Gate 10: Frequent Title Mutations Preserve Stable SourceID")
    func testTitleMutationStability() async throws {
        let service = SafariIntegrationService()
        let (engine, _) = try await createTestEngine(service: service)
        await engine.start()

        // Initial tab creation
        let initialTab = BrowserTabPayload(
            tabID: "tab-video-title",
            origin: "youtube.com",
            title: "My Video (0:00)",
            isAudible: true
        )
        await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabOpened, tab: initialTab))

        let snap = await engine.snapshot()
        let originalSource = try #require(snap.sources.first(where: { $0.identity.browserIdentity?.tabID == "tab-video-title" }))
        let stableID = originalSource.id

        // Mutate title 25 times rapidly (as video plays)
        for second in 1...25 {
            let updatedPayload = BrowserTabPayload(
                tabID: "tab-video-title",
                origin: "youtube.com",
                title: String(format: "My Video (0:%02d)", second),
                isAudible: true
            )
            await engine.handleBrowserIPCMessage(BrowserIPCMessage(method: .tabUpdated, tab: updatedPayload))

            let currentSnap = await engine.snapshot()
            let currentSource = try #require(currentSnap.sources.first(where: { $0.identity.browserIdentity?.tabID == "tab-video-title" }))

            #expect(currentSource.id == stableID, "SourceID must remain strictly invariant during title mutation.")
            #expect(currentSource.displayName == String(format: "My Video (0:%02d)", second))
        }

        await engine.stop()
    }
}
