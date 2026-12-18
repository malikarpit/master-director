import Foundation

/// Logical identity for an audio input or output port on a graph node.
public struct GraphPortID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Port(\(rawValue.uuidString.prefix(8)))"
    }

    /// Generates a deterministic default port ID for a node and direction.
    public static func defaultPort(nodeID: NodeID, direction: PortDirection) -> GraphPortID {
        var bytes = nodeID.rawValue.uuid
        bytes.14 ^= (direction == .input ? 0x10 : 0x20)
        bytes.15 ^= (direction == .input ? 0xA1 : 0xB2)
        return GraphPortID(rawValue: UUID(uuid: bytes))
    }
}

/// Signal direction of a graph port.
public enum PortDirection: String, Codable, Sendable, Hashable {
    case input
    case output
}

/// A pin-level connection interface on a graph node supporting layout and multichannel binding.
public struct GraphPort: Identifiable, Hashable, Codable, Sendable {
    public let id: GraphPortID
    public let nodeID: NodeID
    public let direction: PortDirection
    public let channelLayout: ChannelLayoutDescriptor
    public let label: String

    public init(
        id: GraphPortID = GraphPortID(),
        nodeID: NodeID,
        direction: PortDirection,
        channelLayout: ChannelLayoutDescriptor = .stereo,
        label: String = ""
    ) {
        self.id = id
        self.nodeID = nodeID
        self.direction = direction
        self.channelLayout = channelLayout
        self.label = label
    }
}

/// A directed connection edge between two nodes/ports in a general audio DAG.
public struct DAGConnection: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let sourceNodeID: NodeID
    public let sourcePortID: GraphPortID?
    public let destinationNodeID: NodeID
    public let destinationPortID: GraphPortID?
    public var gain: Float
    public var pan: Float
    public var isMuted: Bool
    public var channelMapping: ChannelMapping

    public init(
        id: UUID = UUID(),
        sourceNodeID: NodeID,
        sourcePortID: GraphPortID? = nil,
        destinationNodeID: NodeID,
        destinationPortID: GraphPortID? = nil,
        gain: Float = 1.0,
        pan: Float = 0.0,
        isMuted: Bool = false,
        channelMapping: ChannelMapping = .stereoDirect
    ) {
        self.id = id
        self.sourceNodeID = sourceNodeID
        self.sourcePortID = sourcePortID
        self.destinationNodeID = destinationNodeID
        self.destinationPortID = destinationPortID
        self.gain = gain
        self.pan = pan
        self.isMuted = isMuted
        self.channelMapping = channelMapping
    }
}
