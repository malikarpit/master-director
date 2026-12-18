import Foundation

/// Pure compiler transforming a canonical `Graph` or `RoutingGraph` into an `ExecutionPlan`.
///
/// The compilation pipeline:
///   Canonical Graph
///     → Filter enabled & active routes
///     → Resolve source → live ProcessRecord
///     → Resolve destination → live DeviceRecord
///     → Produce RouteExecutionSpec & RouteExecution per valid route
///     → Wrap into an ExecutionPlan
///
/// Hook for intercepting and injecting failures during the compilation pipeline.
public protocol CompilationIntercepting: Sendable {
    func shouldFailFormatNegotiation(sourceID: SourceID, destinationID: DestinationID) async -> AudioRouterError?
}

/// Pure function: no mutable state, fully deterministic and unit testable.
public struct GraphCompiler: Sendable {
    public let interceptor: (any CompilationIntercepting)?

    public init(interceptor: (any CompilationIntercepting)? = nil) {
        self.interceptor = interceptor
    }

    /// Internal test helper for compiling a collection of domain routes into an execution plan.
    internal func compile(
        routes: [Route],
        revision: StateRevision = StateRevision(rawValue: 1),
        deviceProvider: any DeviceProviding,
        processProvider: any ProcessProviding,
        capabilities: EngineCapabilities = .standard
    ) async throws -> ExecutionPlan {
        var sources: [SourceID: Source] = [:]
        var destinations: [DestinationID: Destination] = [:]
        var routesMap: [RouteID: Route] = [:]
        var nodeCatalog: [NodeID: GraphNode] = [:]

        for r in routes {
            routesMap[r.id] = r
            let src = r.source
            let s = Source(
                id: r.sourceID,
                displayName: src.displayName,
                kind: .application,
                identity: SourceIdentity(bundleIdentifier: src.bundleID.rawValue),
                availability: .available
            )
            sources[r.sourceID] = s
            nodeCatalog[NodeID(rawValue: r.sourceID.rawValue)] = .source(
                SourceNode(id: r.sourceID, displayName: src.displayName, capabilities: SourceCapabilities())
            )

            let dst = r.destination
            let d = Destination(
                id: r.destinationID,
                displayName: dst.displayName,
                platformUID: dst.deviceUID.rawValue,
                kind: .physicalOutput,
                availability: .available
            )
            destinations[r.destinationID] = d
            nodeCatalog[NodeID(rawValue: r.destinationID.rawValue)] = .destination(
                DestinationNode(id: r.destinationID, displayName: dst.displayName, capabilities: DestinationCapabilities())
            )
        }

        let graph = RoutingGraph(
            revision: revision,
            executionRevision: StateRevision(rawValue: 0),
            sourceEntities: sources,
            destinationEntities: destinations,
            routeEntities: routesMap,
            nodeCatalog: nodeCatalog,
            routingPolicy: RoutingPolicy()
        )

        return try await compile(
            graph: graph,
            deviceProvider: deviceProvider,
            processProvider: processProvider,
            capabilities: capabilities
        )
    }

    /// Compiles a canonical RoutingGraph directly into an execution plan.
    public func compile(
        graph: RoutingGraph,
        deviceProvider: any DeviceProviding,
        processProvider: any ProcessProviding,
        capabilities: EngineCapabilities = .standard
    ) async throws -> ExecutionPlan {
        try GraphValidator().validate(graph: graph)

        let sources = graph.sourceEntities
        let destinations = graph.destinationEntities
        let routes = graph.routeEntities

        var specs: [RouteExecutionSpec] = []
        var routeExecutions: [RouteExecution] = []
        var sourceBindings: [SourceBinding] = []
        var destinationBindings: [DestinationBinding] = []
        var sourcesByProcess: [PlatformObjectHandle: (source: Source, process: ProcessRecord, routeIDs: Set<RouteID>, muteSource: Bool, format: AudioFormatDescriptor)] = [:]
        var destsByDevice: [DeviceUID: (destination: Destination, device: DeviceRecord, routeIDs: Set<RouteID>, format: AudioFormatDescriptor)] = [:]
        var routeBindings: [RouteBinding] = []

        let allProcesses = await processProvider.currentProcesses()
        let allDevices = await deviceProvider.currentDevices()

        for routeID in graph.routes {
            guard let route = routes[routeID], route.enabled && route.desiredState == .active else {
                continue
            }

            guard let source = sources[route.sourceID] else {
                continue
            }

            // Gate 12: Never compile physical execution routes for non-routable sources
            guard source.capabilities.independentlyRoutable else {
                continue
            }

            guard let destination = destinations[route.destinationID] else {
                continue
            }

            // Match source to running/dormant process
            let matchedProcess: ProcessRecord? = {
                if let pid = source.identity.processIdentifier {
                    if let exact = allProcesses.first(where: { $0.pid == pid && $0.isRunning }) ??
                                   allProcesses.first(where: { $0.pid == pid }) {
                        return exact
                    }
                }
                if let bundle = source.identity.bundleIdentifier {
                    if bundle == "com.apple.Safari" || bundle == "com.apple.WebKit.GPU" {
                        if let gpuProc = allProcesses.first(where: { $0.bundleID?.rawValue == "com.apple.WebKit.GPU" && $0.isRunning }) ??
                                         allProcesses.first(where: { $0.bundleID?.rawValue == "com.apple.WebKit.GPU" }) {
                            return gpuProc
                        }
                    }
                    let matching = allProcesses.filter { $0.bundleID?.rawValue == bundle }
                    return matching.first(where: { $0.isRunning }) ?? matching.first
                }
                return nil
            }()

            guard let process = matchedProcess else {
                continue
            }

            // Match destination to active hardware device
            let matchedDevice: DeviceRecord? = {
                if let uid = destination.platformUID {
                    return allDevices.first { $0.uid.rawValue == uid && $0.direction == .output && $0.isAlive }
                }
                return allDevices.first { ($0.uid.rawValue == destination.displayName || $0.name == destination.displayName) && $0.direction == .output && $0.isAlive }
            }()

            guard let device = matchedDevice else {
                continue
            }

            // Dynamic format validation
            if let sourceFormat = source.format {
                guard sourceFormat.sampleRate.isFinite && sourceFormat.sampleRate > 0 else {
                    throw AudioRouterError.compilationFailed("Source '\(source.displayName)' has invalid sample rate: \(sourceFormat.sampleRate)")
                }
            }

            let destFormat = device.outputFormat
            let effectiveSourceFormat = source.format ?? destFormat

            if let interceptor, let failure = await interceptor.shouldFailFormatNegotiation(sourceID: route.sourceID, destinationID: route.destinationID) {
                throw failure
            }

            let negotiation: AudioFormatNegotiation
            do {
                negotiation = try AudioFormatNegotiator.negotiate(
                    source: effectiveSourceFormat,
                    destination: destFormat,
                    supportedSampleRates: device.availableSampleRates
                )
            } catch {
                throw AudioRouterError.compilationFailed("Format negotiation failed for route \(route.id) between source '\(source.displayName)' and destination '\(destination.displayName)': \(error)")
            }
            let boundSampleRate = negotiation.processingSampleRate
            let processingFormat = AudioFormatDescriptor(
                sampleRate: boundSampleRate,
                channelCount: destFormat.channelCount,
                bitDepth: 32,
                isFloat: true,
                isInterleaved: false,
                clockDomain: destFormat.clockDomain
            )

            let sBinding = SourceBinding(
                sourceID: route.sourceID,
                processObjectID: process.processObjectID,
                bundleID: process.bundleID?.rawValue ?? "unknown"
            )
            sourceBindings.append(sBinding)

            let dBinding = DestinationBinding(
                destinationID: route.destinationID,
                deviceUID: device.uid.rawValue,
                sampleRate: boundSampleRate
            )
            destinationBindings.append(dBinding)

            let spec = RouteExecutionSpec(
                routeID: route.id,
                processObjectID: process.processObjectID,
                outputDevice: device,
                sourceFormat: effectiveSourceFormat,
                destinationFormat: destFormat,
                processingFormat: processingFormat,
                configuration: route.configuration
            )
            specs.append(spec)

            let execution = RouteExecution(
                routeID: route.id,
                sourceBinding: sBinding,
                destinationBinding: dBinding,
                processing: ProcessingChain(
                    gain: route.gain,
                    balance: route.balance,
                    isMuted: route.isMuted,
                    requiresSampleRateConversion: negotiation.requiresSampleRateConversion,
                    requiresChannelConversion: negotiation.requiresChannelConversion,
                    requiresClockDriftManagement: negotiation.requiresClockDriftManagement
                )
            )
            routeExecutions.append(execution)

            // Phase 3: Track shared source capture
            let procID = process.processObjectID
            if var existing = sourcesByProcess[procID] {
                existing.routeIDs.insert(route.id)
                if route.configuration.muteSource {
                    existing.muteSource = true
                }
                sourcesByProcess[procID] = existing
            } else {
                sourcesByProcess[procID] = (
                    source: source,
                    process: process,
                    routeIDs: [route.id],
                    muteSource: route.configuration.muteSource,
                    format: effectiveSourceFormat
                )
            }

            // Phase 3: Track shared destination output
            let devUID = device.uid
            if var existing = destsByDevice[devUID] {
                existing.routeIDs.insert(route.id)
                destsByDevice[devUID] = existing
            } else {
                destsByDevice[devUID] = (
                    destination: destination,
                    device: device,
                    routeIDs: [route.id],
                    format: destFormat
                )
            }

            let transport = AudioExecutionTransportDescriptor(
                sampleFormat: processingFormat,
                frameCountPerCallback: 512,
                timestampBasis: .audioTimeStamp,
                bufferOwnership: .ioProcProvided,
                conversionResponsibility: negotiation.requiresSampleRateConversion ? .runtime : .none
            )

            let binding = RouteBinding(
                routeID: route.id,
                sourceGroupID: process.processObjectID,
                destinationGroupID: device.uid,
                configuration: route.configuration,
                transport: transport,
                processing: execution.processing
            )
            routeBindings.append(binding)
        }

        // Merge explicit graph connections and active routes as DAG connections
        var allConnections: [DAGConnection] = graph.connections
        var seenConnectionIDs = Set(allConnections.map(\.id))
        var seenPathKeys = Set(allConnections.map { "\($0.sourceNodeID.rawValue)->\($0.destinationNodeID.rawValue)" })

        for routeID in graph.routes {
            guard let route = routes[routeID], route.enabled && route.desiredState == .active else { continue }
            let pathKey = "\(route.sourceID.rawValue)->\(route.destinationID.rawValue)"
            if !seenConnectionIDs.contains(route.id.rawValue) && !seenPathKeys.contains(pathKey) {
                let conn = DAGConnection(
                    id: route.id.rawValue,
                    sourceNodeID: NodeID(rawValue: route.sourceID.rawValue),
                    destinationNodeID: NodeID(rawValue: route.destinationID.rawValue),
                    gain: route.gain,
                    pan: route.balance,
                    isMuted: route.isMuted,
                    channelMapping: route.channelMapping
                )
                allConnections.append(conn)
                seenConnectionIDs.insert(conn.id)
                seenPathKeys.insert(pathKey)
            }
        }

        // Build comprehensive node catalog
        var allNodes: [NodeID: GraphNode] = graph.nodeCatalog
        for (sID, src) in sources {
            let nid = NodeID(rawValue: sID.rawValue)
            let desiredLayout = src.format?.channelLayout ?? .stereo
            if let existing = allNodes[nid] {
                if case .source(var sNode) = existing {
                    if let srcFmtLayout = src.format?.channelLayout,
                       sNode.ports.first(where: { $0.direction == .output })?.channelLayout != srcFmtLayout {
                        sNode.ports = sNode.ports.map { port in
                            if port.direction == .output {
                                return GraphPort(id: port.id, nodeID: port.nodeID, direction: port.direction, channelLayout: srcFmtLayout, label: port.label)
                            }
                            return port
                        }
                        allNodes[nid] = .source(sNode)
                    }
                }
            } else {
                allNodes[nid] = .source(SourceNode(id: sID, displayName: src.displayName, capabilities: src.capabilities, channelLayout: desiredLayout))
            }
        }
        for (dID, dst) in destinations {
            let nid = NodeID(rawValue: dID.rawValue)
            if allNodes[nid] == nil {
                allNodes[nid] = .destination(DestinationNode(id: dID, displayName: dst.displayName, capabilities: dst.capabilities))
            }
        }

        // Synthesize runtime bindings for pure DAG endpoint nodes (P2-015)
        for (_, node) in allNodes {
            switch node {
            case .source(let sNode):
                if !sourceBindings.contains(where: { $0.sourceID == sNode.id }) {
                    let source = sources[sNode.id] ?? Source(
                        id: sNode.id,
                        displayName: sNode.displayName,
                        kind: .application,
                        identity: SourceIdentity(identityScope: .application),
                        capabilities: sNode.capabilities
                    )
                    let matchedProcess: ProcessRecord? = {
                        if let pid = source.identity.processIdentifier {
                            if let exact = allProcesses.first(where: { $0.pid == pid && $0.isRunning }) ??
                                           allProcesses.first(where: { $0.pid == pid }) {
                                return exact
                            }
                        }
                        if let bundle = source.identity.bundleIdentifier {
                            if bundle == "com.apple.Safari" || bundle == "com.apple.WebKit.GPU" {
                                if let gpuProc = allProcesses.first(where: { $0.bundleID?.rawValue == "com.apple.WebKit.GPU" && $0.isRunning }) ??
                                                 allProcesses.first(where: { $0.bundleID?.rawValue == "com.apple.WebKit.GPU" }) {
                                    return gpuProc
                                }
                            }
                            let matching = allProcesses.filter { $0.bundleID?.rawValue == bundle }
                            if let match = matching.first(where: { $0.isRunning }) ?? matching.first {
                                return match
                            }
                        }
                        return allProcesses.first
                    }()

                    if let process = matchedProcess {
                        let sBinding = SourceBinding(
                            sourceID: sNode.id,
                            processObjectID: process.processObjectID,
                            bundleID: process.bundleID?.rawValue ?? source.identity.bundleIdentifier ?? ""
                        )
                        sourceBindings.append(sBinding)

                        let procID = process.processObjectID
                        if sourcesByProcess[procID] == nil {
                            sourcesByProcess[procID] = (
                                source: source,
                                process: process,
                                routeIDs: [],
                                muteSource: false,
                                format: source.format ?? .standardProcessing
                            )
                        }
                    }
                }
            case .destination(let dNode):
                if !destinationBindings.contains(where: { $0.destinationID == dNode.id }) {
                    let destination = destinations[dNode.id] ?? Destination(id: dNode.id, displayName: dNode.displayName, capabilities: dNode.capabilities)
                    let matchedDevice: DeviceRecord? = {
                        if let uid = destination.platformUID {
                            return allDevices.first { $0.uid.rawValue == uid && $0.direction == .output && $0.isAlive }
                        }
                        return allDevices.first { ($0.uid.rawValue == destination.displayName || $0.name == destination.displayName) && $0.direction == .output && $0.isAlive } ??
                               allDevices.first { $0.direction == .output && $0.isAlive }
                    }()

                    if let device = matchedDevice {
                        let boundSampleRate = device.nominalSampleRate > 0 ? device.nominalSampleRate : 48000.0
                        let dBinding = DestinationBinding(
                            destinationID: dNode.id,
                            deviceUID: device.uid.rawValue,
                            sampleRate: boundSampleRate
                        )
                        destinationBindings.append(dBinding)

                        let devUID = device.uid
                        if destsByDevice[devUID] == nil {
                            destsByDevice[devUID] = (
                                destination: destination,
                                device: device,
                                routeIDs: [],
                                format: device.outputFormat
                            )
                        }
                    }
                }
            case .bus, .mixer, .splitter, .processor:
                break
            }
        }

        // Topological sort via Kahn's algorithm for deterministic execution
        var inDegree: [NodeID: Int] = [:]
        for nodeID in allNodes.keys {
            inDegree[nodeID] = 0
        }
        for conn in allConnections {
            if inDegree[conn.destinationNodeID] != nil {
                inDegree[conn.destinationNodeID]! += 1
            }
        }
        var queue: [NodeID] = []
        for (nodeID, degree) in inDegree where degree == 0 {
            queue.append(nodeID)
        }
        queue.sort { $0.rawValue.uuidString < $1.rawValue.uuidString }

        var executionOrder: [NodeID] = []
        while !queue.isEmpty {
            let current = queue.removeFirst()
            executionOrder.append(current)
            let outgoing = allConnections.filter { $0.sourceNodeID == current }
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

        let sharedSources = sourcesByProcess.values.map { item in
            SharedSourceExecution(
                sourceID: item.source.id,
                processObjectID: item.process.processObjectID,
                bundleID: item.process.bundleID?.rawValue ?? item.source.identity.bundleIdentifier ?? "",
                captureFormat: item.format,
                muteSource: item.muteSource,
                routeIDs: item.routeIDs
            )
        }.sorted { $0.processObjectID < $1.processObjectID }

        let sharedDestinations = destsByDevice.values.map { item in
            SharedDestinationExecution(
                destinationID: item.destination.id,
                deviceUID: item.device.uid,
                outputDevice: item.device,
                outputFormat: item.format,
                routeIDs: item.routeIDs
            )
        }.sorted { $0.deviceUID.rawValue < $1.deviceUID.rawValue }

        // Compute format per node in the graph (P2-012: bidirectional propagation)
        var nodeFormats: [NodeID: AudioFormatDescriptor] = [:]

        // Pass 1: seed known endpoint formats (sources and destinations have definitive formats)
        for (nodeID, node) in allNodes {
            switch node {
            case .source(let sNode):
                if let src = sources[sNode.id], let fmt = src.format {
                    nodeFormats[nodeID] = fmt
                } else if let sInfo = sourcesByProcess.values.first(where: { $0.source.id == sNode.id }) {
                    nodeFormats[nodeID] = sInfo.format
                } else {
                    nodeFormats[nodeID] = .standardProcessing
                }
            case .destination(let dNode):
                if let dInfo = destsByDevice.values.first(where: { $0.destination.id == dNode.id }) {
                    nodeFormats[nodeID] = dInfo.format
                } else if let dBinding = destinationBindings.first(where: { $0.destinationID == dNode.id }),
                          let dev = allDevices.first(where: { $0.uid.rawValue == dBinding.deviceUID }) {
                    nodeFormats[nodeID] = dev.outputFormat
                } else {
                    nodeFormats[nodeID] = .standardProcessing
                }
            case .bus(let b):
                let ch = b.channelCount > 0 ? b.channelCount : 2
                // Placeholder — sample rate will be resolved in propagation passes below
                nodeFormats[nodeID] = AudioFormatDescriptor(sampleRate: 0.0, channelCount: UInt32(ch), bitDepth: 32, isFloat: true, isInterleaved: false)
            case .mixer(let m):
                let ch = m.channelCount > 0 ? m.channelCount : 2
                nodeFormats[nodeID] = AudioFormatDescriptor(sampleRate: 0.0, channelCount: UInt32(ch), bitDepth: 32, isFloat: true, isInterleaved: false)
            case .splitter(let s):
                let ch = s.channelCount > 0 ? s.channelCount : 2
                nodeFormats[nodeID] = AudioFormatDescriptor(sampleRate: 0.0, channelCount: UInt32(ch), bitDepth: 32, isFloat: true, isInterleaved: false)
            case .processor(let p):
                let ch = p.channelCount > 0 ? p.channelCount : (p.ports.first(where: { $0.direction == .output })?.channelLayout.channelCount ?? 2)
                nodeFormats[nodeID] = AudioFormatDescriptor(sampleRate: 0.0, channelCount: UInt32(ch), bitDepth: 32, isFloat: true, isInterleaved: false)
            }
        }

        // Pass 2a: Propagate destination rate upstream into intermediate nodes until stable.
        // Priority 1: All nodes feeding into a destination inherit the destination's sample rate and clock domain.
        var changed = true
        var iterations = 0
        while changed && iterations < allNodes.count + 2 {
            changed = false
            iterations += 1
            for conn in allConnections {
                let srcFmt = nodeFormats[conn.sourceNodeID]
                let dstFmt = nodeFormats[conn.destinationNodeID]

                // Propagate destination rate upstream into intermediate nodes
                if let dFmt = dstFmt, dFmt.sampleRate > 0,
                   let sFmt = srcFmt, sFmt.sampleRate == 0 {
                    nodeFormats[conn.sourceNodeID] = AudioFormatDescriptor(
                        sampleRate: dFmt.sampleRate,
                        channelCount: sFmt.channelCount,
                        bitDepth: sFmt.bitDepth,
                        isFloat: sFmt.isFloat,
                        isInterleaved: sFmt.isInterleaved,
                        clockDomain: dFmt.clockDomain
                    )
                    changed = true
                }
            }
        }

        // Pass 2b: Propagate source rate downstream into remaining unassigned intermediate nodes.
        // Priority 2: Nodes not feeding into a destination inherit the upstream source rate.
        changed = true
        iterations = 0
        while changed && iterations < allNodes.count + 2 {
            changed = false
            iterations += 1
            for conn in allConnections {
                let srcFmt = nodeFormats[conn.sourceNodeID]
                let dstFmt = nodeFormats[conn.destinationNodeID]

                if let sFmt = srcFmt, sFmt.sampleRate > 0,
                   let dFmt = dstFmt, dFmt.sampleRate == 0 {
                    nodeFormats[conn.destinationNodeID] = AudioFormatDescriptor(
                        sampleRate: sFmt.sampleRate,
                        channelCount: dFmt.channelCount,
                        bitDepth: dFmt.bitDepth,
                        isFloat: dFmt.isFloat,
                        isInterleaved: dFmt.isInterleaved,
                        clockDomain: sFmt.clockDomain
                    )
                    changed = true
                }
            }
        }

        // Pass 3: Fallback — any node still with sampleRate == 0 defaults to engine processing rate
        for (nodeID, fmt) in nodeFormats where fmt.sampleRate == 0 {
            nodeFormats[nodeID] = AudioFormatDescriptor(
                sampleRate: 48000.0,
                channelCount: fmt.channelCount,
                bitDepth: fmt.bitDepth,
                isFloat: fmt.isFloat,
                isInterleaved: fmt.isInterleaved,
                clockDomain: 0
            )
        }

        // Pass 4: Synthesize explicit per-edge negotiated format contracts (P2-018)
        var edgeContracts: [UUID: AudioFormatNegotiation] = [:]
        for conn in allConnections {
            if let srcFmt = nodeFormats[conn.sourceNodeID],
               let dstFmt = nodeFormats[conn.destinationNodeID] {
                edgeContracts[conn.id] = AudioFormatNegotiation(
                    sourceFormat: srcFmt,
                    destinationFormat: dstFmt,
                    processingSampleRate: dstFmt.sampleRate
                )
            }
        }

        return ExecutionPlan(
            id: ExecutionPlanID(),
            revision: graph.revision,
            routes: specs,
            sharedSources: sharedSources,
            sharedDestinations: sharedDestinations,
            routeBindings: routeBindings,
            sourceBindings: sourceBindings,
            destinationBindings: destinationBindings,
            routeExecutions: routeExecutions,
            generation: graph.revision.rawValue,
            nodes: allNodes,
            connections: allConnections,
            executionOrder: executionOrder,
            safetyPolicy: graph.outputSafetyPolicy,
            nodeFormats: nodeFormats,
            edgeContracts: edgeContracts
        )
    }

    private func matchProcess(
        for source: SourceEndpoint,
        in processes: [ProcessRecord]
    ) -> ProcessRecord? {
        if let pid = source.processObjectID {
            return processes.first { $0.processObjectID == pid }
        }

        if source.bundleID.rawValue == "com.apple.Safari" {
            if let gpuProc = processes.first(where: { $0.bundleID?.rawValue == "com.apple.WebKit.GPU" && $0.isRunning }) ??
                             processes.first(where: { $0.bundleID?.rawValue == "com.apple.WebKit.GPU" }) {
                return gpuProc
            }
        }

        let matching = processes.filter { $0.bundleID == source.bundleID }
        return matching.first(where: { $0.isRunning }) ?? matching.first
    }
}
