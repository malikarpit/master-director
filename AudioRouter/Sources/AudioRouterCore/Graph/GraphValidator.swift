import Foundation

/// Shared structural validator for all canonical graph representations.
/// Enforces acyclicity (3-color DFS), endpoint validity, self-loop prevention,
/// parameter bounds, and topological constraints.
public struct GraphValidator: Sendable {
    public init() {}

    /// Validates a canonical RoutingGraph using its embedded domain entities.
    public func validate(graph: RoutingGraph) throws {
        try validate(
            graph: graph,
            sources: graph.sourceEntities,
            destinations: graph.destinationEntities,
            routes: graph.routeEntities
        )
    }

    /// Internal helper: validates a canonical RoutingGraph with domain registries.
    internal func validate(
        graph: RoutingGraph,
        sources: [SourceID: Source],
        destinations: [DestinationID: Destination],
        routes: [RouteID: Route]
    ) throws {
        try validateGraphInvariants(graph: graph)

        let graphSourceIDs = Set(graph.sources)
        let graphDestinationIDs = Set(graph.destinations)
        let graphNodeIDs = Set(graph.nodes)

        // Enforce full identity and metadata equivalence between catalog and domain registries
        for srcID in graph.sources {
            guard let src = sources[srcID] else {
                throw AudioRouterError.graphValidationError(.missingSource(srcID))
            }
            guard let node = graph.nodeCatalog[NodeID(rawValue: srcID.rawValue)] else {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: srcID.rawValue)))
            }
            guard case .source(let sourceNode) = node else {
                throw AudioRouterError.graphValidationError(.invalidNodeConfiguration(nodeID: node.nodeID, reason: "Catalog node for source \(srcID) is not a SourceNode"))
            }
            guard sourceNode.id == srcID else {
                throw AudioRouterError.graphValidationError(.invalidNodeConfiguration(nodeID: node.nodeID, reason: "Source ID mismatch between catalog and domain"))
            }
            guard sourceNode.displayName == src.displayName else {
                throw AudioRouterError.graphValidationError(.invalidNodeConfiguration(nodeID: node.nodeID, reason: "Source displayName mismatch between catalog and domain"))
            }
        }

        for dstID in graph.destinations {
            guard let dst = destinations[dstID] else {
                throw AudioRouterError.graphValidationError(.missingDestination(dstID))
            }
            guard let node = graph.nodeCatalog[NodeID(rawValue: dstID.rawValue)] else {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: dstID.rawValue)))
            }
            guard case .destination(let destNode) = node else {
                throw AudioRouterError.graphValidationError(.invalidNodeConfiguration(nodeID: node.nodeID, reason: "Catalog node for destination \(dstID) is not a DestinationNode"))
            }
            guard destNode.id == dstID else {
                throw AudioRouterError.graphValidationError(.invalidNodeConfiguration(nodeID: node.nodeID, reason: "Destination ID mismatch between catalog and domain"))
            }
            guard destNode.displayName == dst.displayName else {
                throw AudioRouterError.graphValidationError(.invalidNodeConfiguration(nodeID: node.nodeID, reason: "Destination displayName mismatch between catalog and domain"))
            }
        }

        for (_, node) in graph.nodeCatalog {
            switch node {
            case .source(let s):
                guard graphSourceIDs.contains(s.id), sources[s.id] != nil else {
                    throw AudioRouterError.graphValidationError(.missingSource(s.id))
                }
            case .destination(let d):
                guard graphDestinationIDs.contains(d.id), destinations[d.id] != nil else {
                    throw AudioRouterError.graphValidationError(.missingDestination(d.id))
                }
            case .bus, .mixer, .splitter, .processor:
                break
            }
        }

        var connections: Set<RouteConnection> = []
        var validatedRoutes: [Route] = []

        for routeID in graph.routes {
            guard let route = routes[routeID] else {
                throw AudioRouterError.graphValidationError(.missingRoute(routeID))
            }

            // Incompatible connection check between known sources and destinations
            if graphDestinationIDs.contains(DestinationID(rawValue: route.sourceID.rawValue)) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(source: route.sourceID, destination: route.destinationID)
                )
            }
            if graphSourceIDs.contains(SourceID(rawValue: route.destinationID.rawValue)) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(source: route.sourceID, destination: route.destinationID)
                )
            }

            // Source endpoint & capability check
            var sourceChannelCount: Int? = nil
            if let sourceNode = graph.nodeCatalog[NodeID(rawValue: route.sourceID.rawValue)] {
                guard sourceNode.canHaveOutputs else {
                    throw AudioRouterError.graphValidationError(
                        .unsupportedTopology(reason: "Route \(route.id) source \(route.sourceID) cannot produce audio outputs (type: \(sourceNode.nodeType))")
                    )
                }
                switch sourceNode {
                case .source(let s):
                    if let src = sources[s.id] {
                        sourceChannelCount = src.format.map { Int($0.channelCount) }
                    }
                case .bus(let b):
                    sourceChannelCount = b.channelCount
                case .mixer(let m):
                    sourceChannelCount = m.channelCount
                case .splitter(let sp):
                    sourceChannelCount = sp.channelCount
                case .processor:
                    sourceChannelCount = 2
                case .destination:
                    break
                }
            } else if graphSourceIDs.contains(route.sourceID), let src = sources[route.sourceID] {
                sourceChannelCount = src.format.map { Int($0.channelCount) }
            } else if graphSourceIDs.contains(route.sourceID) {
                // Legacy source without format
            } else if graphNodeIDs.contains(NodeID(rawValue: route.sourceID.rawValue)) {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: route.sourceID.rawValue)))
            } else {
                throw AudioRouterError.graphValidationError(.missingSource(route.sourceID))
            }

            // Destination endpoint & capability check
            var destinationChannelCount: Int? = nil
            if let destNode = graph.nodeCatalog[NodeID(rawValue: route.destinationID.rawValue)] {
                guard destNode.canHaveInputs else {
                    throw AudioRouterError.graphValidationError(
                        .unsupportedTopology(reason: "Route \(route.id) destination \(route.destinationID) cannot receive audio inputs (type: \(destNode.nodeType))")
                    )
                }
                switch destNode {
                case .destination(let d):
                    destinationChannelCount = d.capabilities.outputChannelCount
                case .bus(let b):
                    destinationChannelCount = b.channelCount
                case .mixer(let m):
                    destinationChannelCount = m.channelCount
                case .splitter(let sp):
                    destinationChannelCount = sp.channelCount
                case .processor:
                    destinationChannelCount = 2
                case .source:
                    break
                }
            } else if graphDestinationIDs.contains(route.destinationID), let dst = destinations[route.destinationID] {
                destinationChannelCount = dst.capabilities.outputChannelCount
            } else if graphDestinationIDs.contains(route.destinationID) {
                // Legacy destination without capabilities
            } else if graphNodeIDs.contains(NodeID(rawValue: route.destinationID.rawValue)) {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: route.destinationID.rawValue)))
            } else {
                throw AudioRouterError.graphValidationError(.missingDestination(route.destinationID))
            }

            try validateConnection(
                route,
                connections: &connections,
                sourceChannelCount: sourceChannelCount,
                destinationChannelCount: destinationChannelCount
            )
            validatedRoutes.append(route)
        }

        try validateDAGConnections(graph: graph, sources: sources, destinations: destinations, activeRoutes: validatedRoutes)
        try detectCycles(routes: validatedRoutes, connections: graph.connections)
    }

    /// Internal helper: validates a RoutingGraph against a list of Route value objects.
    internal func validate(
        graph: RoutingGraph,
        routes: [Route]
    ) throws {
        try validateGraphInvariants(graph: graph)

        let sourceIDs = Set(graph.sources)
        let destinationIDs = Set(graph.destinations)
        let nodeIDs = Set(graph.nodes)

        let routeMap = Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0) })
        var connections: Set<RouteConnection> = []
        var activeRoutes: [Route] = []

        for routeID in graph.routes {
            guard let route = routeMap[routeID] else {
                throw AudioRouterError.graphValidationError(.missingRoute(routeID))
            }

            if destinationIDs.contains(DestinationID(rawValue: route.sourceID.rawValue)) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(source: route.sourceID, destination: route.destinationID)
                )
            }
            if sourceIDs.contains(SourceID(rawValue: route.destinationID.rawValue)) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(source: route.sourceID, destination: route.destinationID)
                )
            }

            var sourceChannelCount: Int? = nil
            if let sourceNode = graph.nodeCatalog[NodeID(rawValue: route.sourceID.rawValue)] {
                guard sourceNode.canHaveOutputs else {
                    throw AudioRouterError.graphValidationError(
                        .unsupportedTopology(reason: "Route \(route.id) source \(route.sourceID) cannot produce audio outputs (type: \(sourceNode.nodeType))")
                    )
                }
                switch sourceNode {
                case .source(let s):
                    if let src = graph.sourceEntities[s.id] {
                        sourceChannelCount = src.format.map { Int($0.channelCount) }
                    }
                case .bus(let b):
                    sourceChannelCount = b.channelCount
                case .mixer(let m):
                    sourceChannelCount = m.channelCount
                case .splitter(let sp):
                    sourceChannelCount = sp.channelCount
                case .processor:
                    sourceChannelCount = 2
                case .destination:
                    break
                }
            } else if sourceIDs.contains(route.sourceID) {
                // Known source endpoint
            } else if nodeIDs.contains(NodeID(rawValue: route.sourceID.rawValue)) {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: route.sourceID.rawValue)))
            } else {
                throw AudioRouterError.graphValidationError(.missingSource(route.sourceID))
            }

            var destinationChannelCount: Int? = nil
            if let destNode = graph.nodeCatalog[NodeID(rawValue: route.destinationID.rawValue)] {
                guard destNode.canHaveInputs else {
                    throw AudioRouterError.graphValidationError(
                        .unsupportedTopology(reason: "Route \(route.id) destination \(route.destinationID) cannot receive audio inputs (type: \(destNode.nodeType))")
                    )
                }
                switch destNode {
                case .destination(let d):
                    destinationChannelCount = d.capabilities.outputChannelCount
                case .bus(let b):
                    destinationChannelCount = b.channelCount
                case .mixer(let m):
                    destinationChannelCount = m.channelCount
                case .splitter(let sp):
                    destinationChannelCount = sp.channelCount
                case .processor:
                    destinationChannelCount = 2
                case .source:
                    break
                }
            } else if destinationIDs.contains(route.destinationID) {
                // Known destination endpoint
            } else if nodeIDs.contains(NodeID(rawValue: route.destinationID.rawValue)) {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: route.destinationID.rawValue)))
            } else {
                throw AudioRouterError.graphValidationError(.missingDestination(route.destinationID))
            }

            try validateConnection(
                route,
                connections: &connections,
                sourceChannelCount: sourceChannelCount,
                destinationChannelCount: destinationChannelCount
            )
            activeRoutes.append(route)
        }

        try validateDAGConnections(graph: graph, sources: graph.sourceEntities, destinations: graph.destinationEntities, activeRoutes: activeRoutes)
        try detectCycles(routes: activeRoutes, connections: graph.connections)
    }

    /// Direct validation of a route collection without a graph container (internal test utility).
    internal func validate(
        routes: [Route],
        knownSources: Set<SourceID>? = nil,
        knownDestinations: Set<DestinationID>? = nil
    ) throws {
        var connections: Set<RouteConnection> = []

        for route in routes {
            // If knownDestinations contains route.sourceID, it's an incompatible connection
            if let knownDestinations, knownDestinations.contains(DestinationID(rawValue: route.sourceID.rawValue)) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(source: route.sourceID, destination: route.destinationID)
                )
            }
            // If knownSources contains route.destinationID, it's an incompatible connection
            if let knownSources, knownSources.contains(SourceID(rawValue: route.destinationID.rawValue)) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(source: route.sourceID, destination: route.destinationID)
                )
            }

            if let knownSources, !knownSources.contains(route.sourceID) {
                throw AudioRouterError.graphValidationError(.missingSource(route.sourceID))
            }
            if let knownDestinations, !knownDestinations.contains(route.destinationID) {
                throw AudioRouterError.graphValidationError(.missingDestination(route.destinationID))
            }
            try validateConnection(route, connections: &connections)
        }

        try detectCycles(in: routes)
    }

    /// Validates canonical graph-level invariants including catalog bijection,
    /// duplicate prevention, channel counts, and endpoint type alignment.
    public func validateGraphInvariants(graph: RoutingGraph) throws {
        // 1. Duplicate detection across array representations
        var seenSources = Set<SourceID>()
        for src in graph.sources {
            guard seenSources.insert(src).inserted else {
                throw AudioRouterError.graphValidationError(.duplicateSource(src))
            }
        }

        var seenDestinations = Set<DestinationID>()
        for dst in graph.destinations {
            guard seenDestinations.insert(dst).inserted else {
                throw AudioRouterError.graphValidationError(.duplicateDestination(dst))
            }
        }

        var seenNodes = Set<NodeID>()
        for node in graph.nodes {
            guard seenNodes.insert(node).inserted else {
                throw AudioRouterError.graphValidationError(.duplicateNode(node))
            }
        }

        // Endpoint disjointness check
        let sourceIDRaw = Set(graph.sources.map(\.rawValue))
        for dst in graph.destinations {
            if sourceIDRaw.contains(dst.rawValue) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(source: SourceID(rawValue: dst.rawValue), destination: dst)
                )
            }
        }

        // 2. Catalog bijection
        for nodeID in graph.nodes {
            guard graph.nodeCatalog[nodeID] != nil else {
                throw AudioRouterError.graphValidationError(.missingNode(nodeID))
            }
        }

        let declaredNodes = Set(graph.nodes)
        for (catalogID, _) in graph.nodeCatalog {
            guard declaredNodes.contains(catalogID) else {
                throw AudioRouterError.graphValidationError(.unreferencedCatalogNode(catalogID))
            }
        }

        // 3. Channel counts and configuration bounds
        for (nodeID, node) in graph.nodeCatalog {
            switch node {
            case .bus(let b):
                guard b.channelCount > 0 else {
                    throw AudioRouterError.graphValidationError(
                        .invalidNodeConfiguration(nodeID: nodeID, reason: "Bus channel count must be greater than 0")
                    )
                }
            case .mixer(let m):
                guard m.channelCount > 0 else {
                    throw AudioRouterError.graphValidationError(
                        .invalidNodeConfiguration(nodeID: nodeID, reason: "Mixer channel count must be greater than 0")
                    )
                }
            case .splitter(let s):
                guard s.channelCount > 0 else {
                    throw AudioRouterError.graphValidationError(
                        .invalidNodeConfiguration(nodeID: nodeID, reason: "Splitter channel count must be greater than 0")
                    )
                }
            case .destination(let d):
                guard d.capabilities.outputChannelCount > 0 else {
                    throw AudioRouterError.graphValidationError(
                        .invalidNodeConfiguration(nodeID: nodeID, reason: "Destination output channel count must be greater than 0")
                    )
                }
            case .source, .processor:
                break
            }
        }

        // 4. Source / Destination type alignment in catalog
        for srcID in graph.sources {
            guard let node = graph.nodeCatalog[NodeID(rawValue: srcID.rawValue)] else {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: srcID.rawValue)))
            }
            guard case .source(let sourceNode) = node else {
                throw AudioRouterError.graphValidationError(
                    .invalidNodeConfiguration(nodeID: node.nodeID, reason: "Source endpoint \(srcID) in graph.sources must map to .source node type in catalog, found \(node.nodeType)")
                )
            }
            guard sourceNode.id == srcID else {
                throw AudioRouterError.graphValidationError(
                    .invalidNodeConfiguration(nodeID: node.nodeID, reason: "Source ID mismatch between catalog and domain: \(sourceNode.id) != \(srcID)")
                )
            }
        }
        for dstID in graph.destinations {
            guard let node = graph.nodeCatalog[NodeID(rawValue: dstID.rawValue)] else {
                throw AudioRouterError.graphValidationError(.missingNode(NodeID(rawValue: dstID.rawValue)))
            }
            guard case .destination(let destNode) = node else {
                throw AudioRouterError.graphValidationError(
                    .invalidNodeConfiguration(nodeID: node.nodeID, reason: "Destination endpoint \(dstID) in graph.destinations must map to .destination node type in catalog, found \(node.nodeType)")
                )
            }
            guard destNode.id == dstID else {
                throw AudioRouterError.graphValidationError(
                    .invalidNodeConfiguration(nodeID: node.nodeID, reason: "Destination ID mismatch between catalog and domain: \(destNode.id) != \(dstID)")
                )
            }
        }
    }

    // ── Internal Structural Validation Rules ──

    private func validateConnection(
        _ route: Route,
        connections: inout Set<RouteConnection>,
        sourceChannelCount: Int? = nil,
        destinationChannelCount: Int? = nil
    ) throws {
        // 1. Self-loop validation
        if route.sourceID.rawValue == route.destinationID.rawValue {
            throw AudioRouterError.graphValidationError(.selfLoop(NodeID(rawValue: route.sourceID.rawValue)))
        }

        // 2. Duplicate route edge detection
        let connection = RouteConnection(source: route.sourceID, destination: route.destinationID)
        guard connections.insert(connection).inserted else {
            throw AudioRouterError.graphValidationError(
                .duplicateRoute(source: route.sourceID, destination: route.destinationID)
            )
        }

        // 3. Parameter bounds validation
        guard route.gain.isFinite, route.gain >= 0, route.gain <= 2,
              route.balance.isFinite, (-1...1).contains(route.balance) else {
            throw AudioRouterError.graphValidationError(.invalidRouteParameters(route.id))
        }

        // 4. Channel mapping validity: non-empty, indices >= 0, gain finite & in 0...4.0
        guard !route.channelMapping.mappings.isEmpty,
              route.channelMapping.mappings.allSatisfy({
                  $0.inputChannel >= 0 &&
                  $0.outputChannel >= 0 &&
                  $0.gain.isFinite &&
                  $0.gain >= 0 &&
                  $0.gain <= 4.0
              }) else {
            throw AudioRouterError.graphValidationError(.invalidChannelMapping(route.id))
        }

        // 5. Channel bounds against source and destination capabilities
        if let sourceChannelCount {
            for map in route.channelMapping.mappings {
                guard map.inputChannel < sourceChannelCount else {
                    throw AudioRouterError.graphValidationError(.invalidChannelMapping(route.id))
                }
            }
        }
        if let destinationChannelCount {
            for map in route.channelMapping.mappings {
                guard map.outputChannel < destinationChannelCount else {
                    throw AudioRouterError.graphValidationError(.invalidChannelMapping(route.id))
                }
            }
        }

        // 6. Reject duplicate channel pairs
        var seenPairs: Set<String> = []
        for map in route.channelMapping.mappings {
            let key = "\(map.inputChannel)->\(map.outputChannel)"
            guard seenPairs.insert(key).inserted else {
                throw AudioRouterError.graphValidationError(.duplicateChannelMapping(route.id))
            }
        }
    }

    // ── DAG Connection Validation ──

    private struct ConnectionEdge: Hashable {
        let sourceNodeID: NodeID
        let sourcePortID: GraphPortID?
        let destinationNodeID: NodeID
        let destinationPortID: GraphPortID?
    }

    private func validateDAGConnections(
        graph: RoutingGraph,
        sources: [SourceID: Source] = [:],
        destinations: [DestinationID: Destination] = [:],
        activeRoutes: [Route] = []
    ) throws {
        var seenConnectionIDs = Set<UUID>()
        var seenConnectionEdges = Set<ConnectionEdge>()
        var nodeInboundCounts: [NodeID: Int] = [:]

        let graphSourceIDs = Set(graph.sources)
        let graphDestinationIDs = Set(graph.destinations)

        for conn in graph.connections {
            // 1. Unique connection ID
            guard seenConnectionIDs.insert(conn.id).inserted else {
                throw AudioRouterError.graphValidationError(.duplicateConnection(conn.id))
            }

            // 2. Self-loop check
            if conn.sourceNodeID == conn.destinationNodeID {
                throw AudioRouterError.graphValidationError(.selfLoop(conn.sourceNodeID))
            }

            // 3. Existence in catalog
            guard let sourceNode = graph.nodeCatalog[conn.sourceNodeID] else {
                throw AudioRouterError.graphValidationError(.missingNode(conn.sourceNodeID))
            }
            guard let destNode = graph.nodeCatalog[conn.destinationNodeID] else {
                throw AudioRouterError.graphValidationError(.missingNode(conn.destinationNodeID))
            }

            // 3b. Port validation (P2-009)
            if let sPortID = conn.sourcePortID {
                guard let port = sourceNode.port(id: sPortID) else {
                    throw AudioRouterError.graphValidationError(.invalidPort(sPortID, nodeID: conn.sourceNodeID))
                }
                guard port.direction == .output else {
                    throw AudioRouterError.graphValidationError(.portDirectionMismatch(portID: sPortID, expected: .output))
                }
            } else {
                guard sourceNode.defaultOutputPort != nil else {
                    throw AudioRouterError.graphValidationError(.unsupportedTopology(reason: "Node \(conn.sourceNodeID) has no output ports"))
                }
            }

            if let dPortID = conn.destinationPortID {
                guard let port = destNode.port(id: dPortID) else {
                    throw AudioRouterError.graphValidationError(.invalidPort(dPortID, nodeID: conn.destinationNodeID))
                }
                guard port.direction == .input else {
                    throw AudioRouterError.graphValidationError(.portDirectionMismatch(portID: dPortID, expected: .input))
                }
            } else {
                guard destNode.defaultInputPort != nil else {
                    throw AudioRouterError.graphValidationError(.unsupportedTopology(reason: "Node \(conn.destinationNodeID) has no input ports"))
                }
            }

            // 4. Capability checks
            guard sourceNode.canHaveOutputs else {
                throw AudioRouterError.graphValidationError(
                    .unsupportedTopology(reason: "Connection \(conn.id) source \(conn.sourceNodeID) cannot produce audio outputs (type: \(sourceNode.nodeType))")
                )
            }
            guard destNode.canHaveInputs else {
                throw AudioRouterError.graphValidationError(
                    .unsupportedTopology(reason: "Connection \(conn.id) destination \(conn.destinationNodeID) cannot receive audio inputs (type: \(destNode.nodeType))")
                )
            }

            // Cross-path duplicate check against active routes (P2-010)
            for route in activeRoutes {
                if conn.sourceNodeID.rawValue == route.sourceID.rawValue &&
                   conn.destinationNodeID.rawValue == route.destinationID.rawValue {
                    throw AudioRouterError.graphValidationError(
                        .duplicateRoute(source: route.sourceID, destination: route.destinationID)
                    )
                }
            }

            // 5. Incompatible connection checks
            if graphDestinationIDs.contains(DestinationID(rawValue: conn.sourceNodeID.rawValue)) &&
               graphSourceIDs.contains(SourceID(rawValue: conn.destinationNodeID.rawValue)) {
                throw AudioRouterError.graphValidationError(
                    .incompatibleConnection(
                        source: SourceID(rawValue: conn.sourceNodeID.rawValue),
                        destination: DestinationID(rawValue: conn.destinationNodeID.rawValue)
                    )
                )
            }

            // 6. Edge duplicate check
            let edge = ConnectionEdge(
                sourceNodeID: conn.sourceNodeID,
                sourcePortID: conn.sourcePortID,
                destinationNodeID: conn.destinationNodeID,
                destinationPortID: conn.destinationPortID
            )
            guard seenConnectionEdges.insert(edge).inserted else {
                throw AudioRouterError.graphValidationError(
                    .invalidConnection(reason: "Duplicate connection edge between \(conn.sourceNodeID) and \(conn.destinationNodeID)")
                )
            }

            // 7. Multiplicity check: Splitter nodes only accept 1 inbound stream
            nodeInboundCounts[conn.destinationNodeID, default: 0] += 1
            if case .splitter = destNode, nodeInboundCounts[conn.destinationNodeID]! > 1 {
                throw AudioRouterError.graphValidationError(
                    .unsupportedTopology(reason: "Splitter node \(conn.destinationNodeID) can only accept 1 inbound stream; found multiple incoming connections")
                )
            }

            // 8. Parameter bounds
            guard conn.gain.isFinite, conn.gain >= 0, conn.gain <= 4.0,
                  conn.pan.isFinite, (-1.0...1.0).contains(conn.pan) else {
                throw AudioRouterError.graphValidationError(
                    .invalidConnection(reason: "Connection \(conn.id) parameters out of bounds: gain=\(conn.gain), pan=\(conn.pan)")
                )
            }

            // 9. Channel mapping validity
            guard !conn.channelMapping.mappings.isEmpty,
                  conn.channelMapping.mappings.allSatisfy({
                      $0.inputChannel >= 0 &&
                      $0.outputChannel >= 0 &&
                      $0.gain.isFinite &&
                      $0.gain >= 0 &&
                      $0.gain <= 4.0
                  }) else {
                throw AudioRouterError.graphValidationError(
                    .invalidConnection(reason: "Connection \(conn.id) has invalid channel mapping")
                )
            }

            // 10. Channel bounds check against source and destination channel counts
            var sourceChannelCount: Int? = nil
            switch sourceNode {
            case .source(let s):
                if let src = sources[s.id] ?? graph.sourceEntities[s.id] {
                    sourceChannelCount = src.format.map { Int($0.channelCount) }
                }
            case .bus(let b): sourceChannelCount = b.channelCount
            case .mixer(let m): sourceChannelCount = m.channelCount
            case .splitter(let sp): sourceChannelCount = sp.channelCount
            case .processor: sourceChannelCount = 2
            case .destination: break
            }

            var destChannelCount: Int? = nil
            switch destNode {
            case .destination(let d): destChannelCount = d.capabilities.outputChannelCount
            case .bus(let b): destChannelCount = b.channelCount
            case .mixer(let m): destChannelCount = m.channelCount
            case .splitter(let sp): destChannelCount = sp.channelCount
            case .processor: destChannelCount = 2
            case .source: break
            }

            if let sourceChannelCount {
                for map in conn.channelMapping.mappings {
                    guard map.inputChannel < sourceChannelCount else {
                        throw AudioRouterError.graphValidationError(
                            .invalidConnection(reason: "Connection \(conn.id) input channel \(map.inputChannel) exceeds source channel count \(sourceChannelCount)")
                        )
                    }
                }
            }

            if let destChannelCount {
                for map in conn.channelMapping.mappings {
                    guard map.outputChannel < destChannelCount else {
                        throw AudioRouterError.graphValidationError(
                            .invalidConnection(reason: "Connection \(conn.id) output channel \(map.outputChannel) exceeds destination channel count \(destChannelCount)")
                        )
                    }
                }
            }

            // 11. Reject duplicate channel pairs
            var seenPairs: Set<String> = []
            for map in conn.channelMapping.mappings {
                let key = "\(map.inputChannel)->\(map.outputChannel)"
                guard seenPairs.insert(key).inserted else {
                    throw AudioRouterError.graphValidationError(
                        .invalidConnection(reason: "Connection \(conn.id) contains duplicate channel pair \(key)")
                    )
                }
            }
        }
    }

    // ── 3-Color DFS Cycle Detection ──

    private func detectCycles(in routes: [Route]) throws {
        try detectCycles(routes: routes, connections: [])
    }

    private func detectCycles(routes: [Route], connections: [DAGConnection]) throws {
        var adjacency: [UUID: [UUID]] = [:]
        var allNodes: Set<UUID> = []

        for route in routes {
            let u = route.sourceID.rawValue
            let v = route.destinationID.rawValue
            allNodes.insert(u)
            allNodes.insert(v)
            adjacency[u, default: []].append(v)
        }

        for conn in connections {
            let u = conn.sourceNodeID.rawValue
            let v = conn.destinationNodeID.rawValue
            allNodes.insert(u)
            allNodes.insert(v)
            adjacency[u, default: []].append(v)
        }

        enum NodeColor {
            case white // Unvisited
            case gray  // Active in recursion stack
            case black // Fully explored
        }

        var colors: [UUID: NodeColor] = [:]
        for node in allNodes {
            colors[node] = .white
        }

        func dfs(node: UUID) -> Bool {
            colors[node] = .gray
            for neighbor in adjacency[node] ?? [] {
                if colors[neighbor] == .gray {
                    return true // Cycle detected!
                }
                if colors[neighbor] == .white {
                    if dfs(node: neighbor) {
                        return true
                    }
                }
            }
            colors[node] = .black
            return false
        }

        for node in allNodes {
            if colors[node] == .white {
                if dfs(node: node) {
                    throw AudioRouterError.graphValidationError(.cycleDetected)
                }
            }
        }
    }

    private struct RouteConnection: Hashable {
        let source: SourceID
        let destination: DestinationID
    }
}
