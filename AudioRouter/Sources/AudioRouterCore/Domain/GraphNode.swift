import Foundation

/// Categorical taxonomy of graph nodes within the AudioRouter canonical topology.
public enum GraphNodeType: String, Codable, Sendable, Hashable {
    case source
    case destination
    case bus
    case mixer
    case splitter
    case processor
}

/// A first-class node in the canonical audio routing graph.
public enum GraphNode: Identifiable, Hashable, Codable, Sendable {
    case source(SourceNode)
    case destination(DestinationNode)
    case bus(BusNode)
    case mixer(MixerNode)
    case splitter(SplitterNode)
    case processor(ProcessorNode)

    public var id: UUID {
        switch self {
        case .source(let node): return node.id.rawValue
        case .destination(let node): return node.id.rawValue
        case .bus(let node): return node.id.rawValue
        case .mixer(let node): return node.id.rawValue
        case .splitter(let node): return node.id.rawValue
        case .processor(let node): return node.id.rawValue
        }
    }

    public var nodeID: NodeID {
        NodeID(rawValue: id)
    }

    public var displayName: String {
        switch self {
        case .source(let node): return node.displayName
        case .destination(let node): return node.displayName
        case .bus(let node): return node.displayName
        case .mixer(let node): return node.displayName
        case .splitter(let node): return node.displayName
        case .processor(let node): return node.displayName
        }
    }

    public var nodeType: GraphNodeType {
        switch self {
        case .source: return .source
        case .destination: return .destination
        case .bus: return .bus
        case .mixer: return .mixer
        case .splitter: return .splitter
        case .processor: return .processor
        }
    }

    /// Structural invariant: Can this node type accept inbound audio streams?
    public var canHaveInputs: Bool {
        switch self {
        case .source: return false
        case .destination, .bus, .mixer, .splitter, .processor: return true
        }
    }

    /// Structural invariant: Can this node type produce outbound audio streams?
    public var canHaveOutputs: Bool {
        switch self {
        case .destination: return false
        case .source, .bus, .mixer, .splitter, .processor: return true
        }
    }

    /// Authoritative ports declared by this node.
    public var ports: [GraphPort] {
        switch self {
        case .source(let node): return node.ports
        case .destination(let node): return node.ports
        case .bus(let node): return node.ports
        case .mixer(let node): return node.ports
        case .splitter(let node): return node.ports
        case .processor(let node): return node.ports
        }
    }

    public var inputPorts: [GraphPort] {
        ports.filter { $0.direction == .input }
    }

    public var outputPorts: [GraphPort] {
        ports.filter { $0.direction == .output }
    }

    public func port(id: GraphPortID) -> GraphPort? {
        ports.first { $0.id == id }
    }

    public var defaultInputPort: GraphPort? {
        inputPorts.first
    }

    public var defaultOutputPort: GraphPort? {
        outputPorts.first
    }

    /// Channel layout descriptor of this node.
    public var channelLayout: ChannelLayoutDescriptor {
        switch self {
        case .source(let node):
            return node.ports.first(where: { $0.direction == .output })?.channelLayout ?? .stereo
        case .destination(let node):
            return node.ports.first(where: { $0.direction == .input })?.channelLayout ?? (node.capabilities.outputChannelCount == 1 ? .mono : (node.capabilities.outputChannelCount == 6 ? .surround51 : .stereo))
        case .bus(let node):
            return node.channelCount == 1 ? .mono : (node.channelCount == 6 ? .surround51 : .stereo)
        case .mixer(let node):
            return node.channelCount == 1 ? .mono : (node.channelCount == 6 ? .surround51 : .stereo)
        case .splitter(let node):
            return node.channelCount == 1 ? .mono : (node.channelCount == 6 ? .surround51 : .stereo)
        case .processor(let node):
            return node.ports.first(where: { $0.direction == .output })?.channelLayout
                ?? node.ports.first(where: { $0.direction == .input })?.channelLayout
                ?? (node.channelCount == 1 ? .mono : (node.channelCount == 6 ? .surround51 : .stereo))
        }
    }
}

/// A source node in the routing graph (application, microphone, stream).
public struct SourceNode: Identifiable, Hashable, Codable, Sendable {
    public let id: SourceID
    public var displayName: String
    public var capabilities: SourceCapabilities
    public var ports: [GraphPort]

    public init(
        id: SourceID = SourceID(),
        displayName: String,
        capabilities: SourceCapabilities = SourceCapabilities(),
        channelLayout: ChannelLayoutDescriptor? = nil,
        ports: [GraphPort]? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.capabilities = capabilities
        let nID = NodeID(rawValue: id.rawValue)
        let layout = channelLayout ?? .stereo
        self.ports = ports ?? [
            GraphPort(id: GraphPortID.defaultPort(nodeID: nID, direction: .output), nodeID: nID, direction: .output, channelLayout: layout, label: "out")
        ]
    }
}

/// A destination node in the routing graph (speaker, headphones, virtual endpoint).
public struct DestinationNode: Identifiable, Hashable, Codable, Sendable {
    public let id: DestinationID
    public var displayName: String
    public var capabilities: DestinationCapabilities
    public var ports: [GraphPort]

    public init(
        id: DestinationID = DestinationID(),
        displayName: String,
        capabilities: DestinationCapabilities = DestinationCapabilities(),
        ports: [GraphPort]? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.capabilities = capabilities
        let nID = NodeID(rawValue: id.rawValue)
        let layout: ChannelLayoutDescriptor = capabilities.outputChannelCount == 1 ? .mono : (capabilities.outputChannelCount == 6 ? .surround51 : .stereo)
        self.ports = ports ?? [
            GraphPort(id: GraphPortID.defaultPort(nodeID: nID, direction: .input), nodeID: nID, direction: .input, channelLayout: layout, label: "in")
        ]
    }
}

/// A submix bus node aggregating and forwarding multiple streams.
public struct BusNode: Identifiable, Hashable, Codable, Sendable {
    public let id: BusID
    public var displayName: String
    public var channelCount: Int
    public var gain: Float
    public var isMuted: Bool
    public var ports: [GraphPort]

    public init(
        id: BusID = BusID(),
        displayName: String,
        channelCount: Int = 2,
        gain: Float = 1.0,
        isMuted: Bool = false,
        ports: [GraphPort]? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.channelCount = channelCount
        self.gain = gain
        self.isMuted = isMuted
        let nID = NodeID(rawValue: id.rawValue)
        let layout: ChannelLayoutDescriptor = channelCount == 1 ? .mono : (channelCount == 6 ? .surround51 : .stereo)
        self.ports = ports ?? [
            GraphPort(id: GraphPortID.defaultPort(nodeID: nID, direction: .input), nodeID: nID, direction: .input, channelLayout: layout, label: "in"),
            GraphPort(id: GraphPortID.defaultPort(nodeID: nID, direction: .output), nodeID: nID, direction: .output, channelLayout: layout, label: "out")
        ]
    }
}

/// A summing mixer node combining multiple input channels into a stereo or multichannel output.
public struct MixerNode: Identifiable, Hashable, Codable, Sendable {
    public let id: NodeID
    public var displayName: String
    public var channelCount: Int
    public var masterGain: Float
    public var isMuted: Bool
    public var ports: [GraphPort]

    public init(
        id: NodeID = NodeID(),
        displayName: String,
        channelCount: Int = 2,
        masterGain: Float = 1.0,
        isMuted: Bool = false,
        ports: [GraphPort]? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.channelCount = channelCount
        self.masterGain = masterGain
        self.isMuted = isMuted
        let layout: ChannelLayoutDescriptor = channelCount == 1 ? .mono : (channelCount == 6 ? .surround51 : .stereo)
        self.ports = ports ?? [
            GraphPort(id: GraphPortID.defaultPort(nodeID: id, direction: .input), nodeID: id, direction: .input, channelLayout: layout, label: "in"),
            GraphPort(id: GraphPortID.defaultPort(nodeID: id, direction: .output), nodeID: id, direction: .output, channelLayout: layout, label: "out")
        ]
    }
}

/// A splitter node duplicating one incoming audio stream to multiple destinations.
public struct SplitterNode: Identifiable, Hashable, Codable, Sendable {
    public let id: NodeID
    public var displayName: String
    public var channelCount: Int
    public var ports: [GraphPort]

    public init(
        id: NodeID = NodeID(),
        displayName: String,
        channelCount: Int = 2,
        ports: [GraphPort]? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.channelCount = channelCount
        let layout: ChannelLayoutDescriptor = channelCount == 1 ? .mono : (channelCount == 6 ? .surround51 : .stereo)
        self.ports = ports ?? [
            GraphPort(id: GraphPortID.defaultPort(nodeID: id, direction: .input), nodeID: id, direction: .input, channelLayout: layout, label: "in"),
            GraphPort(id: GraphPortID.defaultPort(nodeID: id, direction: .output), nodeID: id, direction: .output, channelLayout: layout, label: "out")
        ]
    }
}

/// A DSP processor node (gain, filter, limiter, or passthrough).
public struct ProcessorNode: Identifiable, Hashable, Codable, Sendable {
    public let id: NodeID
    public var displayName: String
    public var kind: String
    public var gain: Float
    public var isBypassed: Bool
    public var channelCount: Int
    public var ports: [GraphPort]

    public init(
        id: NodeID = NodeID(),
        displayName: String,
        kind: String = "passthrough",
        channelCount: Int = 2,
        gain: Float = 1.0,
        isBypassed: Bool = false,
        channelLayout: ChannelLayoutDescriptor? = nil,
        ports: [GraphPort]? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.channelCount = channelCount
        self.gain = gain
        self.isBypassed = isBypassed
        let layout: ChannelLayoutDescriptor = channelLayout ?? (channelCount == 1 ? .mono : (channelCount == 6 ? .surround51 : ChannelLayoutDescriptor.defaultLayout(for: channelCount)))
        self.ports = ports ?? [
            GraphPort(id: GraphPortID.defaultPort(nodeID: id, direction: .input), nodeID: id, direction: .input, channelLayout: layout, label: "in"),
            GraphPort(id: GraphPortID.defaultPort(nodeID: id, direction: .output), nodeID: id, direction: .output, channelLayout: layout, label: "out")
        ]
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, kind, gain, isBypassed, channelCount, ports
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(NodeID.self, forKey: .id)
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.kind = try container.decode(String.self, forKey: .kind)
        self.gain = try container.decode(Float.self, forKey: .gain)
        self.isBypassed = try container.decode(Bool.self, forKey: .isBypassed)
        self.channelCount = try container.decodeIfPresent(Int.self, forKey: .channelCount) ?? 2
        self.ports = try container.decodeIfPresent([GraphPort].self, forKey: .ports) ?? []
    }
}
