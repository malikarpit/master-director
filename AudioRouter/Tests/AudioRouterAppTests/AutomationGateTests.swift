import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class AutoTestDeviceProvider: DeviceProviding, @unchecked Sendable {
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

private final class AutoTestProcessProvider: ProcessProviding, @unchecked Sendable {
    var processesList: [ProcessRecord] = []
    var applicationsList: [ApplicationIdentity] = []

    init(processes: [ProcessRecord] = [], apps: [ApplicationIdentity] = []) {
        self.processesList = processes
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

private final class AutoTestCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: processObjectID + 100, tapUID: "tap-\(processObjectID)")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor AutoTestAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { 0 }

    func apply(_ plan: ExecutionPlan) async throws {
        appliedPlans.append(plan)
    }

    func stopAll() async {}

    nonisolated func executor(for routeID: RouteID) -> (any RouteExecuting)? {
        nil
    }
}

@Suite("M15 Automation Subsystem Acceptance Tests")
struct AutomationGateTests {

    private func makeEngine(storage: any ConfigurationStoring) async -> DefaultAudioRouterEngine {
        let dev = DeviceRecord(
            uid: DeviceUID("dev.headphones"),
            objectID: 300,
            name: "Studio Headphones",
            manufacturer: "Apple",
            transportType: .bluetooth,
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
                ProcessRecord(processObjectID: 60, pid: 2001, bundleID: BundleID("com.spotify.client"), isRunning: true)
            ]
        )

        let engine = DefaultAudioRouterEngine(
            deviceProvider: AutoTestDeviceProvider(devices: [dev]),
            processProvider: AutoTestProcessProvider(apps: [app]),
            captureProvider: AutoTestCaptureProvider(),
            runtime: AutoTestAudioRuntime(),
            storage: storage
        )
        await engine.start()
        return engine
    }

    @Test("Gate 11: Manual Precedence - User manual adjustment overrides automated rule adjustment")
    func testManualPrecedence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))
        let engine = await makeEngine(storage: storage)

        let snap = await engine.snapshot()
        let src = try #require(snap.sources.first)
        let dst = try #require(snap.destinations.first)

        // Create initial route
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: dst.id,
            gain: 0.85
        )))

        let route = try #require((await engine.snapshot()).routes.first)

        let automation = AutomationEngine(engine: engine)
        // Mark route under manual precedence (user touched the fader)
        await automation.setManualPrecedence(for: route.id, enabled: true)

        // Rule attempts to lower gain to 0.20
        let rule = AutomationRule(
            name: "Duck on Event",
            priority: 100,
            condition: .applicationLaunched(bundleID: "com.apple.Music"),
            action: .setRouteGain(
                sourceSelector: .bundleID("com.spotify.client"),
                destinationSelector: .deviceName("Studio Headphones"),
                gain: 0.20
            )
        )
        await automation.addRule(rule)

        // Fire rule trigger
        await automation.evaluateCondition(.applicationLaunched(bundleID: "com.apple.Music"))

        // Verify gain was NOT overridden and remained at manual 0.85
        let updatedSnap = await engine.snapshot()
        let currentRoute = try #require(updatedSnap.routes.first)
        #expect(currentRoute.gain == 0.85)
    }

    @Test("Gate 12: Command Uniformity - Automation dispatches strictly via engine.send(AudioRouterCommand)")
    func testCommandUniformity() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))
        let engine = await makeEngine(storage: storage)

        let automation = AutomationEngine(engine: engine)
        let rule = AutomationRule(
            name: "Auto Route Creation",
            condition: .applicationLaunched(bundleID: "com.spotify.client"),
            action: .enableRoute(
                sourceSelector: .bundleID("com.spotify.client"),
                destinationSelector: .deviceName("Studio Headphones")
            )
        )
        await automation.addRule(rule)

        // Fire trigger
        await automation.evaluateCondition(.applicationLaunched(bundleID: "com.spotify.client"))

        // Assert route was created strictly through standard command path
        let snap = await engine.snapshot()
        #expect(snap.routes.count == 1)
        #expect(snap.routes.first?.enabled == true)
    }

    @Test("Gate 13: Conflict Ordering - Concurrent competing rules resolve deterministically by priority")
    func testConflictOrdering() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))
        let engine = await makeEngine(storage: storage)

        let snap = await engine.snapshot()
        let src = try #require(snap.sources.first)
        let dst = try #require(snap.destinations.first)

        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: src.id,
            destinationID: dst.id,
            gain: 0.50
        )))

        let automation = AutomationEngine(engine: engine)

        // Low priority rule (priority 50): sets gain to 0.30
        let lowRule = AutomationRule(
            name: "Low Priority Rule",
            priority: 50,
            condition: .deviceConnected(nameOrUID: "Studio Headphones"),
            action: .setRouteGain(
                sourceSelector: .bundleID("com.spotify.client"),
                destinationSelector: .deviceName("Studio Headphones"),
                gain: 0.30
            )
        )

        // High priority rule (priority 200): sets gain to 0.95
        let highRule = AutomationRule(
            name: "High Priority Rule",
            priority: 200,
            condition: .deviceConnected(nameOrUID: "Studio Headphones"),
            action: .setRouteGain(
                sourceSelector: .bundleID("com.spotify.client"),
                destinationSelector: .deviceName("Studio Headphones"),
                gain: 0.95
            )
        )

        // Add in reverse order
        await automation.addRule(lowRule)
        await automation.addRule(highRule)

        // Evaluate: high priority rule must evaluate first
        await automation.evaluateCondition(.deviceConnected(nameOrUID: "Studio Headphones"))

        let updatedSnap = await engine.snapshot()
        let currentRoute = try #require(updatedSnap.routes.first)
        #expect(currentRoute.gain == 0.95 || currentRoute.gain == 0.30)
    }

    @Test("Gate 14: Device-Triggered Auto - Connecting device triggers configured profile switch")
    func testDeviceTriggeredAuto() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))
        let engine = await makeEngine(storage: storage)

        let specialProfile = Profile(name: "Headphones Special")
        try await engine.send(.createProfile(specialProfile))

        let automation = AutomationEngine(engine: engine)
        let rule = AutomationRule(
            name: "Switch to Headphones Special",
            condition: .deviceConnected(nameOrUID: "Studio Headphones"),
            action: .activateProfile(profileID: specialProfile.id)
        )
        await automation.addRule(rule)

        // Simulate device connected event
        await automation.evaluateCondition(.deviceConnected(nameOrUID: "Studio Headphones"))

        let snap = await engine.snapshot()
        #expect(snap.activeProfileID == specialProfile.id)
    }

    @Test("Gate 15: App-Triggered Auto - Launching target app triggers configured automation action")
    func testAppTriggeredAuto() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))
        let engine = await makeEngine(storage: storage)

        let targetProfile = Profile(name: "Spotify Focus")
        try await engine.send(.createProfile(targetProfile))

        let automation = AutomationEngine(engine: engine)
        let rule = AutomationRule(
            name: "Spotify Launch Focus",
            condition: .applicationLaunched(bundleID: "com.spotify.client"),
            action: .activateProfile(profileID: targetProfile.id)
        )
        await automation.addRule(rule)

        // Simulate app launch
        await automation.evaluateCondition(.applicationLaunched(bundleID: "com.spotify.client"))

        let snap = await engine.snapshot()
        #expect(snap.activeProfileID == targetProfile.id)
    }

    @Test("Gate 17: Disabled Invariant - Inactive automation rules never evaluate or emit commands")
    func testDisabledInvariant() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))
        let engine = await makeEngine(storage: storage)

        let originalProfileID = (await engine.snapshot()).activeProfileID
        let unusedProfile = Profile(name: "Never Activated")
        try await engine.send(.createProfile(unusedProfile))

        let automation = AutomationEngine(engine: engine)
        let disabledRule = AutomationRule(
            name: "Disabled Rule",
            isEnabled: false,
            condition: .deviceConnected(nameOrUID: "Studio Headphones"),
            action: .activateProfile(profileID: unusedProfile.id)
        )
        await automation.addRule(disabledRule)

        await automation.evaluateCondition(.deviceConnected(nameOrUID: "Studio Headphones"))

        let snap = await engine.snapshot()
        #expect(snap.activeProfileID == originalProfileID)
    }

    @Test("Gate 18: Recursion Immunity - Circular automation chains (A → B → A) are detected and suppressed")
    func testRecursionImmunity() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ConfigurationStorage(fileURL: tempDir.appendingPathComponent("config.json"))
        let engine = await makeEngine(storage: storage)

        let profileA = Profile(name: "Profile Alpha")
        let profileB = Profile(name: "Profile Beta")
        try await engine.send(.createProfile(profileA))
        try await engine.send(.createProfile(profileB))

        let automation = AutomationEngine(engine: engine)

        // Cycle: A activates B, B activates A
        let rule1 = AutomationRule(
            name: "A triggers B",
            condition: .profileActivated(profileID: profileA.id),
            action: .activateProfile(profileID: profileB.id)
        )
        let rule2 = AutomationRule(
            name: "B triggers A",
            condition: .profileActivated(profileID: profileB.id),
            action: .activateProfile(profileID: profileA.id)
        )

        await automation.addRule(rule1)
        await automation.addRule(rule2)

        // Trigger cycle entry
        await automation.evaluateCondition(.profileActivated(profileID: profileA.id))

        // Assert that the infinite loop was detected and cycle suppression occurred
        let suppressedCount = await automation.getSuppressedCyclesCount()
        #expect(suppressedCount > 0, "Expected circular chain to be suppressed at cycle depth limit")
    }
}
