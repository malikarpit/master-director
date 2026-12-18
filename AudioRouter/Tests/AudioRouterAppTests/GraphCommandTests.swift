import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("M13 Graph Command & Validation Tests")
struct GraphCommandTests {

    @Test("Gate 8: Valid Connection Creation Dispatches CreateRouteCommand")
    @MainActor
    func testValidConnectionCreation() async {
        let srcID = SourceID()
        let dstID = DestinationID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        )

        let mockEngine = MockMixerEngine(initialSnapshot: initialSnapshot)
        let vm = GraphViewModel(engine: mockEngine)
        await vm.start()

        #expect(vm.nodes.count == 2)
        #expect(vm.connections.isEmpty)

        let srcNode = vm.nodes.first(where: { $0.sourceID == srcID })!
        let dstNode = vm.nodes.first(where: { $0.destinationID == dstID })!

        let srcPort = srcNode.outputPorts.first!
        let dstPort = dstNode.inputPorts.first!

        // 1. Start drag from source output port
        vm.startPortDrag(from: srcPort, at: srcNode.position)
        #expect(vm.connectionDrag != nil)

        // 2. Move near destination input port (within snap radius)
        let targetPos = vm.portPosition(for: dstPort, on: dstNode)
        vm.updatePortDrag(currentPoint: targetPos)

        #expect(vm.connectionDrag?.candidatePort == dstPort)
        #expect(vm.connectionDrag?.validationStatus.isValid == true)

        // 3. Drop wire to complete authoring
        await vm.endPortDrag()

        // 4. Verify command was sent and snapshot was updated
        let sent = await mockEngine.sentCommands
        #expect(sent.count == 1)
        if case .createRoute(let cmd) = sent.first {
            #expect(cmd.sourceID == srcID)
            #expect(cmd.destinationID == dstID)
        } else {
            Issue.record("Expected createRoute command")
        }

        #expect(vm.connections.count == 1)
        #expect(vm.connections.first?.sourceID == srcID)
        #expect(vm.connections.first?.destinationID == dstID)
    }

    @Test("Gate 9: Invalid Connection Attempt Rejection")
    @MainActor
    func testInvalidConnectionRejection() async {
        let srcID1 = SourceID()
        let srcID2 = SourceID()
        let dstID = DestinationID()

        let src1 = Source(id: srcID1, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let src2 = Source(id: srcID2, displayName: "Safari", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.apple.Safari"))
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput)

        let mockEngine = MockMixerEngine(initialSnapshot: AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src1, src2],
            destinations: [dst],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        ))

        let vm = GraphViewModel(engine: mockEngine)
        await vm.start()

        let srcNode1 = vm.nodes.first(where: { $0.sourceID == srcID1 })!
        let srcNode2 = vm.nodes.first(where: { $0.sourceID == srcID2 })!

        let portOut1 = srcNode1.outputPorts.first!
        let portOut2 = srcNode2.outputPorts.first!

        // Case A: Source-to-Source (same port type)
        let val1 = vm.validateConnection(from: portOut1, to: portOut2)
        #expect(val1.isValid == false)

        // Case B: Self-loop (same node)
        let val2 = vm.validateConnection(from: portOut1, to: portOut1)
        #expect(val2.isValid == false)

        // Ensure no command was dispatched
        let sent = await mockEngine.sentCommands
        #expect(sent.isEmpty)
    }

    @Test("Gate 10: Route Deletion Command Dispatch")
    @MainActor
    func testRouteDeletionDispatch() async {
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput)
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID)

        let mockEngine = MockMixerEngine(initialSnapshot: AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        ))

        let vm = GraphViewModel(engine: mockEngine)
        await vm.start()

        #expect(vm.connections.count == 1)
        vm.selection.select(routeID: routeID)

        // Delete the route
        await vm.deleteRoute(routeID: routeID)

        let sent = await mockEngine.sentCommands
        #expect(sent.count == 1)
        if case .deleteRoute(let cmd) = sent.first {
            #expect(cmd.routeID == routeID)
        } else {
            Issue.record("Expected deleteRoute command")
        }

        #expect(vm.connections.isEmpty)
        #expect(vm.selection.selectedRouteID == nil)
    }
}
