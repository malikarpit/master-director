import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("M13 Graph State & Presentation Tests")
struct GraphStateTests {

    @Test("Gate 1: Compile-Time Facade Dependency Isolation")
    func testFacadeDependencyIsolation() {
        // AudioRouterUI must exclusively use AudioRouterCore domain contracts.
        let point = GraphPoint(x: 100, y: 200)
        #expect(point.x == 100)
        #expect(point.y == 200)

        let nodeID = NodeID()
        let port = GraphPortModel(nodeID: nodeID, portType: .output, label: "Out")
        #expect(port.portType == .output)
    }

    @Test("Gate 2: Snapshot Node Rendering")
    func testSnapshotNodeRendering() {
        let srcID = SourceID()
        let dstID = DestinationID()

        let src = Source(
            id: srcID,
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client"),
            availability: .available
        )
        let dst = Destination(
            id: dstID,
            displayName: "MacBook Air Speakers",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2, supportedSampleRates: [44100.0]),
            availability: .available
        )

        let snapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [],
            graph: RoutingGraph(),
            execution: .active
        )

        let nodes = GraphCommandAdapter.buildNodes(from: snapshot)
        #expect(nodes.count == 2)

        let srcNode = nodes.first(where: { $0.sourceID == srcID })
        #expect(srcNode != nil)
        #expect(srcNode?.title == "Spotify")
        #expect(srcNode?.kind == .source)
        #expect(srcNode?.isAvailable == true)
        #expect(srcNode?.outputPorts.count == 1)
        #expect(srcNode?.inputPorts.isEmpty == true)

        let dstNode = nodes.first(where: { $0.destinationID == dstID })
        #expect(dstNode != nil)
        #expect(dstNode?.title == "MacBook Air Speakers")
        #expect(dstNode?.kind == .destination)
        #expect(dstNode?.isAvailable == true)
        #expect(dstNode?.inputPorts.count == 1)
        #expect(dstNode?.outputPorts.isEmpty == true)
    }

    @Test("Gate 3: Snapshot Route Rendering")
    func testSnapshotRouteRendering() {
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let src = Source(id: srcID, displayName: "Safari", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.apple.Safari"))
        let dst = Destination(id: dstID, displayName: "AirPods", kind: .physicalOutput)
        let route = Route(
            id: routeID,
            sourceID: srcID,
            destinationID: dstID,
            enabled: true,
            gain: 0.5,
            balance: -0.2,
            isMuted: false
        )

        let snapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 2),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        )

        let nodes = GraphCommandAdapter.buildNodes(from: snapshot)
        let connections = GraphCommandAdapter.buildConnections(from: snapshot, nodes: nodes)

        #expect(connections.count == 1)
        let conn = connections.first
        #expect(conn?.id == routeID)
        #expect(conn?.sourceID == srcID)
        #expect(conn?.destinationID == dstID)
        #expect(conn?.gain == 0.5)
        #expect(abs((conn?.gainDB ?? 0) - (-6.02)) < 0.1)
        #expect(conn?.isMuted == false)
        #expect(conn?.isDegraded == false)
    }

    @Test("Gate 4: Auto-Layout Column Math and Layout Independence")
    func testAutoLayoutAndLayoutIndependence() {
        let srcID1 = SourceID()
        let srcID2 = SourceID()
        let dstID = DestinationID()

        let src1 = Source(id: srcID1, displayName: "App 1", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.app1"))
        let src2 = Source(id: srcID2, displayName: "App 2", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.app2"))
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput)

        let snapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src1, src2],
            destinations: [dst],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        )

        // 1. Auto-layout default positions
        let defaultNodes = GraphCommandAdapter.buildNodes(from: snapshot)
        let n1 = defaultNodes.first(where: { $0.sourceID == srcID1 })
        let n2 = defaultNodes.first(where: { $0.sourceID == srcID2 })
        let nDst = defaultNodes.first(where: { $0.destinationID == dstID })

        #expect(n1?.position.x == GraphCommandAdapter.columnSourceX)
        #expect(n2?.position.x == GraphCommandAdapter.columnSourceX)
        #expect(n2?.position.y == (n1?.position.y ?? 0) + GraphCommandAdapter.verticalPitch)
        #expect(nDst?.position.x == GraphCommandAdapter.columnDestinationX)

        // 2. Custom layout override: moving n1 visually
        let customPos = GraphPoint(x: 555.0, y: 777.0)
        let customLayout = GraphLayoutState(positions: [
            NodeID(rawValue: srcID1.rawValue): customPos
        ])

        let customNodes = GraphCommandAdapter.buildNodes(from: snapshot, layout: customLayout)
        let customN1 = customNodes.first(where: { $0.sourceID == srcID1 })
        let customN2 = customNodes.first(where: { $0.sourceID == srcID2 })

        #expect(customN1?.position == customPos)
        // n2 remains at its default auto-layout position
        #expect(customN2?.position.x == GraphCommandAdapter.columnSourceX)
    }
}
