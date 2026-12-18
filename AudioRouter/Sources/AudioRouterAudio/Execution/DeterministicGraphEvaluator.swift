import Foundation
import AudioRouterCore

/// Result of evaluating an audio directed acyclic graph (DAG).
public struct DAGEvaluationResult: Sendable {
    /// Final audio buffer produced at each node (sources, intermediate buses/processors/splitters, destinations).
    public let nodeOutputs: [NodeID: DeterministicAudioBuffer]

    /// Per-connection audio buffer evaluated across each DAG connection edge (P2-014).
    public let connectionOutputs: [UUID: DeterministicAudioBuffer]

    /// The topological evaluation sequence determined by Kahn's algorithm.
    public let executionOrder: [NodeID]

    public init(
        nodeOutputs: [NodeID: DeterministicAudioBuffer],
        connectionOutputs: [UUID: DeterministicAudioBuffer] = [:],
        executionOrder: [NodeID]
    ) {
        self.nodeOutputs = nodeOutputs
        self.connectionOutputs = connectionOutputs
        self.executionOrder = executionOrder
    }

    public func output(for nodeID: NodeID) -> DeterministicAudioBuffer? {
        nodeOutputs[nodeID]
    }

    public func connectionOutput(for connectionID: UUID) -> DeterministicAudioBuffer? {
        connectionOutputs[connectionID]
    }

    public func destinationOutput(for destinationID: DestinationID) -> DeterministicAudioBuffer? {
        nodeOutputs[NodeID(rawValue: destinationID.rawValue)]
    }
}

/// Sample-accurate, deterministic evaluator for arbitrary directed acyclic audio graphs.
///
/// Implements Kahn's algorithm for topological sorting and executes nodes in dependency order:
/// `[Sources] ➔ [Mixers / Buses] ➔ [Processors] ➔ [Splitters] ➔ [Destinations]`
public struct DeterministicGraphEvaluator: Sendable {

    public init() {}

    /// Evaluates an arbitrary node and connection topology for `frameCount` samples.
    public func evaluate(
        nodes: [NodeID: GraphNode],
        connections: [DAGConnection],
        sourceInputs: [NodeID: DeterministicAudioBuffer],
        frameCount: Int,
        safetyPolicy: OutputSafetyPolicy = .limiter,
        nodeFormats: [NodeID: AudioFormatDescriptor] = [:],
        edgeContracts: [UUID: AudioFormatNegotiation] = [:]
    ) throws -> DAGEvaluationResult {
        guard !nodes.isEmpty else {
            return DAGEvaluationResult(nodeOutputs: [:], connectionOutputs: [:], executionOrder: [])
        }

        // 1. Compute in-degrees for Kahn's topological sort
        var inDegree: [NodeID: Int] = [:]
        for nodeID in nodes.keys {
            inDegree[nodeID] = 0
        }

        for conn in connections {
            if inDegree[conn.destinationNodeID] != nil {
                inDegree[conn.destinationNodeID]! += 1
            }
        }

        // 2. Initialize queue with source nodes (in-degree == 0)
        var queue: [NodeID] = []
        for (nodeID, degree) in inDegree {
            if degree == 0 {
                queue.append(nodeID)
            }
        }

        // Sort queue deterministically by UUID string for reproducible test execution
        queue.sort { $0.rawValue.uuidString < $1.rawValue.uuidString }

        var executionOrder: [NodeID] = []
        while !queue.isEmpty {
            let current = queue.removeFirst()
            executionOrder.append(current)

            let outgoing = connections.filter { $0.sourceNodeID == current }
            for conn in outgoing {
                if let deg = inDegree[conn.destinationNodeID] {
                    let newDeg = deg - 1
                    inDegree[conn.destinationNodeID] = newDeg
                    if newDeg == 0 {
                        queue.append(conn.destinationNodeID)
                        queue.sort { $0.rawValue.uuidString < $1.rawValue.uuidString }
                    }
                }
            }
        }

        // Cycle detection check
        guard executionOrder.count == nodes.count else {
            throw AudioRouterError.graphValidationError(.cycleDetected)
        }

        // 3. Step-by-step sample processing along topological order
        var nodeOutputs: [NodeID: DeterministicAudioBuffer] = [:]
        var connectionOutputs: [UUID: DeterministicAudioBuffer] = [:]

        for nodeID in executionOrder {
            guard let node = nodes[nodeID] else { continue }

            switch node {
            case .source:
                let input = sourceInputs[nodeID] ?? DeterministicSignalGenerator.silence(channels: 2, frames: frameCount)
                nodeOutputs[nodeID] = input

            case .bus(let bus):
                let incoming = connections.filter { $0.destinationNodeID == nodeID }
                let effectiveFrames = incoming.compactMap { nodeOutputs[$0.sourceNodeID]?.frameCount }.max() ?? frameCount
                let (summed, conns) = sumIncoming(
                    incoming: incoming,
                    upstreamOutputs: nodeOutputs,
                    targetChannels: bus.channelCount,
                    frameCount: effectiveFrames,
                    nodes: nodes,
                    nodeFormats: nodeFormats,
                    edgeContracts: edgeContracts
                )
                connectionOutputs.merge(conns) { (_, new) in new }
                let finalBus = bus.isMuted ? DeterministicSignalGenerator.silence(channels: bus.channelCount, frames: effectiveFrames) : summed.scaled(by: bus.gain)
                nodeOutputs[nodeID] = finalBus

            case .mixer(let mixer):
                let incoming = connections.filter { $0.destinationNodeID == nodeID }
                let effectiveFrames = incoming.compactMap { nodeOutputs[$0.sourceNodeID]?.frameCount }.max() ?? frameCount
                let (summed, conns) = sumIncoming(
                    incoming: incoming,
                    upstreamOutputs: nodeOutputs,
                    targetChannels: mixer.channelCount,
                    frameCount: effectiveFrames,
                    nodes: nodes,
                    nodeFormats: nodeFormats,
                    edgeContracts: edgeContracts
                )
                connectionOutputs.merge(conns) { (_, new) in new }
                let finalMixer = mixer.isMuted ? DeterministicSignalGenerator.silence(channels: mixer.channelCount, frames: effectiveFrames) : summed.scaled(by: mixer.masterGain)
                nodeOutputs[nodeID] = finalMixer

            case .processor(let proc):
                let incoming = connections.filter { $0.destinationNodeID == nodeID }
                let effectiveFrames = incoming.compactMap { nodeOutputs[$0.sourceNodeID]?.frameCount }.max() ?? frameCount
                let targetChannels = proc.ports.first(where: { $0.direction == .output })?.channelLayout.channelCount
                    ?? proc.ports.first(where: { $0.direction == .input })?.channelLayout.channelCount
                    ?? nodes[nodeID]?.channelLayout.channelCount
                    ?? proc.channelCount
                let (summed, conns) = sumIncoming(
                    incoming: incoming,
                    upstreamOutputs: nodeOutputs,
                    targetChannels: targetChannels,
                    frameCount: effectiveFrames,
                    nodes: nodes,
                    nodeFormats: nodeFormats,
                    edgeContracts: edgeContracts
                )
                connectionOutputs.merge(conns) { (_, new) in new }
                if proc.isBypassed {
                    nodeOutputs[nodeID] = summed
                } else if proc.kind == "invert" {
                    nodeOutputs[nodeID] = summed.scaled(by: -1.0 * proc.gain)
                } else {
                    nodeOutputs[nodeID] = summed.scaled(by: proc.gain)
                }

            case .splitter(let splitter):
                let incoming = connections.filter { $0.destinationNodeID == nodeID }
                let effectiveFrames = incoming.compactMap { nodeOutputs[$0.sourceNodeID]?.frameCount }.max() ?? frameCount
                let (summed, conns) = sumIncoming(
                    incoming: incoming,
                    upstreamOutputs: nodeOutputs,
                    targetChannels: splitter.channelCount,
                    frameCount: effectiveFrames,
                    nodes: nodes,
                    nodeFormats: nodeFormats,
                    edgeContracts: edgeContracts
                )
                connectionOutputs.merge(conns) { (_, new) in new }
                nodeOutputs[nodeID] = summed

            case .destination(let dest):
                let incoming = connections.filter { $0.destinationNodeID == nodeID }
                let targetChannels = dest.capabilities.outputChannelCount > 0 ? dest.capabilities.outputChannelCount : 2
                let effectiveFrames = incoming.compactMap { nodeOutputs[$0.sourceNodeID]?.frameCount }.max() ?? frameCount
                let (summed, conns) = sumIncoming(
                    incoming: incoming,
                    upstreamOutputs: nodeOutputs,
                    targetChannels: targetChannels,
                    frameCount: effectiveFrames,
                    nodes: nodes,
                    nodeFormats: nodeFormats,
                    edgeContracts: edgeContracts
                )
                connectionOutputs.merge(conns) { (_, new) in new }
                let protected = summed.applyingSafetyPolicy(safetyPolicy)
                nodeOutputs[nodeID] = protected
            }
        }

        return DAGEvaluationResult(nodeOutputs: nodeOutputs, connectionOutputs: connectionOutputs, executionOrder: executionOrder)
    }

    /// Evaluates a canonical `RoutingGraph` by constructing its node and connection DAG.
    public func evaluate(
        graph: RoutingGraph,
        sourceBuffers: [SourceID: DeterministicAudioBuffer],
        frameCount: Int,
        safetyPolicy: OutputSafetyPolicy = .limiter,
        nodeFormats: [NodeID: AudioFormatDescriptor] = [:],
        edgeContracts: [UUID: AudioFormatNegotiation] = [:]
    ) throws -> DAGEvaluationResult {
        var nodes: [NodeID: GraphNode] = graph.nodeCatalog
        var connections: [DAGConnection] = graph.connections
        var seenConnectionIDs = Set(connections.map(\.id))
        var sourceInputs: [NodeID: DeterministicAudioBuffer] = [:]

        // Register sources and inputs
        for (srcID, src) in graph.sourceEntities {
            let nid = NodeID(rawValue: srcID.rawValue)
            if nodes[nid] == nil {
                nodes[nid] = .source(SourceNode(id: srcID, displayName: src.displayName, capabilities: src.capabilities))
            }
            if let buf = sourceBuffers[srcID] {
                sourceInputs[nid] = buf
            }
        }

        // Register destinations
        for (dstID, dst) in graph.destinationEntities {
            let nid = NodeID(rawValue: dstID.rawValue)
            if nodes[nid] == nil {
                nodes[nid] = .destination(DestinationNode(id: dstID, displayName: dst.displayName, capabilities: dst.capabilities))
            }
        }

        // Add implicit route connections
        for route in graph.routeEntities.values where route.enabled {
            let connID = route.id.rawValue
            if !seenConnectionIDs.contains(connID) {
                let conn = DAGConnection(
                    id: connID,
                    sourceNodeID: NodeID(rawValue: route.sourceID.rawValue),
                    destinationNodeID: NodeID(rawValue: route.destinationID.rawValue),
                    gain: route.gain,
                    pan: route.balance,
                    isMuted: route.isMuted,
                    channelMapping: route.channelMapping
                )
                connections.append(conn)
                seenConnectionIDs.insert(connID)
            }
        }

        return try evaluate(
            nodes: nodes,
            connections: connections,
            sourceInputs: sourceInputs,
            frameCount: frameCount,
            safetyPolicy: safetyPolicy,
            nodeFormats: nodeFormats,
            edgeContracts: edgeContracts
        )
    }

    // MARK: - Private Helpers

    private func sumIncoming(
        incoming: [DAGConnection],
        upstreamOutputs: [NodeID: DeterministicAudioBuffer],
        targetChannels: Int,
        frameCount: Int,
        nodes: [NodeID: GraphNode] = [:],
        nodeFormats: [NodeID: AudioFormatDescriptor] = [:],
        edgeContracts: [UUID: AudioFormatNegotiation] = [:]
    ) -> (summed: DeterministicAudioBuffer, connectionOutputs: [UUID: DeterministicAudioBuffer]) {
        // First pass: compute each connection's resampled upstream buffer (P2-012, P2-018)
        var preparedUpstreams: [UUID: DeterministicAudioBuffer] = [:]
        for conn in incoming {
            guard var upstream = upstreamOutputs[conn.sourceNodeID] else { continue }

            if let contract = edgeContracts[conn.id] {
                if contract.requiresSampleRateConversion {
                    if let resampled = try? DeterministicAudioResampler().resample(upstream, from: contract.sourceFormat.sampleRate, to: contract.destinationFormat.sampleRate) {
                        upstream = resampled
                    }
                }
            } else if let srcFmt = nodeFormats[conn.sourceNodeID],
               let dstFmt = nodeFormats[conn.destinationNodeID] {
                if srcFmt.sampleRate > 0 && dstFmt.sampleRate > 0 && abs(srcFmt.sampleRate - dstFmt.sampleRate) > 0.001 {
                    if let resampled = try? DeterministicAudioResampler().resample(upstream, from: srcFmt.sampleRate, to: dstFmt.sampleRate) {
                        upstream = resampled
                    }
                }
            }
            preparedUpstreams[conn.id] = upstream
        }

        let actualFrames = max(frameCount, preparedUpstreams.values.map(\.frameCount).max() ?? 0)

        guard !incoming.isEmpty else {
            return (
                summed: DeterministicSignalGenerator.silence(channels: targetChannels, frames: actualFrames),
                connectionOutputs: [:]
            )
        }

        var masterAccumulator: [[Float]] = Array(
            repeating: Array(repeating: Float.zero, count: actualFrames),
            count: targetChannels
        )
        var connectionOutputs: [UUID: DeterministicAudioBuffer] = [:]

        for conn in incoming {
            guard !conn.isMuted else {
                connectionOutputs[conn.id] = DeterministicSignalGenerator.silence(channels: targetChannels, frames: actualFrames)
                continue
            }
            guard let upstream = preparedUpstreams[conn.id] else { continue }

            // Resolve channel mapping semantically if layouts are declared on nodes (P2-011)
            let srcLayout = nodes[conn.sourceNodeID]?.channelLayout
            let dstLayout = nodes[conn.destinationNodeID]?.channelLayout
            let effectiveMapping: ChannelMapping
            if let src = srcLayout, let dst = dstLayout {
                effectiveMapping = conn.channelMapping.resolved(sourceLayout: src, destinationLayout: dst)
            } else {
                effectiveMapping = conn.channelMapping
            }

            // Apply connection gain and pan
            let effectiveGain = conn.gain
            let leftPan = conn.pan <= 0 ? 1.0 : (1.0 - conn.pan)
            let rightPan = conn.pan >= 0 ? 1.0 : (1.0 + conn.pan)

            var connAccumulator: [[Float]] = Array(
                repeating: Array(repeating: Float.zero, count: actualFrames),
                count: targetChannels
            )

            for mapping in effectiveMapping.mappings {
                guard mapping.inputChannel < upstream.channelCount,
                      mapping.outputChannel < targetChannels else { continue }
                let inChan = mapping.inputChannel
                let outChan = mapping.outputChannel

                let panMultiplier: Float
                if targetChannels == 2 && outChan == 0 {
                    panMultiplier = leftPan
                } else if targetChannels == 2 && outChan == 1 {
                    panMultiplier = rightPan
                } else {
                    panMultiplier = 1.0
                }
                let totalGain = effectiveGain * mapping.gain * panMultiplier

                let srcSamples = upstream.channels[inChan]
                let sampleLimit = min(actualFrames, srcSamples.count)
                for i in 0..<sampleLimit {
                    let sampleVal = srcSamples[i] * totalGain
                    connAccumulator[outChan][i] += sampleVal
                    masterAccumulator[outChan][i] += sampleVal
                }
            }

            connectionOutputs[conn.id] = DeterministicAudioBuffer(channels: connAccumulator)
        }

        return (
            summed: DeterministicAudioBuffer(channels: masterAccumulator),
            connectionOutputs: connectionOutputs
        )
    }
}
