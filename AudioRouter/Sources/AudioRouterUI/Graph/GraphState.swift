import Foundation
import AudioRouterCore


/// The functional categorization of a visual graph node.
public enum GraphNodeKind: String, Sendable, Codable, Equatable {
    case source
    case destination
    case bus
}

/// Connection port signal direction.
public enum GraphPortType: String, Sendable, Codable, Equatable {
    case input
    case output
}

/// A connection port anchor on a node.
public struct GraphPortModel: Identifiable, Hashable, Sendable, Equatable {
    public let id: UUID
    public let nodeID: NodeID
    public let portType: GraphPortType
    public let label: String

    public init(id: UUID = UUID(), nodeID: NodeID, portType: GraphPortType, label: String) {
        self.id = id
        self.nodeID = nodeID
        self.portType = portType
        self.label = label
    }
}

/// Presentation model representing an audio source, destination, or bus node on the canvas.
public struct GraphNodeModel: Identifiable, Hashable, Sendable, Equatable {
    public let id: NodeID
    public let sourceID: SourceID?
    public let destinationID: DestinationID?
    public let title: String
    public let subtitle: String?
    public let kind: GraphNodeKind
    public let availability: Availability
    public var position: GraphPoint
    public let inputPorts: [GraphPortModel]
    public let outputPorts: [GraphPortModel]
    public let childTabs: [MixerTabItem]

    public var isAvailable: Bool {
        if case .available = availability { return true }
        return false
    }

    public init(
        id: NodeID,
        sourceID: SourceID? = nil,
        destinationID: DestinationID? = nil,
        title: String,
        subtitle: String? = nil,
        kind: GraphNodeKind,
        availability: Availability = .available,
        position: GraphPoint = .zero,
        inputPorts: [GraphPortModel] = [],
        outputPorts: [GraphPortModel] = [],
        childTabs: [MixerTabItem] = []
    ) {
        self.id = id
        self.sourceID = sourceID
        self.destinationID = destinationID
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.availability = availability
        self.position = position
        self.inputPorts = inputPorts
        self.outputPorts = outputPorts
        self.childTabs = childTabs
    }
}

/// Presentation model representing an audio route cable connecting two nodes.
public struct GraphConnectionModel: Identifiable, Hashable, Sendable, Equatable {
    public let id: RouteID
    public let sourceID: SourceID
    public let destinationID: DestinationID
    public let sourceNodeID: NodeID
    public let destinationNodeID: NodeID
    public let gain: Float
    public let gainDB: Float
    public let isMuted: Bool
    public let balance: Float
    public let isEnabled: Bool
    public let isDegraded: Bool
    public let actualState: RouteActualState
    public let desiredState: RouteDesiredState
    public let failureReason: String?
    public let failureReasonCode: RouteFailureReason?

    public init(
        id: RouteID,
        sourceID: SourceID,
        destinationID: DestinationID,
        sourceNodeID: NodeID,
        destinationNodeID: NodeID,
        gain: Float,
        gainDB: Float,
        isMuted: Bool,
        balance: Float,
        isEnabled: Bool,
        isDegraded: Bool = false,
        actualState: RouteActualState = .running,
        desiredState: RouteDesiredState = .active,
        failureReason: String? = nil,
        failureReasonCode: RouteFailureReason? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.destinationID = destinationID
        self.sourceNodeID = sourceNodeID
        self.destinationNodeID = destinationNodeID
        self.gain = gain
        self.gainDB = gainDB
        self.isMuted = isMuted
        self.balance = balance
        self.isEnabled = isEnabled
        self.isDegraded = isDegraded
        self.actualState = actualState
        self.desiredState = desiredState
        self.failureReason = failureReason
        self.failureReasonCode = failureReasonCode
    }
}

/// Canvas selection state tracking focused nodes and routes.
public struct GraphSelectionState: Sendable, Equatable {
    public var selectedNodes: Set<NodeID> = []
    public var selectedRouteID: RouteID? = nil

    public init(selectedNodes: Set<NodeID> = [], selectedRouteID: RouteID? = nil) {
        self.selectedNodes = selectedNodes
        self.selectedRouteID = selectedRouteID
    }

    public func isSelected(nodeID: NodeID) -> Bool {
        selectedNodes.contains(nodeID)
    }

    public func isSelected(routeID: RouteID) -> Bool {
        selectedRouteID == routeID
    }

    public mutating func clear() {
        selectedNodes.removeAll()
        selectedRouteID = nil
    }

    public mutating func select(nodeID: NodeID, exclusive: Bool = true) {
        if exclusive {
            selectedNodes = [nodeID]
            selectedRouteID = nil
        } else {
            selectedNodes.insert(nodeID)
        }
    }

    public mutating func select(routeID: RouteID) {
        selectedNodes.removeAll()
        selectedRouteID = routeID
    }
}

/// Validation evaluation result when dragging connection wires.
public enum ConnectionValidationStatus: Equatable, Sendable {
    case valid
    case invalid(reason: String)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var reason: String? {
        if case .invalid(let msg) = self { return msg }
        return nil
    }
}

/// Active interaction state during port drag-and-drop wire creation.
public struct ConnectionDragState: Equatable, Sendable {
    public let sourcePort: GraphPortModel
    public let sourcePosition: GraphPoint
    public var currentPosition: GraphPoint
    public var candidatePort: GraphPortModel?
    public var validationStatus: ConnectionValidationStatus

    public init(
        sourcePort: GraphPortModel,
        sourcePosition: GraphPoint,
        currentPosition: GraphPoint,
        candidatePort: GraphPortModel? = nil,
        validationStatus: ConnectionValidationStatus = .invalid(reason: "Drag to target port")
    ) {
        self.sourcePort = sourcePort
        self.sourcePosition = sourcePosition
        self.currentPosition = currentPosition
        self.candidatePort = candidatePort
        self.validationStatus = validationStatus
    }
}

/// Isolated presentation layout dictionary mapping node identifiers to canvas points.
public struct GraphLayoutState: Sendable, Codable, Equatable {
    public var positions: [NodeID: GraphPoint] = [:]

    public init(positions: [NodeID: GraphPoint] = [:]) {
        self.positions = positions
    }
}
