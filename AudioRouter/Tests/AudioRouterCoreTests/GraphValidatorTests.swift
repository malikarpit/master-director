import Testing
import Foundation
@testable import AudioRouterCore

@Suite("GraphValidator & Canonical Topology Tests")
struct GraphValidatorTests {

    private func makeEndpoints() -> (source: Source, destination: Destination) {
        let srcID = SourceID()
        let dstID = DestinationID()
        let source = Source(
            id: srcID,
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client")
        )
        let destination = Destination(
            id: dstID,
            displayName: "AirPods Max",
            kind: .physicalOutput
        )
        return (source, destination)
    }

    // ── Valid Topology Tests ──

    @Test("Valid 1-to-1 route passes validation")
    func testValidDirectRoutePasses() throws {
        let (src, dst) = makeEndpoints()
        let route = Route(sourceID: src.id, destinationID: dst.id)
        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            routeEntities: [route.id: route]
        )

        let validator = GraphValidator()
        #expect(throws: Never.self) {
            try validator.validate(graph: graph)
        }
    }

    @Test("Valid 1-to-many fan-out routes pass validation")
    func testValidFanOutPasses() throws {
        let (src, dst1) = makeEndpoints()
        let dst2 = Destination(id: DestinationID(), displayName: "Speakers", kind: .physicalOutput)

        let route1 = Route(sourceID: src.id, destinationID: dst1.id)
        let route2 = Route(sourceID: src.id, destinationID: dst2.id)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src.id: src],
            destinationEntities: [dst1.id: dst1, dst2.id: dst2],
            routeEntities: [route1.id: route1, route2.id: route2]
        )

        let validator = GraphValidator()
        #expect(throws: Never.self) {
            try validator.validate(graph: graph)
        }
    }

    @Test("Valid many-to-1 fan-in routes pass validation")
    func testValidFanInPasses() throws {
        let (src1, dst) = makeEndpoints()
        let src2 = Source(
            id: SourceID(),
            displayName: "Safari",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.apple.Safari")
        )

        let route1 = Route(sourceID: src1.id, destinationID: dst.id)
        let route2 = Route(sourceID: src2.id, destinationID: dst.id)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src1.id: src1, src2.id: src2],
            destinationEntities: [dst.id: dst],
            routeEntities: [route1.id: route1, route2.id: route2]
        )

        let validator = GraphValidator()
        #expect(throws: Never.self) {
            try validator.validate(graph: graph)
        }
    }

    @Test("Diamond DAG pattern passes without false cycle detection")
    func testDiamondDAGPasses() throws {
        // A -> B, A -> C, B -> D, C -> D
        let nodeA = UUID()
        let nodeB = UUID()
        let nodeC = UUID()
        let nodeD = UUID()

        let rAB = Route(sourceID: SourceID(rawValue: nodeA), destinationID: DestinationID(rawValue: nodeB))
        let rAC = Route(sourceID: SourceID(rawValue: nodeA), destinationID: DestinationID(rawValue: nodeC))
        let rBD = Route(sourceID: SourceID(rawValue: nodeB), destinationID: DestinationID(rawValue: nodeD))
        let rCD = Route(sourceID: SourceID(rawValue: nodeC), destinationID: DestinationID(rawValue: nodeD))

        let validator = GraphValidator()
        #expect(throws: Never.self) {
            try validator.validate(routes: [rAB, rAC, rBD, rCD])
        }
    }

    // ── Error Detection Tests ──

    @Test("Self-loop route throws selfLoop error")
    func testSelfLoopThrows() {
        let commonID = UUID()
        let route = Route(
            sourceID: SourceID(rawValue: commonID),
            destinationID: DestinationID(rawValue: commonID)
        )

        let validator = GraphValidator()
        #expect {
            try validator.validate(routes: [route])
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .selfLoop(let nodeID) = validationErr else {
                return false
            }
            return nodeID.rawValue == commonID
        }
    }

    @Test("Direct 2-node cycle throws cycleDetected error")
    func testDirectTwoNodeCycleThrows() {
        let nodeA = UUID()
        let nodeB = UUID()

        let route1 = Route(sourceID: SourceID(rawValue: nodeA), destinationID: DestinationID(rawValue: nodeB))
        let route2 = Route(sourceID: SourceID(rawValue: nodeB), destinationID: DestinationID(rawValue: nodeA))

        let validator = GraphValidator()
        #expect {
            try validator.validate(routes: [route1, route2])
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .cycleDetected = validationErr else {
                return false
            }
            return true
        }
    }

    @Test("Transitive 3-node cycle throws cycleDetected error")
    func testTransitiveThreeNodeCycleThrows() {
        let nodeA = UUID()
        let nodeB = UUID()
        let nodeC = UUID()

        let rAB = Route(sourceID: SourceID(rawValue: nodeA), destinationID: DestinationID(rawValue: nodeB))
        let rBC = Route(sourceID: SourceID(rawValue: nodeB), destinationID: DestinationID(rawValue: nodeC))
        let rCA = Route(sourceID: SourceID(rawValue: nodeC), destinationID: DestinationID(rawValue: nodeA))

        let validator = GraphValidator()
        #expect {
            try validator.validate(routes: [rAB, rBC, rCA])
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .cycleDetected = validationErr else {
                return false
            }
            return true
        }
    }

    @Test("Missing source throws missingSource error")
    func testMissingSourceThrows() {
        let (src, dst) = makeEndpoints()
        let unknownSrcID = SourceID()
        let route = Route(sourceID: unknownSrcID, destinationID: dst.id)
        let graph = RoutingGraph(
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            routeEntities: [route.id: route]
        )

        let validator = GraphValidator()
        #expect {
            try validator.validate(graph: graph)
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .missingSource(let id) = validationErr else {
                return false
            }
            return id == unknownSrcID
        }
    }

    @Test("Missing destination throws missingDestination error")
    func testMissingDestinationThrows() {
        let (src, dst) = makeEndpoints()
        let unknownDstID = DestinationID()
        let route = Route(sourceID: src.id, destinationID: unknownDstID)
        let graph = RoutingGraph(
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            routeEntities: [route.id: route]
        )

        let validator = GraphValidator()
        #expect {
            try validator.validate(graph: graph)
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .missingDestination(let id) = validationErr else {
                return false
            }
            return id == unknownDstID
        }
    }

    @Test("Missing route throws missingRoute error")
    func testMissingRouteThrows() {
        let (src, dst) = makeEndpoints()
        let missingRouteID = RouteID()
        let validator = GraphValidator()
        #expect {
            try validator.validate(
                graph: RoutingGraph(
                    sourceEntities: [src.id: src],
                    destinationEntities: [dst.id: dst],
                    routeEntities: [missingRouteID: Route(id: missingRouteID, sourceID: src.id, destinationID: dst.id)]
                ),
                sources: [src.id: src],
                destinations: [dst.id: dst],
                routes: [:]
            )
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .missingRoute(let id) = validationErr else {
                return false
            }
            return id == missingRouteID
        }
    }

    @Test("Duplicate route connection throws duplicateRoute error")
    func testDuplicateRouteThrows() {
        let (src, dst) = makeEndpoints()
        let route1 = Route(sourceID: src.id, destinationID: dst.id)
        let route2 = Route(sourceID: src.id, destinationID: dst.id)
        let graph = RoutingGraph(
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            routeEntities: [route1.id: route1, route2.id: route2]
        )

        let validator = GraphValidator()
        #expect {
            try validator.validate(graph: graph)
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .duplicateRoute = validationErr else {
                return false
            }
            return true
        }
    }

    @Test("Invalid gain or balance throws invalidRouteParameters")
    func testInvalidParametersThrows() {
        let (src, dst) = makeEndpoints()
        let routeNegativeGain = Route(sourceID: src.id, destinationID: dst.id, gain: -0.1)
        let routeExcessGain = Route(sourceID: src.id, destinationID: dst.id, gain: 2.1)
        let routeNaNBalance = Route(sourceID: src.id, destinationID: dst.id, balance: Float.nan)

        let validator = GraphValidator()
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [routeNegativeGain])
        }
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [routeExcessGain])
        }
        #expect(throws: AudioRouterError.self) {
            try validator.validate(routes: [routeNaNBalance])
        }
    }

    @Test("Incompatible connection throws incompatibleConnection error")
    func testIncompatibleConnectionThrows() {
        let (src, dst1) = makeEndpoints()
        let dst2 = Destination(id: DestinationID(), displayName: "Headphones", kind: .physicalOutput)

        // 1. Destination attempting to act as source
        let destAsSourceRoute = Route(
            sourceID: SourceID(rawValue: dst1.id.rawValue),
            destinationID: dst2.id
        )

        let validator = GraphValidator()
        #expect {
            try validator.validate(
                routes: [destAsSourceRoute],
                knownSources: [src.id],
                knownDestinations: [dst1.id, dst2.id]
            )
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .incompatibleConnection = validationErr else {
                return false
            }
            return true
        }

        // 2. Source attempting to act as destination
        let src2 = Source(
            id: SourceID(),
            displayName: "Music",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.apple.Music")
        )
        let srcAsDestRoute = Route(
            sourceID: src.id,
            destinationID: DestinationID(rawValue: src2.id.rawValue)
        )
        #expect {
            try validator.validate(
                routes: [srcAsDestRoute],
                knownSources: [src.id, src2.id],
                knownDestinations: [dst1.id]
            )
        } throws: { error in
            guard case AudioRouterError.graphValidationError(let validationErr) = error,
                  case .incompatibleConnection = validationErr else {
                return false
            }
            return true
        }
    }

    // ── RoutingGraph Functional Mutations & Catalog Tests ──

    @Test("RoutingGraph functional mutations increment revisions and maintain collections")
    func testRoutingGraphFunctionalMutations() throws {
        let initialGraph = RoutingGraph()
        #expect(initialGraph.revision.rawValue == 1)

        let srcID = SourceID()
        let g1 = try initialGraph.adding(source: srcID)
        #expect(g1.revision.rawValue == 2)
        #expect(g1.sources.contains(srcID))

        let dstID = DestinationID()
        let g2 = try g1.adding(destination: dstID)
        #expect(g2.revision.rawValue == 3)
        #expect(g2.destinations.contains(dstID))

        let routeID = RouteID()
        let g3 = try g2.adding(route: routeID)
        #expect(g3.revision.rawValue == 4)
        #expect(g3.routes.contains(routeID))

        let g4 = try g3.removing(route: routeID)
        #expect(g4.revision.rawValue == 5)
        #expect(!g4.routes.contains(routeID))

        let busNode = GraphNode.bus(BusNode(displayName: "Main Mix Bus", channelCount: 2))
        let g5 = try g4.adding(graphNode: busNode)
        #expect(g5.revision.rawValue == 6)
        #expect(g5.nodes.contains(busNode.nodeID))
        #expect(g5.nodeCatalog[busNode.nodeID] != nil)
    }

    @Test("RoutingGraph removing source/destination with active routes preserves dormant routes")
    func testDormantRoutePreservationOnEndpointRemoval() throws {
        let (src, dst) = makeEndpoints()
        let route = Route(sourceID: src.id, destinationID: dst.id)
        let graph = try RoutingGraph()
            .adding(sourceEntity: src)
            .adding(destinationEntity: dst)
            .adding(routeEntity: route)

        #expect(graph.routes.count == 1)

        // Removing source while route exists preserves route in unavailable state
        let gWithoutSource = try graph.removing(source: src.id)
        #expect(gWithoutSource.routes.contains(route.id))
        #expect(gWithoutSource.routeEntities[route.id]?.actualState == .unavailable)
        #expect(gWithoutSource.routeEntities[route.id]?.failureReasonCode == .sourceProcessTerminated)
        #expect(gWithoutSource.sourceEntities[src.id]?.availability == .unavailable(reason: .processTerminated))

        // Removing destination while route exists preserves route in unavailable state
        let gWithoutDest = try graph.removing(destination: dst.id)
        #expect(gWithoutDest.routes.contains(route.id))
        #expect(gWithoutDest.routeEntities[route.id]?.actualState == .unavailable)
        #expect(gWithoutDest.routeEntities[route.id]?.failureReasonCode == .destinationDisconnected)
        #expect(gWithoutDest.destinationEntities[dst.id]?.availability == .unavailable(reason: .deviceDisconnected))

        // When route is first removed, removing source prunes it cleanly
        let gClean = try (try graph.removing(route: route.id)).removing(source: src.id)
        #expect(!gClean.sources.contains(src.id))
        #expect(!gClean.nodes.contains(NodeID(rawValue: src.id.rawValue)))
    }

    @Test("GraphValidator strictly rejects endpoints missing from nodeCatalog")
    func testCatalogEndpointCompleteness() throws {
        let (src, dst) = makeEndpoints()
        // Graph constructed with nodeCatalog missing the source node
        let invalidCatalogGraph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            routeEntities: [:],
            nodeCatalog: [NodeID(rawValue: dst.id.rawValue): .destination(DestinationNode(id: dst.id, displayName: dst.displayName))]
        )

        let validator = GraphValidator()
        #expect(throws: AudioRouterError.self) {
            try validator.validate(graph: invalidCatalogGraph)
        }
    }

    // ── GraphNode Structural Invariants Tests ──

    @Test("GraphNode structural invariants conform to specification")
    func testGraphNodeInvariants() {
        let src = GraphNode.source(SourceNode(displayName: "App"))
        #expect(src.canHaveInputs == false)
        #expect(src.canHaveOutputs == true)
        #expect(src.nodeType == .source)

        let dst = GraphNode.destination(DestinationNode(displayName: "Speaker"))
        #expect(dst.canHaveInputs == true)
        #expect(dst.canHaveOutputs == false)
        #expect(dst.nodeType == .destination)

        let bus = GraphNode.bus(BusNode(displayName: "Bus"))
        #expect(bus.canHaveInputs == true)
        #expect(bus.canHaveOutputs == true)
        #expect(bus.nodeType == .bus)

        let mixer = GraphNode.mixer(MixerNode(displayName: "Mixer"))
        #expect(mixer.canHaveInputs == true)
        #expect(mixer.canHaveOutputs == true)
        #expect(mixer.nodeType == .mixer)

        let splitter = GraphNode.splitter(SplitterNode(displayName: "Splitter"))
        #expect(splitter.canHaveInputs == true)
        #expect(splitter.canHaveOutputs == true)
        #expect(splitter.nodeType == .splitter)

        let proc = GraphNode.processor(ProcessorNode(displayName: "EQ", kind: "biquad"))
        #expect(proc.canHaveInputs == true)
        #expect(proc.canHaveOutputs == true)
        #expect(proc.nodeType == .processor)
    }

    @Test("GraphValidator supports intermediate node routing (Bus, Mixer, Splitter, Processor) and DAG connections")
    func testIntermediateNodeRoutingAndDAGConnections() throws {
        let validator = GraphValidator()
        let (src, dst) = makeEndpoints()
        let busNode = GraphNode.bus(BusNode(displayName: "Submix Bus", channelCount: 2))

        let srcNode = GraphNode.source(SourceNode(id: src.id, displayName: src.displayName))
        let dstNode = GraphNode.destination(DestinationNode(id: dst.id, displayName: dst.displayName))

        // 1. Route with bus as source and bus as destination passes in Phase 2
        let busAsSourceRoute = Route(
            id: RouteID(),
            sourceID: SourceID(rawValue: busNode.id),
            destinationID: dst.id
        )
        let graphWithBusSource = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            routeEntities: [busAsSourceRoute.id: busAsSourceRoute],
            nodeCatalog: [
                srcNode.nodeID: srcNode,
                dstNode.nodeID: dstNode,
                busNode.nodeID: busNode
            ]
        )
        #expect(throws: Never.self) {
            try validator.validate(graph: graphWithBusSource)
        }

        // 2. DAGConnection between intermediate nodes and endpoints passes
        let dagConn = DAGConnection(
            sourceNodeID: srcNode.nodeID,
            destinationNodeID: busNode.nodeID,
            gain: 1.0,
            pan: 0.0
        )
        let graphWithDAG = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            nodeCatalog: [
                srcNode.nodeID: srcNode,
                dstNode.nodeID: dstNode,
                busNode.nodeID: busNode
            ],
            connections: [dagConn]
        )
        #expect(throws: Never.self) {
            try validator.validate(graph: graphWithDAG)
        }

        // 3. Destination as source or Source as destination is rejected
        let invalidConn = DAGConnection(
            sourceNodeID: dstNode.nodeID,
            destinationNodeID: srcNode.nodeID
        )
        let invalidGraph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [src.id: src],
            destinationEntities: [dst.id: dst],
            nodeCatalog: [
                srcNode.nodeID: srcNode,
                dstNode.nodeID: dstNode
            ],
            connections: [invalidConn]
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validate(graph: invalidGraph)
        }
    }

    @Test("GraphValidator strictly enforces exact endpoint types (.source and .destination)")
    func testStrictEndpointTypeEnforcement() throws {
        let validator = GraphValidator()
        let busID = NodeID()
        let busNode = GraphNode.bus(BusNode(id: BusID(rawValue: busID.rawValue), displayName: "Bus Node", channelCount: 2))

        // Attempting to place a BusNode in the source catalog slot
        let invalidSourceGraph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [SourceID(rawValue: busID.rawValue): Source(id: SourceID(rawValue: busID.rawValue), displayName: "Bus as Source", kind: .application, identity: SourceIdentity())],
            destinationEntities: [:],
            routeEntities: [:],
            nodeCatalog: [busID: busNode]
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validateGraphInvariants(graph: invalidSourceGraph)
        }

        // Attempting to place a BusNode in the destination catalog slot
        let invalidDestGraph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [:],
            destinationEntities: [DestinationID(rawValue: busID.rawValue): Destination(id: DestinationID(rawValue: busID.rawValue), displayName: "Bus as Destination", kind: .physicalOutput)],
            routeEntities: [:],
            nodeCatalog: [busID: busNode]
        )
        #expect(throws: AudioRouterError.self) {
            try validator.validateGraphInvariants(graph: invalidDestGraph)
        }
    }
}
