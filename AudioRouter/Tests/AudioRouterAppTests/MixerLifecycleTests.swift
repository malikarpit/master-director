import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("Mixer Window Lifecycle & Interaction Performance Tests")
struct MixerLifecycleTests {

    @Test("Gate 13: Window Lifecycle & State Restoration")
    @MainActor
    func testWindowLifecycleStateRestoration() async {
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(id: dstID, displayName: "AirPods", kind: .physicalOutput)
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID, enabled: true, gain: 0.75, balance: 0.2)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 5),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        )

        let mockEngine = MockMixerEngine(initialSnapshot: initialSnapshot)

        // Session 1: Window Open
        let vm1 = MixerViewModel(engine: mockEngine)
        await vm1.start()

        #expect(vm1.channels.count == 1)
        #expect(vm1.channels.first?.activeRoutes.first?.gain == 0.75)
        #expect(vm1.executionState.isActive == true)

        // Window Closed
        vm1.stop()

        // Background audio continues running; state remains in engine!
        let currentEngineSnapshot = await mockEngine.snapshot()
        #expect(currentEngineSnapshot.routes.count == 1)
        #expect(currentEngineSnapshot.routes.first?.gain == 0.75)

        // Session 2: Window Re-Opened (New ViewModel instance connected to same engine)
        let vm2 = MixerViewModel(engine: mockEngine)
        await vm2.start()

        #expect(vm2.channels.count == 1)
        #expect(vm2.channels.first?.title == "Spotify")
        #expect(vm2.channels.first?.activeRoutes.first?.gain == 0.75)
        #expect(vm2.channels.first?.activeRoutes.first?.balance == 0.2)
        #expect(vm2.executionState.isActive == true)

        vm2.stop()
    }

    @Test("Gate 15: 60 FPS Control Computation Benchmarks (< 1ms latency)")
    func testControlComputationSpeed() {
        // Benchmark fader position to dB conversion under rapid drag gestures (10,000 evaluations)
        let start = Date()
        for i in 0..<10_000 {
            let gain = Float(i % 1000) / 250.0
            let db = MixerCommandAdapter.linearToDB(gain)
            let _ = MixerCommandAdapter.dbToLinear(db)
            let _ = MixerCommandAdapter.formatDB(db)
        }
        let elapsedMs = Date().timeIntervalSince(start) * 1000.0

        // 10,000 iterations must easily complete in < 100 ms (< 0.01 ms per fader drag frame)
        #expect(elapsedMs < 100.0)
    }
}
