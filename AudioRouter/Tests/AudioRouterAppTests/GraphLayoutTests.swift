import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("M13 Graph Layout & Drag Isolation Tests")
struct GraphLayoutTests {

    @Test("Gate 4 & 5: Node Dragging Layout Independence and Command Isolation")
    func testNodeDragLayoutIndependence() {
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput)
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 5),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        )

        var layout = GraphLayoutState()
        let initialNodes = GraphCommandAdapter.buildNodes(from: initialSnapshot, layout: layout)
        let initialPos = initialNodes.first?.position ?? .zero

        // 1. Simulate visual drag of Spotify node
        let draggedPos = GraphPoint(x: initialPos.x + 150.0, y: initialPos.y + 80.0)
        layout.positions[NodeID(rawValue: srcID.rawValue)] = draggedPos

        let updatedNodes = GraphCommandAdapter.buildNodes(from: initialSnapshot, layout: layout)
        let updatedPos = updatedNodes.first?.position

        #expect(updatedPos == draggedPos)

        // 2. Critical Gate 5 Invariant:
        // Canonical snapshot must remain completely unchanged!
        #expect(initialSnapshot.revision == StateRevision(rawValue: 5))
        #expect(initialSnapshot.routes.count == 1)
        #expect(initialSnapshot.routes.first?.id == routeID)
        #expect(initialSnapshot.execution.isActive == true)
    }
}
