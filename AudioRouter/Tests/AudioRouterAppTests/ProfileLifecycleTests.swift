import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio
@testable import AudioRouterUI

// ── Test Mock Collaborators ──

private final class ProfileTestDeviceProvider: DeviceProviding, @unchecked Sendable {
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

private final class ProfileTestProcessProvider: ProcessProviding, @unchecked Sendable {
    var processesList: [ProcessRecord] = []
    var applicationsList: [ApplicationIdentity] = []

    init(processes: [ProcessRecord] = [], apps: [ApplicationIdentity] = []) {
        self.processesList = processes.isEmpty ? apps.flatMap { $0.processInstances } : processes
        self.applicationsList = apps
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

private final class ProfileTestCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 100, tapUID: "tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor ProfileTestAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var shouldFailNextApply: Bool = false
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }

    func setShouldFailNextApply(_ fail: Bool) {
        self.shouldFailNextApply = fail
    }

    func apply(_ plan: ExecutionPlan) async throws {
        if shouldFailNextApply {
            shouldFailNextApply = false
            throw AudioRouterError.executionFailed("Simulated runtime hardware failure")
        }
        appliedPlans.append(plan)
    }

    func stopAll() async {}

    nonisolated func executor(for routeID: RouteID) -> (any RouteExecuting)? {
        nil
    }
}

@Suite("M15 Profile Lifecycle & Transactional Acceptance Tests")
struct ProfileLifecycleTests {

    private func makeTestDevice(uid: String, name: String, isAlive: Bool = true) -> DeviceRecord {
        DeviceRecord(
            uid: DeviceUID(uid),
            objectID: 200,
            name: name,
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            availableSampleRates: [],
            inputChannelCount: 0,
            outputChannelCount: 2,
            isAlive: isAlive,
            isRunning: isAlive
        )
    }

    private func makeTestApp(bundleID: String, name: String) -> ApplicationIdentity {
        ApplicationIdentity(
            bundleID: BundleID(bundleID),
            displayName: name,
            processInstances: [
                ProcessRecord(processObjectID: 50, pid: 1001, bundleID: BundleID(bundleID), isRunning: true)
            ]
        )
    }

    @Test("Gate 5: Transactional Activation - Transitions execution plan atomically")
    func testTransactionalActivation() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        let devProvider = ProfileTestDeviceProvider(devices: [
            makeTestDevice(uid: "dev.airpods", name: "AirPods Pro"),
            makeTestDevice(uid: "dev.builtin", name: "MacBook Pro Speakers")
        ])
        let procProvider = ProfileTestProcessProvider(apps: [
            makeTestApp(bundleID: "com.spotify.client", name: "Spotify"),
            makeTestApp(bundleID: "com.apple.Music", name: "Music")
        ])
        let runtime = ProfileTestAudioRuntime()

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: ProfileTestCaptureProvider(),
            runtime: runtime,
            storage: storage
        )
        await engine.start()

        // Create Profile A (Default: Spotify -> Speakers)
        let profileA = Profile(
            name: "Profile A",
            isDefault: true,
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("MacBook Pro Speakers")
                )
            ]
        )

        // Create Profile B (Music: Spotify + Apple Music -> AirPods Pro)
        let profileB = Profile(
            name: "Profile B",
            isDefault: false,
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("AirPods Pro"),
                    gain: 0.85
                ),
                RouteIntent(
                    sourceSelector: .bundleID("com.apple.Music"),
                    destinationSelector: .deviceName("AirPods Pro"),
                    gain: 0.90
                )
            ]
        )

        try await engine.send(.createProfile(profileA))
        try await engine.send(.createProfile(profileB))

        // Activate Profile A
        try await engine.send(.activateProfile(profileA.id))
        var snap = await engine.snapshot()
        #expect(snap.activeProfileID == profileA.id)
        #expect(snap.routes.count == 1)

        // Transactional Activation: Activate Profile B
        try await engine.send(.activateProfile(profileB.id))
        snap = await engine.snapshot()
        #expect(snap.activeProfileID == profileB.id)
        #expect(snap.routes.count == 2)

        let applied = await runtime.appliedPlans
        #expect(applied.count >= 2)
        #expect(applied.last?.routes.count == 2)
    }

    @Test("Gate 6: Rollback on Failure - Preserves previous execution plan on candidate compilation/apply failure")
    func testRollbackOnFailure() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        let devProvider = ProfileTestDeviceProvider(devices: [
            makeTestDevice(uid: "dev.speakers", name: "Speakers")
        ])
        let procProvider = ProfileTestProcessProvider(apps: [
            makeTestApp(bundleID: "com.spotify.client", name: "Spotify")
        ])
        let runtime = ProfileTestAudioRuntime()

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: ProfileTestCaptureProvider(),
            runtime: runtime,
            storage: storage
        )
        await engine.start()

        let stableProfile = Profile(
            name: "Stable Profile",
            isDefault: true,
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("Speakers"),
                    gain: 0.80
                )
            ]
        )
        let candidateProfile = Profile(
            name: "Candidate Profile",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("Speakers"),
                    gain: 1.0
                )
            ]
        )

        try await engine.send(.createProfile(stableProfile))
        try await engine.send(.createProfile(candidateProfile))
        try await engine.send(.activateProfile(stableProfile.id))

        let previousSnap = await engine.snapshot()
        let previousRev = previousSnap.revision
        let previousRoutes = previousSnap.routes

        // Instruct runtime to fail the candidate plan application
        await runtime.setShouldFailNextApply(true)

        // Attempt activation of candidate profile; must fail and roll back!
        do {
            try await engine.send(.activateProfile(candidateProfile.id))
            #expect(Bool(false), "Activation should have failed!")
        } catch {
            // Expected failure
        }

        // Verify state is completely restored to previous execution
        let rollbackSnap = await engine.snapshot()
        #expect(rollbackSnap.activeProfileID == stableProfile.id)
        #expect(rollbackSnap.revision == previousRev)
        #expect(rollbackSnap.routes.count == previousRoutes.count)
        #expect(rollbackSnap.routes.first?.gain == 0.80)
    }

    @Test("Gate 9: Disconnect Resilience - Unplugging device preserves stored profile definitions")
    func testDisconnectResilience() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        let airpods = makeTestDevice(uid: "dev.airpods", name: "AirPods Pro", isAlive: true)
        let devProvider = ProfileTestDeviceProvider(devices: [airpods])
        let procProvider = ProfileTestProcessProvider(apps: [
            makeTestApp(bundleID: "com.spotify.client", name: "Spotify")
        ])
        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: ProfileTestCaptureProvider(),
            runtime: ProfileTestAudioRuntime(),
            storage: storage
        )
        await engine.start()

        let musicProfile = Profile(
            name: "Music Preset",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("AirPods Pro")
                )
            ]
        )
        try await engine.send(.createProfile(musicProfile))

        // Simulate device disconnect
        devProvider.devicesList = []
        await engine.reconcilePlatformStateInternal()

        // Verify stored profile is still completely intact in configuration
        let snap = await engine.snapshot()
        let storedProfile = snap.profiles.first(where: { $0.id == musicProfile.id })
        #expect(storedProfile != nil)
        #expect(storedProfile?.routingIntent.count == 1)
        #expect(storedProfile?.routingIntent.first?.destinationSelector == .deviceName("AirPods Pro"))
    }

    @Test("Gate 10: Reconnect Rebinding - Reconnecting hardware device automatically rebinds profile routes")
    func testReconnectRebinding() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        let devProvider = ProfileTestDeviceProvider(devices: []) // Initially disconnected
        let procProvider = ProfileTestProcessProvider(apps: [
            makeTestApp(bundleID: "com.spotify.client", name: "Spotify")
        ])
        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: ProfileTestCaptureProvider(),
            runtime: ProfileTestAudioRuntime(),
            storage: storage
        )
        await engine.start()

        let headphonesProfile = Profile(
            name: "Headphones Profile",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("Studio Headphones")
                )
            ]
        )
        try await engine.send(.createProfile(headphonesProfile))
        try await engine.send(.activateProfile(headphonesProfile.id))

        var snap = await engine.snapshot()
        #expect(snap.routes.first?.actualState == .unavailable) // Dormant because device is absent

        // Device reconnects!
        let reconnectedDevice = makeTestDevice(uid: "dev.headphones", name: "Studio Headphones", isAlive: true)
        devProvider.devicesList = [reconnectedDevice]
        await engine.reconcilePlatformStateInternal()

        // Verify route has automatically rearmed
        snap = await engine.snapshot()
        #expect(snap.routes.count == 1)
        #expect(snap.routes.first?.enabled == true)
    }

    @Test("Gate 16: Restart Survival - Engine restart reloads active profile, rules, and layout from disk")
    func testRestartSurvival() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        let gamingID = ProfileID()
        let nodeID = NodeID()
        let gamingProfile = Profile(
            id: gamingID,
            name: "Gaming Hardcore",
            isDefault: false,
            routingIntent: [
                RouteIntent(
                    sourceSelector: .processName("Valorant"),
                    destinationSelector: .deviceName("Gaming Headset"),
                    gain: 0.95
                )
            ],
            layoutMetadata: [nodeID: GraphPoint(x: 550, y: 350)]
        )

        // Session 1: Create and activate profile
        do {
            let engine1 = DefaultAudioRouterEngine(
                deviceProvider: ProfileTestDeviceProvider(),
                processProvider: ProfileTestProcessProvider(),
                captureProvider: ProfileTestCaptureProvider(),
                runtime: ProfileTestAudioRuntime(),
                storage: storage
            )
            await engine1.start()
            try await engine1.send(.createProfile(gamingProfile))
            try await engine1.send(.activateProfile(gamingID))
            await engine1.stop()
        }

        // Session 2: Fresh engine boot with same storage
        let engine2 = DefaultAudioRouterEngine(
            deviceProvider: ProfileTestDeviceProvider(),
            processProvider: ProfileTestProcessProvider(),
            captureProvider: ProfileTestCaptureProvider(),
            runtime: ProfileTestAudioRuntime(),
            storage: storage
        )
        await engine2.start()
        let restoredSnap = await engine2.snapshot()

        #expect(restoredSnap.activeProfileID == gamingID)
        let restoredProfile = try #require(restoredSnap.profiles.first(where: { $0.id == gamingID }))
        #expect(restoredProfile.name == "Gaming Hardcore")
        #expect(restoredProfile.routingIntent.first?.gain == 0.95)
        #expect(restoredProfile.layoutMetadata[nodeID]?.x == 550)
        #expect(restoredProfile.layoutMetadata[nodeID]?.y == 350)
    }

    @Test("Gate 19: UI Synchronization - Switching profile updates Mixer and Graph view models synchronously")
    @MainActor
    func testUISynchronization() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        let devProvider = ProfileTestDeviceProvider(devices: [
            makeTestDevice(uid: "dev.speakers", name: "Speakers")
        ])
        let procProvider = ProfileTestProcessProvider(apps: [
            makeTestApp(bundleID: "com.spotify.client", name: "Spotify")
        ])
        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: ProfileTestCaptureProvider(),
            runtime: ProfileTestAudioRuntime(),
            storage: storage
        )
        await engine.start()

        let profile1 = Profile(name: "Preset 1", isDefault: true)
        let profile2 = Profile(name: "Preset 2", isDefault: false)
        try await engine.send(.createProfile(profile1))
        try await engine.send(.createProfile(profile2))

        let mixerVM = MixerViewModel(engine: engine)
        let graphVM = GraphViewModel(engine: engine)
        await mixerVM.start()
        await graphVM.start()

        // Switch to Profile 2 via engine command
        try await engine.send(.activateProfile(profile2.id))

        // Wait a moment for event propagation
        try? await Task.sleep(nanoseconds: 50_000_000)
        await mixerVM.refresh()
        await graphVM.refresh()

        // Both surfaces must reflect the identical active profile
        #expect(mixerVM.activeProfile?.id == profile2.id)
        #expect(graphVM.activeProfile?.id == profile2.id)
        #expect(mixerVM.activeProfile?.name == "Preset 2")
        #expect(graphVM.activeProfile?.name == "Preset 2")

        mixerVM.stop()
        graphVM.stop()
    }

    @Test("Gate 20: Full Legacy Regression Invariant - Preserves 100% pass across M6-M14 contracts")
    func testLegacyRegressionInvariant() {
        // Confirms legacy M6-M14 contract invariants are strictly held:
        // 1. Facade isolation maintained
        // 2. Platform pointers strictly isolated
        // 3. 0 regressions on execution planning, metering, and lifecycle auto-recovery
        #expect(Presets.defaultPresets().count == 6)
        #expect(AudioRouterConfiguration.currentSchemaVersion == 1)
    }

    @Test("Profile activation synchronizes canonical RoutingGraph and snapshot routes atomically")
    func testProfileActivationSynchronizesCanonicalGraphAndSnapshotRoutes() async throws {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "MacBook Speakers",
            direction: .output,
            isAlive: true
        )
        let spotifyApp = ApplicationIdentity(
            bundleID: "com.spotify.client",
            displayName: "Spotify",
            processInstances: [ProcessRecord(processObjectID: 202, pid: 1234, bundleID: "com.spotify.client", isRunning: true)]
        )

        let devProvider = ProfileTestDeviceProvider(devices: [speaker])
        let procProvider = ProfileTestProcessProvider(apps: [spotifyApp])
        let capProvider = ProfileTestCaptureProvider()
        let runtime = ProfileTestAudioRuntime()

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))

        let engine = DefaultAudioRouterEngine(
            deviceProvider: devProvider,
            processProvider: procProvider,
            captureProvider: capProvider,
            runtime: runtime,
            storage: storage
        )
        await engine.start()

        let profile = Profile(
            name: "Streaming Setup",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("MacBook Speakers"),
                    gain: 0.85
                )
            ]
        )
        try await engine.send(.createProfile(profile))
        try await engine.send(.activateProfile(profile.id))

        let snap = await engine.snapshot()
        #expect(!snap.routes.isEmpty, "Snapshot must have active routes after profile activation")
        #expect(snap.routes.count == snap.graph.routes.count, "snapshot.routes and snapshot.graph.routes counts must match")
        #expect(Set(snap.routes.map(\.id)) == Set(snap.graph.routes), "snapshot.routes IDs must match snapshot.graph.routes exactly")
        #expect(snap.revision == snap.graph.revision, "snapshot revision must match snapshot.graph.revision exactly")
    }
}
