import Foundation
public typealias OSStatus = Int32

/// Comprehensive typed error taxonomy for AudioRouter.
public enum AudioRouterError: LocalizedError, Sendable, CustomStringConvertible {
    // ── M11 Semantic Public Errors ──
    case sourceUnavailable(SourceID)
    case destinationUnavailable(DestinationID)
    case routeNotFound(RouteID)
    case invalidRoute(String)
    case unsupportedCapability(String)
    case graphValidationError(GraphValidationError)
    case executionFailed(String)
    case permissionDenied(String)
    case platformFailure(String)
    case profileNotFound(ProfileID)
    case unsupportedSchemaVersion(Int)
    case invalidProfile(String)
    case connectionNotFound(UUID)

    // ── Internal / Platform Errors (Preserved for compatibility) ──
    case coreAudioError(OSStatus, context: String)
    case deviceNotFound(DeviceUID)
    case processNotFound(pid_t)
    case tapCreationFailed(OSStatus)
    case tapUIDUnavailable
    case aggregateCreationFailed(OSStatus)
    case aggregateNoInputStreams
    case aggregateNoOutputStreams
    case screenRecordingPermissionDenied
    case engineStartFailed(String)
    case audioUnitUnavailable
    case deviceBindingFailed(OSStatus)
    case routeSourceUnavailable(RouteID)
    case routeDestinationUnavailable(RouteID)
    case graphValidationFailed(String)
    case compilationFailed(String)
    case staleRevision(applied: StateRevision, current: StateRevision)

    public var description: String {
        switch self {
        case .staleRevision(let applied, let current):
            return "Applied graph revision (\(applied.rawValue)) is not newer than current revision (\(current.rawValue)). Logical revisions must be strictly monotonic."
        case .sourceUnavailable(let id):
            return "Source \(id) is unavailable."
        case .destinationUnavailable(let id):
            return "Destination \(id) is unavailable."
        case .routeNotFound(let id):
            return "Route \(id) was not found."
        case .invalidRoute(let msg):
            return "Invalid route: \(msg)"
        case .unsupportedCapability(let msg):
            return "Unsupported capability: \(msg)"
        case .graphValidationError(let err):
            return "Graph validation error: \(err)"
        case .executionFailed(let msg):
            return "Audio execution failed: \(msg)"
        case .permissionDenied(let msg):
            return "System permission denied: \(msg)"
        case .platformFailure(let msg):
            return "Platform failure: \(msg)"
        case .profileNotFound(let id):
            return "Profile not found: \(id)"
        case .unsupportedSchemaVersion(let ver):
            return "Unsupported configuration schema version: \(ver)"
        case .invalidProfile(let reason):
            return "Invalid profile: \(reason)"
        case .connectionNotFound(let id):
            return "Connection \(id) was not found."

        case .coreAudioError(let status, let context):
            return "CoreAudio error (\(status)) in context: \(context)"
        case .deviceNotFound(let uid):
            return "Audio device not found with UID: \(uid)"
        case .processNotFound(let pid):
            return "Audio process not found with PID: \(pid)"
        case .tapCreationFailed(let status):
            return "Failed to create process tap (OSStatus: \(status))"
        case .tapUIDUnavailable:
            return "Failed to retrieve UID property from created tap"
        case .aggregateCreationFailed(let status):
            return "Failed to create aggregate device (OSStatus: \(status))"
        case .aggregateNoInputStreams:
            return "Aggregate device created without input streams"
        case .aggregateNoOutputStreams:
            return "Aggregate device created without output streams"
        case .screenRecordingPermissionDenied:
            return "Screen & System Audio Recording permission is not granted"
        case .engineStartFailed(let reason):
            return "AVAudioEngine failed to start: \(reason)"
        case .audioUnitUnavailable:
            return "AVAudioEngine outputNode audioUnit is unavailable"
        case .deviceBindingFailed(let status):
            return "Failed to bind AVAudioEngine to aggregate device (OSStatus: \(status))"
        case .routeSourceUnavailable(let id):
            return "Route \(id) source endpoint is unavailable"
        case .routeDestinationUnavailable(let id):
            return "Route \(id) destination endpoint is unavailable"
        case .graphValidationFailed(let reason):
            return "Graph validation failed: \(reason)"
        case .compilationFailed(let reason):
            return "Graph compilation failed: \(reason)"
        }
    }

    public var errorDescription: String? {
        description
    }
}

/// Validation errors for routing graph integrity.
public enum GraphValidationError: LocalizedError, Sendable, Equatable, CustomStringConvertible {
    case missingSource(SourceID)
    case missingDestination(DestinationID)
    case missingRoute(RouteID)
    case duplicateRoute(source: SourceID, destination: DestinationID)
    case selfLoop(NodeID)
    case cycleDetected
    case incompatibleConnection(source: SourceID, destination: DestinationID)
    case missingNode(NodeID)
    case invalidChannelMapping(RouteID)
    case duplicateChannelMapping(RouteID)
    case invalidRouteParameters(RouteID)
    case unreferencedCatalogNode(NodeID)
    case duplicateNode(NodeID)
    case duplicateSource(SourceID)
    case duplicateDestination(DestinationID)
    case invalidNodeConfiguration(nodeID: NodeID, reason: String)
    case unsupportedTopology(reason: String)
    case duplicateConnection(UUID)
    case invalidConnection(reason: String)
    case invalidPort(GraphPortID, nodeID: NodeID)
    case portDirectionMismatch(portID: GraphPortID, expected: PortDirection)

    public var description: String {
        switch self {
        case .missingSource(let id): return "Referenced source \(id) is missing."
        case .missingDestination(let id): return "Referenced destination \(id) is missing."
        case .missingRoute(let id): return "Referenced route \(id) is missing."
        case .duplicateRoute(let source, let destination):
            return "Duplicate route from \(source) to \(destination)."
        case .selfLoop(let id): return "Self-loop detected on node \(id)."
        case .cycleDetected: return "Cycle detected in routing graph."
        case .incompatibleConnection(let s, let d): return "Incompatible connection between \(s) and \(d)."
        case .missingNode(let id): return "Referenced node \(id) is missing from catalog."
        case .invalidChannelMapping(let r): return "Invalid channel mapping on route \(r)."
        case .duplicateChannelMapping(let r): return "Duplicate channel mapping on route \(r)."
        case .invalidRouteParameters(let id): return "Invalid parameters on route \(id)."
        case .unreferencedCatalogNode(let id): return "Catalog node \(id) is not declared in graph.nodes."
        case .duplicateNode(let id): return "Duplicate node \(id) in graph.nodes."
        case .duplicateSource(let id): return "Duplicate source \(id) in graph.sources."
        case .duplicateDestination(let id): return "Duplicate destination \(id) in graph.destinations."
        case .invalidNodeConfiguration(let id, let reason): return "Invalid configuration on node \(id): \(reason)"
        case .unsupportedTopology(let reason): return "Unsupported topology: \(reason)"
        case .duplicateConnection(let id): return "Duplicate connection \(id)."
        case .invalidConnection(let reason): return "Invalid connection: \(reason)"
        case .invalidPort(let portID, let nodeID): return "Referenced port \(portID) does not exist on node \(nodeID)."
        case .portDirectionMismatch(let portID, let expected): return "Port \(portID) direction mismatch (expected \(expected))."
        }
    }

    public var errorDescription: String? {
        description
    }
}