import Foundation

/// Read-only snapshot of the complete audio routing state for UI rendering and inspection.
public struct AudioRouterSnapshot: Sendable, Codable {
    public let revision: StateRevision
    public let executionRevision: StateRevision
    public let sources: [Source]
    public let destinations: [Destination]
    public let routes: [Route]
    public let graph: RoutingGraph
    public let execution: ExecutionState
    public let activeProfileID: ProfileID?
    public let profiles: [Profile]
    public let nodes: [GraphNode]

    /// Logical graph revision (alias for `revision`).
    public var logicalRevision: StateRevision { revision }

    /// Canonical default destination ID from the authoritative graph policy.
    public var defaultDestinationID: DestinationID? { graph.defaultDestinationID }

    /// Canonical routing policy from the authoritative graph.
    public var routingPolicy: RoutingPolicy { graph.routingPolicy }

    /// Direct access to general DAG connections in the routing graph.
    public var connections: [DAGConnection] { graph.connections }

    /// Authoritative output safety policy configured on the routing graph.
    public var outputSafetyPolicy: OutputSafetyPolicy { graph.outputSafetyPolicy }

    public init(
        revision: StateRevision,
        executionRevision: StateRevision = StateRevision(rawValue: 0),
        sources: [Source],
        destinations: [Destination],
        routes: [Route],
        graph: RoutingGraph,
        execution: ExecutionState,
        activeProfileID: ProfileID? = nil,
        profiles: [Profile] = [],
        nodes: [GraphNode] = []
    ) {
        self.revision = revision
        self.executionRevision = executionRevision
        self.sources = sources
        self.destinations = destinations
        self.routes = routes
        self.graph = graph
        self.execution = execution
        self.activeProfileID = activeProfileID
        self.profiles = profiles
        self.nodes = nodes
    }
}

/// Operational state of the audio execution pipeline.
public enum ExecutionState: Sendable, Codable, Hashable {
    case inactive
    case active(planID: ExecutionPlanID)
    case degraded(reason: String)
    case failed(reason: String)

    public var isActive: Bool {
        if case .active = self { return true }
        return false
    }

    public static var active: ExecutionState {
        .active(planID: ExecutionPlanID())
    }
}
