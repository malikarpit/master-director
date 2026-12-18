import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

private final class MockHardeningEngine: AudioRouterEngine, @unchecked Sendable {
    var sentCommands: [AudioRouterCommand] = []
    var currentSnap: AudioRouterSnapshot

    init(snapshot: AudioRouterSnapshot) {
        self.currentSnap = snapshot
    }

    func setExecutionState(_ state: ExecutionState) {
        currentSnap = AudioRouterSnapshot(
            revision: currentSnap.revision,
            sources: currentSnap.sources,
            destinations: currentSnap.destinations,
            routes: currentSnap.routes,
            graph: currentSnap.graph,
            execution: state,
            activeProfileID: currentSnap.activeProfileID,
            profiles: currentSnap.profiles
        )
    }

    func snapshot() async -> AudioRouterSnapshot { currentSnap }

    func send(_ command: AudioRouterCommand) async throws {
        sentCommands.append(command)
        if case .activateProfile(let id) = command {
            currentSnap = AudioRouterSnapshot(
                revision: currentSnap.revision,
                sources: currentSnap.sources,
                destinations: currentSnap.destinations,
                routes: currentSnap.routes,
                graph: currentSnap.graph,
                execution: currentSnap.execution,
                activeProfileID: id,
                profiles: currentSnap.profiles
            )
        }
    }

    func events() -> AsyncStream<AudioRouterEvent> { AsyncStream { _ in } }
    func meters() -> AsyncStream<MeterSnapshot> { AsyncStream { _ in } }
    func capabilities() async -> EngineCapabilities { .standard }
    func diagnostics() async -> DiagnosticsSnapshot { DiagnosticsSnapshot() }
    func currentConfiguration() -> AudioRouterConfiguration {
        AudioRouterConfiguration(
            activeProfileID: currentSnap.activeProfileID ?? ProfileID(),
            profiles: currentSnap.profiles
        )
    }
    func setConfiguration(_ config: AudioRouterConfiguration) {}
}

@Suite("M16 Automation Hardening & Anti-Thrashing Acceptance Tests")
struct AutomationHardeningTests {

    private func makeBaseSnapshot() -> AudioRouterSnapshot {
        let prof1 = Profile(name: "Profile 1", isDefault: true)
        let prof2 = Profile(name: "Profile 2")
        let src = Source(displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(displayName: "Headphones", platformUID: "headphones-uid", kind: .physicalOutput)

        return AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [],
            graph: RoutingGraph(
                revision: StateRevision(rawValue: 1),
                sourceEntities: [src.id: src],
                destinationEntities: [dst.id: dst],
                routeEntities: [:]
            ),
            execution: .inactive,
            activeProfileID: prof1.id,
            profiles: [prof1, prof2]
        )
    }

    @Test("Gate 11: Storm Protection - Burst of 100 rapid events is debounced within 50ms window")
    func testGate11_StormProtection() async throws {
        let snapshot = makeBaseSnapshot()
        let engine = MockHardeningEngine(snapshot: snapshot)

        let rule = AutomationRule(
            name: "App Launch Rule",
            isEnabled: true,
            priority: 50,
            condition: .applicationLaunched(bundleID: "com.spotify.client"),
            action: .enableRoute(sourceSelector: .bundleID("com.spotify.client"), destinationSelector: .deviceUID("headphones-uid"))
        )

        let automation = AutomationEngine(engine: engine, rules: [rule])

        // Inject burst of 100 identical events rapidly without yielding time
        for _ in 0..<100 {
            await automation.evaluateCondition(.applicationLaunched(bundleID: "com.spotify.client"))
        }

        let debounced = await automation.getDebouncedEventCount()
        #expect(debounced >= 90, "Rapid burst of 100 events should be debounced heavily within 50ms window")

        let sent = engine.sentCommands
        #expect(sent.count == 1, "Only the first debounced event in the window should execute action")
    }

    @Test("Gate 12: Flapping Damping - Rapid device connect/disconnect events within 250ms hysteresis are damped")
    func testGate12_FlappingDamping() async throws {
        let snapshot = makeBaseSnapshot()
        let engine = MockHardeningEngine(snapshot: snapshot)

        let dev = Destination(displayName: "Bluetooth Earbuds", platformUID: "bt-earbuds", kind: .physicalOutput)
        let event = AudioRouterEvent.destinationAdded(dev)

        let automation = AutomationEngine(engine: engine, rules: [])

        // Send rapid flapping connect events within 250ms
        for _ in 0..<20 {
            await automation.handleEngineEvent(event)
        }

        let damped = await automation.getDampedFlappingCount()
        #expect(damped >= 15, "Device flapping within 250ms must be damped")
    }

    @Test("Gate 13: Anti-Oscillation - Competing rules toggling profiles are suppressed by 1,000ms cooldown")
    func testGate13_AntiOscillation() async throws {
        let snapshot = makeBaseSnapshot()
        let prof1ID = snapshot.profiles[0].id
        let prof2ID = snapshot.profiles[1].id
        let engine = MockHardeningEngine(snapshot: snapshot)

        let automation = AutomationEngine(engine: engine, rules: [])

        // First profile switch succeeds
        await automation.executeAction(.activateProfile(profileID: prof2ID))
        let sent1 = engine.sentCommands
        #expect(sent1.count == 1)

        // Immediate competing profile switch within 1,000ms cooldown must be suppressed
        await automation.executeAction(.activateProfile(profileID: prof1ID))

        let suppressed = await automation.getSuppressedOscillationsCount()
        #expect(suppressed == 1, "Competing profile switch within 1,000ms cooldown must be suppressed")

        let sent2 = engine.sentCommands
        #expect(sent2.count == 1, "Engine must not receive suppressed oscillating profile activation")
    }

    @Test("Gate 14: Shutdown Safety - Engine shutdown stops automation; zero actions fire post-shutdown")
    func testGate14_ShutdownSafety() async throws {
        let snapshot = makeBaseSnapshot()
        let engine = MockHardeningEngine(snapshot: snapshot)

        let rule = AutomationRule(
            name: "Test Rule",
            isEnabled: true,
            priority: 50,
            condition: .applicationLaunched(bundleID: "com.spotify.client"),
            action: .enableRoute(sourceSelector: .bundleID("com.spotify.client"), destinationSelector: .deviceUID("headphones-uid"))
        )

        let automation = AutomationEngine(engine: engine, rules: [rule])
        await automation.startListening()

        // Verify active
        let isDownBefore = await automation.isEngineShutdown()
        #expect(!isDownBefore)

        // Stop listening (shutdown)
        await automation.stopListening()

        let isDownAfter = await automation.isEngineShutdown()
        #expect(isDownAfter)

        // Attempt firing events and actions post-shutdown
        await automation.evaluateCondition(.applicationLaunched(bundleID: "com.spotify.client"))
        await automation.handleEngineEvent(.destinationAdded(snapshot.destinations[0]))
        await automation.executeAction(.enableRoute(sourceSelector: .bundleID("com.spotify.client"), destinationSelector: .deviceUID("headphones-uid")))

        let sent = engine.sentCommands
        #expect(sent.isEmpty, "Zero commands must be dispatched post-shutdown")
    }
}
