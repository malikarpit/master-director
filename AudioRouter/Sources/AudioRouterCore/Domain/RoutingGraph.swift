import Foundation

/// Canonical policy governing default routing choices in the graph.
public struct RoutingPolicy: Hashable, Codable, Sendable {
    public var defaultDestinationID: DestinationID?

    public init(defaultDestinationID: DestinationID? = nil) {
        self.defaultDestinationID = defaultDestinationID
    }
}

/// Canonical, immutable domain representation of the routing graph topology.
///
/// `RoutingGraph` is the single authoritative graph contract. It embeds the full
/// domain entity values (Source, Destination, Route) directly, eliminating the
/// need for separate engine-level dictionaries alongside the graph.
///
/// The `sources`, `destinations`, `routes`, and `nodes` computed properties expose
/// the same ID-array shape as before so all existing callers compile without changes.
public struct RoutingGraph: Hashable, Codable, Sendable {
    /// Logical graph revision: incremented monotonically upon structural topology additions/removals,
    /// parameter modifications, and routing policy changes.
    public let revision: StateRevision

    /// Execution state revision: incremented monotonically upon runtime observation, route actual state, or failure reason updates.
    public let executionRevision: StateRevision

    // ── Authoritative entity stores ──

    /// Maps every source ID to its full Source domain entity.
    public let sourceEntities: [SourceID: Source]

    /// Maps every destination ID to its full Destination domain entity.
    public let destinationEntities: [DestinationID: Destination]

    /// Maps every route ID to its full Route domain entity.
    public let routeEntities: [RouteID: Route]

    /// Node catalog for bus, mixer, splitter, and processor nodes.
    /// Source and destination nodes are also stored here keyed by their NodeID.
    public let nodeCatalog: [NodeID: GraphNode]

    /// Explicit, authoritative directed connections between graph nodes and ports.
    public let connections: [DAGConnection]

    /// Policy configuration governing default routing choices.
    public let routingPolicy: RoutingPolicy

    /// Output safety policy applied to protect destination boundary from clipping.
    public let outputSafetyPolicy: OutputSafetyPolicy

    // ── Computed shims (stable public API surface) ──

    /// Source IDs present in this graph.
    public var sources: [SourceID] { Array(sourceEntities.keys) }

    /// Destination IDs present in this graph.
    public var destinations: [DestinationID] { Array(destinationEntities.keys) }

    /// Route IDs present in this graph.
    public var routes: [RouteID] { Array(routeEntities.keys) }

    /// All node IDs declared in the catalog.
    public var nodes: [NodeID] { Array(nodeCatalog.keys) }

    /// Convenient forwarder to the default destination ID in the routing policy.
    public var defaultDestinationID: DestinationID? {
        routingPolicy.defaultDestinationID
    }

    // ── Designated Initializer ──

    public init(
        revision: StateRevision = StateRevision(rawValue: 1),
        executionRevision: StateRevision = StateRevision(rawValue: 0),
        sourceEntities: [SourceID: Source] = [:],
        destinationEntities: [DestinationID: Destination] = [:],
        routeEntities: [RouteID: Route] = [:],
        nodeCatalog: [NodeID: GraphNode] = [:],
        routingPolicy: RoutingPolicy = RoutingPolicy(),
        connections: [DAGConnection] = [],
        outputSafetyPolicy: OutputSafetyPolicy = .limiter
    ) {
        self.revision = revision
        self.executionRevision = executionRevision
        self.sourceEntities = sourceEntities
        self.destinationEntities = destinationEntities
        self.routeEntities = routeEntities
        self.routingPolicy = routingPolicy
        self.connections = connections
        self.outputSafetyPolicy = outputSafetyPolicy

        if nodeCatalog.isEmpty {
            var mergedCatalog: [NodeID: GraphNode] = [:]
            for (sID, src) in sourceEntities {
                let nid = NodeID(rawValue: sID.rawValue)
                mergedCatalog[nid] = .source(SourceNode(id: sID, displayName: src.displayName, capabilities: src.capabilities))
            }
            for (dID, dst) in destinationEntities {
                let nid = NodeID(rawValue: dID.rawValue)
                mergedCatalog[nid] = .destination(DestinationNode(id: dID, displayName: dst.displayName, capabilities: dst.capabilities))
            }
            self.nodeCatalog = mergedCatalog
        } else {
            self.nodeCatalog = nodeCatalog
        }
    }

    /// Updates route execution metadata (actualState, failureReason, backend, retryCount)
    /// without modifying the logical graph topology, incrementing `executionRevision` monotonically.
    public func updatingExecutionMetadata(
        routeEntities: [RouteID: Route]
    ) throws -> RoutingGraph {
        let candidate = RoutingGraph(
            revision: revision,
            executionRevision: StateRevision(rawValue: executionRevision.rawValue + 1),
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Updates the routing policy, validating that the default destination exists in `destinationEntities`.
    public func updating(routingPolicy: RoutingPolicy) throws -> RoutingGraph {
        if let defaultDst = routingPolicy.defaultDestinationID {
            guard destinationEntities[defaultDst] != nil else {
                throw AudioRouterError.destinationUnavailable(defaultDst)
            }
        }
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Updates the output safety policy applied at destination boundaries.
    public func updating(outputSafetyPolicy: OutputSafetyPolicy) throws -> RoutingGraph {
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    // ── Pure Functional Mutations (Increment Revision) ──

    /// Adds a source entity to the graph and synthesises a SourceNode in the catalog.
    public func adding(sourceEntity: Source) throws -> RoutingGraph {
        let nid = NodeID(rawValue: sourceEntity.id.rawValue)
        var updatedCatalog = nodeCatalog
        updatedCatalog[nid] = .source(SourceNode(id: sourceEntity.id, displayName: sourceEntity.displayName, capabilities: sourceEntity.capabilities))
        var updatedSources = sourceEntities
        updatedSources[sourceEntity.id] = sourceEntity
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: updatedSources,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: updatedCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Adds a source by ID, synthesising a stub entity. Internal testing helper; prefer `adding(sourceEntity:)`.
    internal func adding(source: SourceID) throws -> RoutingGraph {
        if sourceEntities[source] != nil { return self }
        let stub = Source(id: source, displayName: "Source \(source.rawValue)", kind: .application, identity: SourceIdentity())
        return try adding(sourceEntity: stub)
    }

    /// Removes a source from the graph.
    /// If routes reference this source, preserves the routes and source as dormant (marked unavailable).
    /// If no routes reference this source, cleanly prunes the source entity and its catalog node.
    public func removing(source: SourceID) throws -> RoutingGraph {
        guard sourceEntities[source] != nil else { return self }
        
        let referencingRoutes = routeEntities.values.filter { $0.sourceID == source }
        var updatedSources = sourceEntities
        var updatedCatalog = nodeCatalog
        var updatedRoutes = routeEntities
        let sourceNodeID = NodeID(rawValue: source.rawValue)
        var updatedConnections = connections

        if !referencingRoutes.isEmpty {
            // Dormant Route Preservation: Preserve route and source entity, mark as unavailable
            if var src = updatedSources[source] {
                src.availability = .unavailable(reason: .processTerminated)
                updatedSources[source] = src
            }
            for r in referencingRoutes {
                var updatedRoute = r
                updatedRoute.actualState = .unavailable
                updatedRoute.failureReason = "Source \(source.rawValue) unavailable"
                updatedRoute.failureReasonCode = .sourceProcessTerminated
                updatedRoutes[r.id] = updatedRoute
            }
        } else {
            // No routes reference this source -> prune cleanly from domain entities and nodeCatalog
            updatedSources.removeValue(forKey: source)
            updatedCatalog.removeValue(forKey: sourceNodeID)
            updatedConnections.removeAll { $0.sourceNodeID == sourceNodeID || $0.destinationNodeID == sourceNodeID }
        }

        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: updatedSources,
            destinationEntities: destinationEntities,
            routeEntities: updatedRoutes,
            nodeCatalog: updatedCatalog,
            routingPolicy: routingPolicy,
            connections: updatedConnections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Adds a destination entity to the graph and synthesises a DestinationNode in the catalog.
    public func adding(destinationEntity: Destination) throws -> RoutingGraph {
        let nid = NodeID(rawValue: destinationEntity.id.rawValue)
        var updatedCatalog = nodeCatalog
        updatedCatalog[nid] = .destination(DestinationNode(id: destinationEntity.id, displayName: destinationEntity.displayName, capabilities: destinationEntity.capabilities))
        var updatedDests = destinationEntities
        updatedDests[destinationEntity.id] = destinationEntity
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: updatedDests,
            routeEntities: routeEntities,
            nodeCatalog: updatedCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Adds a destination by ID, synthesising a stub entity. Internal testing helper; prefer `adding(destinationEntity:)`.
    internal func adding(destination: DestinationID) throws -> RoutingGraph {
        if destinationEntities[destination] != nil { return self }
        let stub = Destination(id: destination, displayName: "Destination \(destination.rawValue)", kind: .physicalOutput)
        return try adding(destinationEntity: stub)
    }

    /// Removes a destination from the graph.
    /// If routes reference this destination, preserves the routes and destination as dormant (marked unavailable).
    /// If no routes reference this destination, cleanly prunes the destination entity and its catalog node.
    public func removing(destination: DestinationID) throws -> RoutingGraph {
        guard destinationEntities[destination] != nil else { return self }
        
        let referencingRoutes = routeEntities.values.filter { $0.destinationID == destination }
        var updatedDests = destinationEntities
        var updatedCatalog = nodeCatalog
        var updatedRoutes = routeEntities
        let destNodeID = NodeID(rawValue: destination.rawValue)
        var updatedConnections = connections

        if !referencingRoutes.isEmpty {
            // Dormant Route Preservation: Preserve route and destination entity, mark as unavailable
            if var dst = updatedDests[destination] {
                dst.availability = .unavailable(reason: .deviceDisconnected)
                updatedDests[destination] = dst
            }
            for r in referencingRoutes {
                var updatedRoute = r
                updatedRoute.actualState = .unavailable
                updatedRoute.failureReason = "Destination \(destination.rawValue) disconnected"
                updatedRoute.failureReasonCode = .destinationDisconnected
                updatedRoutes[r.id] = updatedRoute
            }
        } else {
            // No routes reference this destination -> prune cleanly
            updatedDests.removeValue(forKey: destination)
            updatedCatalog.removeValue(forKey: destNodeID)
            updatedConnections.removeAll { $0.sourceNodeID == destNodeID || $0.destinationNodeID == destNodeID }
        }

        let cleanedPolicy = (routingPolicy.defaultDestinationID == destination) ? RoutingPolicy(defaultDestinationID: nil) : routingPolicy

        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: updatedDests,
            routeEntities: updatedRoutes,
            nodeCatalog: updatedCatalog,
            routingPolicy: cleanedPolicy,
            connections: updatedConnections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Adds a full Route entity to the graph, validating all structural and endpoint constraints.
    public func adding(routeEntity: Route) throws -> RoutingGraph {
        var updatedRoutes = routeEntities
        updatedRoutes[routeEntity.id] = routeEntity
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: updatedRoutes,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Updates an existing Route entity in the graph, validating all structural and endpoint constraints.
    public func updating(routeEntity: Route) throws -> RoutingGraph {
        guard routeEntities[routeEntity.id] != nil else {
            throw AudioRouterError.routeNotFound(routeEntity.id)
        }
        var updatedRoutes = routeEntities
        updatedRoutes[routeEntity.id] = routeEntity
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: updatedRoutes,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Adds a route by ID, synthesising a stub entity if needed. Internal testing helper; prefer `adding(routeEntity:)`.
    internal func adding(route: RouteID) throws -> RoutingGraph {
        if routeEntities[route] != nil { return self }
        guard let sID = sourceEntities.keys.first else {
            throw AudioRouterError.graphValidationError(.missingSource(SourceID(rawValue: route.rawValue)))
        }
        guard let dID = destinationEntities.keys.first else {
            throw AudioRouterError.graphValidationError(.missingDestination(DestinationID(rawValue: route.rawValue)))
        }
        let stubRoute = Route(id: route, sourceID: sID, destinationID: dID)
        return try adding(routeEntity: stubRoute)
    }

    public func removing(route: RouteID) throws -> RoutingGraph {
        guard routeEntities[route] != nil else { return self }
        var updatedRoutes = routeEntities
        updatedRoutes.removeValue(forKey: route)
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: updatedRoutes,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Adds a node by ID, synthesising a stub BusNode in the catalog. Internal testing helper; prefer `adding(graphNode:)`.
    internal func adding(node: NodeID) throws -> RoutingGraph {
        guard nodeCatalog[node] == nil else { return self }
        var updatedCatalog = nodeCatalog
        updatedCatalog[node] = .bus(BusNode(id: BusID(rawValue: node.rawValue), displayName: "Bus \(node.rawValue)", channelCount: 2))
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: updatedCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    public func removing(node: NodeID) throws -> RoutingGraph {
        guard nodeCatalog[node] != nil else { return self }
        var updatedCatalog = nodeCatalog
        let removedNode = updatedCatalog.removeValue(forKey: node)
        let updatedSources = sourceEntities
        let updatedDests = destinationEntities
        if let removedNode {
            switch removedNode {
            case .source(let s):
                return try removing(source: s.id)
            case .destination(let d):
                return try removing(destination: d.id)
            default:
                break
            }
        } else {
            let sID = SourceID(rawValue: node.rawValue)
            if updatedSources[sID] != nil {
                return try removing(source: sID)
            }
            let dID = DestinationID(rawValue: node.rawValue)
            if updatedDests[dID] != nil {
                return try removing(destination: dID)
            }
        }
        var updatedConnections = connections
        updatedConnections.removeAll { $0.sourceNodeID == node || $0.destinationNodeID == node }
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: updatedSources,
            destinationEntities: updatedDests,
            routeEntities: routeEntities,
            nodeCatalog: updatedCatalog,
            routingPolicy: routingPolicy,
            connections: updatedConnections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    public func adding(graphNode: GraphNode) throws -> RoutingGraph {
        let nid = graphNode.nodeID
        var updatedCatalog = nodeCatalog
        updatedCatalog[nid] = graphNode
        var updatedSources = sourceEntities
        var updatedDests = destinationEntities
        switch graphNode {
        case .source(let src):
            if updatedSources[src.id] == nil {
                updatedSources[src.id] = Source(id: src.id, displayName: src.displayName, kind: .application, identity: SourceIdentity(), capabilities: src.capabilities)
            }
        case .destination(let dst):
            if updatedDests[dst.id] == nil {
                updatedDests[dst.id] = Destination(id: dst.id, displayName: dst.displayName, kind: .physicalOutput, capabilities: dst.capabilities)
            }
        case .bus, .mixer, .splitter, .processor:
            break
        }
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: updatedSources,
            destinationEntities: updatedDests,
            routeEntities: routeEntities,
            nodeCatalog: updatedCatalog,
            routingPolicy: routingPolicy,
            connections: connections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    public func adding(sourceNode: SourceNode) throws -> RoutingGraph {
        try adding(graphNode: .source(sourceNode))
    }

    public func adding(destinationNode: DestinationNode) throws -> RoutingGraph {
        try adding(graphNode: .destination(destinationNode))
    }

    /// Adds a DAG connection edge to the graph.
    public func adding(connection: DAGConnection) throws -> RoutingGraph {
        guard !connections.contains(where: { $0.id == connection.id }) else {
            throw AudioRouterError.graphValidationError(.duplicateConnection(connection.id))
        }
        var updatedConnections = connections
        updatedConnections.append(connection)
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: updatedConnections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Removes a DAG connection edge by its unique identifier.
    public func removing(connectionID: UUID) throws -> RoutingGraph {
        guard connections.contains(where: { $0.id == connectionID }) else {
            return self
        }
        var updatedConnections = connections
        updatedConnections.removeAll { $0.id == connectionID }
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: updatedConnections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Updates an existing DAG connection edge (e.g. gain, pan, mute, channel mapping).
    public func updating(connection: DAGConnection) throws -> RoutingGraph {
        guard let index = connections.firstIndex(where: { $0.id == connection.id }) else {
            throw AudioRouterError.connectionNotFound(connection.id)
        }
        var updatedConnections = connections
        updatedConnections[index] = connection
        let candidate = RoutingGraph(
            revision: revision.next(),
            executionRevision: executionRevision,
            sourceEntities: sourceEntities,
            destinationEntities: destinationEntities,
            routeEntities: routeEntities,
            nodeCatalog: nodeCatalog,
            routingPolicy: routingPolicy,
            connections: updatedConnections,
            outputSafetyPolicy: outputSafetyPolicy
        )
        try GraphValidator().validate(graph: candidate)
        return candidate
    }

    /// Validates graph invariants, asserting catalog bijection, endpoints, and non-duplication.
    public func validated() throws -> RoutingGraph {
        try GraphValidator().validate(graph: self)
        return self
    }
}
