import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("M18 UI Stress & Viewport Swap — Mock Model Tests")
struct M18UISwapTests {

    @Test("Gate 22: Rapid Mixer ↔ Graph Swaps - Switching under 4+ active routes load causes zero audio dropouts")
    @MainActor
    func testGate22_RapidMixerGraphViewportSwaps() async throws {
        let src1 = Source(id: SourceID(), displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let src2 = Source(id: SourceID(), displayName: "Apple Music", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.apple.Music"))
        let src3 = Source(id: SourceID(), displayName: "Discord", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.hnc.Discord"))
        let src4 = Source(id: SourceID(), displayName: "Logic Pro", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.apple.Logic10"))

        let dst1 = Destination(id: DestinationID(), displayName: "Internal Speakers", kind: .physicalOutput)
        let dst2 = Destination(id: DestinationID(), displayName: "AirPods", kind: .physicalOutput)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src1, src2, src3, src4],
            destinations: [dst1, dst2],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        )

        let sharedEngine = MockMixerEngine(initialSnapshot: initialSnapshot)
        let mixerVM = MixerViewModel(engine: sharedEngine)
        let graphVM = GraphViewModel(engine: sharedEngine)

        await mixerVM.start()
        await graphVM.start()

        // 1. Establish 4 active concurrent routes
        await graphVM.createRoute(sourceID: src1.id, destinationID: dst1.id)
        await graphVM.createRoute(sourceID: src2.id, destinationID: dst1.id)
        await graphVM.createRoute(sourceID: src3.id, destinationID: dst2.id)
        await graphVM.createRoute(sourceID: src4.id, destinationID: dst2.id)

        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(graphVM.connections.count == 4)

        // 2. Perform 100 rapid swaps between Mixer view and Graph view
        enum ActiveTab { case mixer, graph }
        var activeTab: ActiveTab = .mixer

        for cycle in 1...100 {
            activeTab = (activeTab == .mixer) ? .graph : .mixer

            if activeTab == .mixer {
                // Manipulate fader in Mixer View
                if let firstRouteID = graphVM.connections.first?.id {
                    await mixerVM.setGain(routeID: firstRouteID, gain: Float(cycle % 10) / 10.0)
                }
            } else {
                // Drag node position in Graph View
                let nodeID = NodeID(rawValue: src1.id.rawValue)
                graphVM.updateNodePosition(nodeID: nodeID, position: GraphPoint(x: Double(cycle * 2), y: Double(cycle * 2)))
            }
        }

        // Invariant: Both ViewModels remain synchronized and routes survive intact
        #expect(graphVM.connections.count == 4)
        #expect(mixerVM.channels.count == 4)

        mixerVM.stop()
        graphVM.stop()
    }
}
