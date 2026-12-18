import Foundation
import AudioRouterCore

/// Pure functional adapter translating canonical `AudioRouterSnapshot` domain models
/// into visual `GraphNodeModel` and `GraphConnectionModel` presentation representations.
public struct GraphCommandAdapter {

    public static let columnSourceX: Double = 120.0
    public static let columnBusX: Double = 480.0
    public static let columnDestinationX: Double = 840.0
    public static let verticalPitch: Double = 140.0
    public static let topMargin: Double = 100.0

    /// Constructs visual node models from an immutable snapshot, applying user layout positions or auto-layout columns.
    public static func buildNodes(
        from snapshot: AudioRouterSnapshot,
        layout: GraphLayoutState = GraphLayoutState()
    ) -> [GraphNodeModel] {
        var result: [GraphNodeModel] = []

        // Partition standard sources vs child browser tabs
        let tabSources = snapshot.sources.filter { $0.identity.identityScope == .browserTab }
        let standardSources = snapshot.sources.filter { $0.identity.identityScope != .browserTab }

        let safariTabItems: [MixerTabItem] = tabSources.map { tab in
            MixerTabItem(
                id: tab.identity.browserIdentity?.tabID ?? tab.id.rawValue.uuidString,
                title: tab.displayName,
                origin: tab.identity.browserIdentity?.origin,
                url: tab.identity.browserIdentity?.url,
                isAudible: tab.identity.browserIdentity?.isAudible ?? false,
                isIndependentlyRoutable: tab.capabilities.independentlyRoutable
            )
        }

        var sourcesToProcess = standardSources
        let hasSafariNode = standardSources.contains {
            $0.identity.bundleIdentifier == "com.apple.Safari" || $0.identity.bundleIdentifier == "com.apple.WebKit.GPU"
        }
        if !safariTabItems.isEmpty && !hasSafariNode {
            let synthSource = Source(
                id: SourceID(),
                displayName: "Safari",
                kind: .application,
                identity: SourceIdentity(bundleIdentifier: "com.apple.Safari", identityScope: .application),
                capabilities: SourceCapabilities(identified: true, independentlyRoutable: true),
                availability: .available
            )
            sourcesToProcess.append(synthSource)
        }

        // Sort sources: active/available sources first, then alphabetically
        let sortedSources = sourcesToProcess.sorted { a, b in
            if a.availability.isAvailable != b.availability.isAvailable {
                return a.availability.isAvailable && !b.availability.isAvailable
            }
            return a.displayName < b.displayName
        }

        // 1. Process Source Nodes in a multi-column grid (up to 5 rows per column)
        let maxRowsPerCol = 5
        for (index, source) in sortedSources.enumerated() {
            let nodeID = NodeID(rawValue: source.id.rawValue)
            let col = index / maxRowsPerCol
            let row = index % maxRowsPerCol
            let defaultPos = GraphPoint(
                x: columnSourceX + Double(col) * 260.0,
                y: topMargin + Double(row) * verticalPitch
            )
            let pos = layout.positions[nodeID] ?? defaultPos

            let isSafari = (source.identity.bundleIdentifier == "com.apple.Safari" || source.identity.bundleIdentifier == "com.apple.WebKit.GPU")
            let childTabs = isSafari ? safariTabItems : []

            // Gate 15: Non-routable entities NEVER receive draggable output ports
            let outputPorts: [GraphPortModel]
            if source.capabilities.independentlyRoutable {
                let port = GraphPortModel(nodeID: nodeID, portType: .output, label: "Out")
                outputPorts = [port]
            } else {
                outputPorts = []
            }

            let subtitle = source.identity.bundleIdentifier ?? "Source"

            let node = GraphNodeModel(
                id: nodeID,
                sourceID: source.id,
                destinationID: nil,
                title: source.displayName,
                subtitle: subtitle,
                kind: .source,
                availability: source.availability,
                position: pos,
                inputPorts: [],
                outputPorts: outputPorts,
                childTabs: childTabs
            )
            result.append(node)
        }

        // 2. Process Destination Nodes (Column to the right of sources)
        let sourceCols = max(1, (sortedSources.count + maxRowsPerCol - 1) / maxRowsPerCol)
        let destX = max(columnDestinationX, columnSourceX + Double(sourceCols) * 260.0 + 140.0)
        for (index, destination) in snapshot.destinations.enumerated() {
            let nodeID = NodeID(rawValue: destination.id.rawValue)
            let defaultPos = GraphPoint(
                x: destX,
                y: topMargin + Double(index) * verticalPitch
            )
            let pos = layout.positions[nodeID] ?? defaultPos

            let port = GraphPortModel(nodeID: nodeID, portType: .input, label: "In")
            let ch = destination.capabilities.outputChannelCount
            let sr = Int((destination.capabilities.supportedSampleRates.first ?? 48000) / 1000)
            let subtitle = "\(ch)ch • \(sr)kHz"

            let node = GraphNodeModel(
                id: nodeID,
                sourceID: nil,
                destinationID: destination.id,
                title: destination.displayName,
                subtitle: subtitle,
                kind: .destination,
                availability: destination.availability,
                position: pos,
                inputPorts: [port],
                outputPorts: []
            )
            result.append(node)
        }

        return result
    }

    /// Constructs visual connection models from an immutable snapshot and active nodes.
    public static func buildConnections(
        from snapshot: AudioRouterSnapshot,
        nodes: [GraphNodeModel]
    ) -> [GraphConnectionModel] {
        let nodeMap = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })

        return snapshot.routes.map { route in
            let srcNodeID = NodeID(rawValue: route.sourceID.rawValue)
            let dstNodeID = NodeID(rawValue: route.destinationID.rawValue)

            let srcNode = nodeMap[srcNodeID]
            let dstNode = nodeMap[dstNodeID]

            let isSrcAvailable = srcNode?.isAvailable ?? false
            let isDstAvailable = dstNode?.isAvailable ?? false
            let isDegraded = !isSrcAvailable || !isDstAvailable || route.actualState == .unavailable || route.actualState == .error || route.actualState == .permissionDenied

            let gainDB = MixerCommandAdapter.linearToDB(route.gain)

            return GraphConnectionModel(
                id: route.id,
                sourceID: route.sourceID,
                destinationID: route.destinationID,
                sourceNodeID: srcNodeID,
                destinationNodeID: dstNodeID,
                gain: route.gain,
                gainDB: gainDB,
                isMuted: route.isMuted,
                balance: route.balance,
                isEnabled: route.enabled,
                isDegraded: isDegraded,
                actualState: route.actualState,
                desiredState: route.desiredState,
                failureReason: route.failureReason,
                failureReasonCode: route.failureReasonCode
            )
        }
    }
}
