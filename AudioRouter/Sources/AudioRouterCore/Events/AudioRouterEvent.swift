import Foundation

/// Observational notifications published by the audio engine to UI and feature layers.
public enum AudioRouterEvent: Sendable {
    case stateChanged(revision: StateRevision, snapshot: AudioRouterSnapshot)
    case routeChanged(Route)
    case routeRemoved(RouteID)
    case sourceAdded(Source)
    case sourceChanged(Source)
    case sourceRemoved(SourceID)
    case destinationAdded(Destination)
    case destinationRemoved(DestinationID)
    case nodeAdded(GraphNode)
    case nodeRemoved(NodeID)
    case connectionAdded(DAGConnection)
    case connectionRemoved(UUID)
    case connectionUpdated(DAGConnection)
    case executionStateChanged(ExecutionState)
    case meterUpdated(MeterSnapshot)
    case diagnostic(DiagnosticEvent)
}

/// Operational diagnostic log event for telemetry.
public struct DiagnosticEvent: Sendable, Codable {
    public let severity: DiagnosticSeverity
    public let message: String
    public let timestamp: UInt64

    public init(
        severity: DiagnosticSeverity,
        message: String,
        timestamp: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) {
        self.severity = severity
        self.message = message
        self.timestamp = timestamp
    }
}

public enum DiagnosticSeverity: String, Codable, Sendable {
    case debug
    case info
    case warning
    case error
    case critical
}
