import Foundation

/// Defines the contract for compiling canonical routing graphs into executable plans.
public protocol ExecutionPlanning: Sendable {
    /// Compiles a canonical routing graph against current capabilities.
    func compile(
        graph: RoutingGraph,
        capabilities: EngineCapabilities
    ) async throws -> ExecutionPlan
}
