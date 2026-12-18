import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

private final class UpgradeMockDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devicesList: [DeviceRecord] = []
    init(devices: [DeviceRecord] = []) { self.devicesList = devices }
    func observeDevices() async -> AsyncStream<[DeviceRecord]> { AsyncStream { $0.yield(self.devicesList) } }
    func currentDevices() async -> [DeviceRecord] { devicesList }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devicesList.first(where: { $0.uid == uid }) }
    func defaultOutputDeviceUID() async -> DeviceUID? { devicesList.first(where: { $0.direction == .output })?.uid }
}

private final class UpgradeMockProcessProvider: ProcessProviding, @unchecked Sendable {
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

private final class UpgradeMockCaptureProvider: CaptureProviding, @unchecked Sendable {
    func createTap(processObjectID: PlatformObjectHandle, name: String, muteSource: Bool) async throws -> TapHandle {
        TapHandle(tapObjectID: 999, tapUID: "tap-upgrade-test")
    }
    func destroyTap(_ handle: TapHandle) async throws {}
}

private actor UpgradeMockAudioRuntime: AudioRuntimeControlling {
    var appliedPlans: [ExecutionPlan] = []
    var activeExecutorCount: Int { appliedPlans.last?.routes.count ?? 0 }
    func apply(_ plan: ExecutionPlan) async throws { appliedPlans.append(plan) }
    func stopAll() async {}
    func executor(for routeID: RouteID) -> (any RouteExecuting)? { nil }
}

@Suite("M17 Upgrade & Configuration Migration Acceptance Tests")
struct UpgradeMigrationTests {

    private static let testProfileID = ProfileID()
    private static let testNodeID1 = NodeID()
    private static let testNodeID2 = NodeID()
    private static let testRuleID = AutomationRuleID()

    private func makeM16ConfigurationData() throws -> Data {
        let intent = RouteIntent(
            sourceSelector: .bundleID("com.apple.logic10"),
            destinationSelector: .deviceUID("scarlett-2i2"),
            gain: 0.85,
            balance: -0.25,
            isMuted: false,
            isEnabled: true,
            channelMapping: .stereoDirect
        )

        let profile = Profile(
            id: Self.testProfileID,
            name: "Podcast Studio Session",
            isDefault: false,
            routingIntent: [intent],
            destinationPreferences: [],
            layoutMetadata: [
                Self.testNodeID1: GraphPoint(x: 160.0, y: 240.0),
                Self.testNodeID2: GraphPoint(x: 640.0, y: 240.0)
            ]
        )

        let rule = AutomationRule(
            id: Self.testRuleID,
            name: "Headphones Auto Switch",
            isEnabled: true,
            priority: 75,
            condition: .deviceConnected(nameOrUID: "scarlett-2i2"),
            action: .activateProfile(profileID: Self.testProfileID)
        )

        let config = AudioRouterConfiguration(
            schemaVersion: 1,
            activeProfileID: Self.testProfileID,
            profiles: [profile],
            automations: [rule]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(config)
    }

    @Test("Gate 15: M16 Config Upgrade - Loads legacy M16 schema without schema error or reset")
    func testGate15_M16ConfigUpgrade() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("m16_upgrade_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let data = try makeM16ConfigurationData()
        try data.write(to: configFile)

        let storage = ConfigurationStorage(fileURL: configFile)
        let loaded = try await storage.load()

        #expect(loaded.schemaVersion == 1)
        #expect(loaded.activeProfileID == Self.testProfileID)
        #expect(loaded.profiles.count == 1)
        #expect(loaded.automations.count == 1)
    }

    @Test("Gate 16: Profile Retention - Gains, pan, mute, and spatial coordinates survive upgrade exactly")
    func testGate16_ProfileRetention() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("m16_profile_retention_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let data = try makeM16ConfigurationData()
        try data.write(to: configFile)

        let storage = ConfigurationStorage(fileURL: configFile)
        let loaded = try await storage.load()

        guard let profile = loaded.profiles.first(where: { $0.id == Self.testProfileID }) else {
            Issue.record("Profile missing after upgrade")
            return
        }

        #expect(profile.name == "Podcast Studio Session")
        #expect(profile.routingIntent.count == 1)

        let intent = profile.routingIntent[0]
        #expect(intent.gain == 0.85)
        #expect(intent.balance == -0.25)
        #expect(intent.isMuted == false)

        // Verify Cartesian layout metadata preserved
        let pt1 = profile.layoutMetadata[Self.testNodeID1]
        #expect(pt1?.x == 160.0)
        #expect(pt1?.y == 240.0)

        let pt2 = profile.layoutMetadata[Self.testNodeID2]
        #expect(pt2?.x == 640.0)
        #expect(pt2?.y == 240.0)
    }

    @Test("Gate 17: Automation Retention - Rules, priorities, and conditions survive upgrade intact")
    func testGate17_AutomationRetention() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("m16_auto_retention_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let data = try makeM16ConfigurationData()
        try data.write(to: configFile)

        let storage = ConfigurationStorage(fileURL: configFile)
        let loaded = try await storage.load()

        guard let rule = loaded.automations.first(where: { $0.id == Self.testRuleID }) else {
            Issue.record("Automation rule missing")
            return
        }

        #expect(rule.name == "Headphones Auto Switch")
        #expect(rule.priority == 75)
        #expect(rule.isEnabled == true)

        if case .deviceConnected(let uid) = rule.condition {
            #expect(uid == "scarlett-2i2")
        } else {
            Issue.record("Expected .deviceConnected condition")
        }

        if case .activateProfile(let profID) = rule.action {
            #expect(profID == Self.testProfileID)
        } else {
            Issue.record("Expected .activateProfile action")
        }
    }

    @Test("Gate 18: Route Re-Arming - Engine boot with M16 config re-arms active routes against live hardware")
    func testGate18_RouteReArming() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("m16_rearming_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let data = try makeM16ConfigurationData()
        try data.write(to: configFile)

        let storage = ConfigurationStorage(fileURL: configFile)

        let dev = DeviceRecord(
            uid: DeviceUID("scarlett-2i2"),
            objectID: 200,
            name: "Focusrite Scarlett 2i2",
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
        let app = ApplicationIdentity(
            bundleID: BundleID("com.apple.logic10"),
            displayName: "Logic Pro",
            processInstances: [
                ProcessRecord(processObjectID: 44, pid: 444, bundleID: BundleID("com.apple.logic10"), isRunning: true)
            ]
        )

        let permManager = CapturePermissionManager()
        await permManager.setSimulatedStatus(.authorized)

        let engine = DefaultAudioRouterEngine(
            deviceProvider: UpgradeMockDeviceProvider(devices: [dev]),
            processProvider: UpgradeMockProcessProvider(
                processes: [ProcessRecord(processObjectID: 44, pid: 444, bundleID: BundleID("com.apple.logic10"), isRunning: true)],
                apps: [app]
            ),
            captureProvider: UpgradeMockCaptureProvider(),
            runtime: UpgradeMockAudioRuntime(),
            compiler: GraphCompiler(),
            storage: storage,
            handleSanitizer: MockHandleSanitizer(),
            permissionManager: permManager
        )

        await engine.start()

        let snapshot = await engine.snapshot()
        #expect(snapshot.execution.isActive)
        #expect(snapshot.routes.count == 1)

        let activeRoute = snapshot.routes[0]
        #expect(activeRoute.source.bundleID.rawValue == "com.apple.logic10")
        #expect(activeRoute.destination.deviceUID.rawValue == "scarlett-2i2")
        #expect(activeRoute.gain == 0.85)

        await engine.stop()
    }
}
