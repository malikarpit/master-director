import Foundation
import SwiftUI
import AudioRouterCore

/// Central MainActor presentation model for the AudioRouter interactive visual graph.
/// Coordinates spatial node layout, interactive wire authoring, viewport transformations,
/// and bidirectional synchronization with the authoritative `AudioRouterEngine`.
@MainActor
public final class GraphViewModel: ObservableObject {

    @Published public private(set) var nodes: [GraphNodeModel] = []
    @Published public private(set) var connections: [GraphConnectionModel] = []
    @Published public var selection: GraphSelectionState = GraphSelectionState()
    @Published public var viewport: GraphViewportState = GraphViewportState()
    @Published public var layout: GraphLayoutState = GraphLayoutState()
    @Published public var connectionDrag: ConnectionDragState? = nil
    @Published public var validationError: String? = nil
    @Published public private(set) var activeProfile: Profile? = nil
    @Published public private(set) var availableProfiles: [Profile] = []

    private let engine: any AudioRouterEngine
    private var eventSubscriptionTask: Task<Void, Never>?
    private var meterSubscriptionTask: Task<Void, Never>?

    public init(engine: any AudioRouterEngine) {
        self.engine = engine
    }

    deinit {
        eventSubscriptionTask?.cancel()
        meterSubscriptionTask?.cancel()
    }

    /// Boots the view model: fetches the initial snapshot and starts event subscriptions.
    public func start() async {
        await refresh()
        subscribeToEvents()
    }

    /// Stops background tasks when the graph view is hidden or closed.
    public func stop() {
        eventSubscriptionTask?.cancel()
        eventSubscriptionTask = nil
        meterSubscriptionTask?.cancel()
        meterSubscriptionTask = nil
    }

    /// Pulls the latest immutable snapshot from the audio engine and rebuilds presentation models.
    public func refresh() async {
        let snapshot = await engine.snapshot()
        self.availableProfiles = snapshot.profiles
        self.activeProfile = snapshot.profiles.first { $0.id == snapshot.activeProfileID }
        if let active = self.activeProfile, !active.layoutMetadata.isEmpty {
            for (nodeID, pt) in active.layoutMetadata {
                self.layout.positions[nodeID] = pt
            }
        }
        self.nodes = GraphCommandAdapter.buildNodes(from: snapshot, layout: layout)
        self.connections = GraphCommandAdapter.buildConnections(from: snapshot, nodes: self.nodes)
    }

    public func activateProfile(_ profileID: ProfileID) async {
        try? await engine.send(.activateProfile(profileID))
        await refresh()
    }

    public func saveCurrentAsProfile(name: String) async {
        try? await engine.send(.saveCurrentAsProfile(name: name))
        await refresh()
    }

    public func deleteProfile(_ profileID: ProfileID) async {
        try? await engine.send(.deleteProfile(profileID))
        await refresh()
    }

    // ── Node Layout Manipulation (Isolated from Audio Engine) ──

    public func updateNodePosition(nodeID: NodeID, position: GraphPoint) {
        layout.positions[nodeID] = position
        if let idx = nodes.firstIndex(where: { $0.id == nodeID }) {
            nodes[idx].position = position
        }
    }

    // ── Port Drag & Interactive Connection Authoring ──

    public func startPortDrag(from port: GraphPortModel, at startPoint: GraphPoint) {
        connectionDrag = ConnectionDragState(
            sourcePort: port,
            sourcePosition: startPoint,
            currentPosition: startPoint,
            candidatePort: nil,
            validationStatus: .invalid(reason: "Drag to target port")
        )
        validationError = nil
    }

    public func updatePortDrag(currentPoint: GraphPoint) {
        guard var drag = connectionDrag else { return }
        drag.currentPosition = currentPoint

        // Search for nearest complementary candidate port within snap radius (30pt)
        let snapRadius: Double = 40.0
        var candidate: GraphPortModel? = nil

        for node in nodes {
            let ports = drag.sourcePort.portType == .output ? node.inputPorts : node.outputPorts
            for port in ports {
                let portPos = portPosition(for: port, on: node)
                let dist = hypot(currentPoint.x - portPos.x, currentPoint.y - portPos.y)
                if dist < snapRadius {
                    candidate = port
                    break
                }
            }
            if candidate != nil { break }
        }

        drag.candidatePort = candidate

        if let cand = candidate {
            drag.validationStatus = validateConnection(from: drag.sourcePort, to: cand)
        } else {
            drag.validationStatus = .invalid(reason: "Drag to target port")
        }

        self.connectionDrag = drag
    }

    public func endPortDrag() async {
        guard let drag = connectionDrag else { return }
        defer { connectionDrag = nil }

        guard let candidate = drag.candidatePort else { return }

        let validation = validateConnection(from: drag.sourcePort, to: candidate)
        guard validation.isValid else {
            validationError = validation.reason
            return
        }

        // Determine source and destination nodes
        let (sourceNodeID, destNodeID) = drag.sourcePort.portType == .output
            ? (drag.sourcePort.nodeID, candidate.nodeID)
            : (candidate.nodeID, drag.sourcePort.nodeID)

        guard let srcNode = nodes.first(where: { $0.id == sourceNodeID }),
              let dstNode = nodes.first(where: { $0.id == destNodeID }),
              let srcID = srcNode.sourceID,
              let dstID = dstNode.destinationID else {
            validationError = "Invalid endpoint IDs"
            return
        }

        await createRoute(sourceID: srcID, destinationID: dstID)
    }

    public func validateConnection(from srcPort: GraphPortModel, to dstPort: GraphPortModel) -> ConnectionValidationStatus {
        // Must be complementary (Output -> Input or Input -> Output)
        if srcPort.portType == dstPort.portType {
            return .invalid(reason: "Cannot connect \(srcPort.portType.rawValue) to \(dstPort.portType.rawValue)")
        }

        // Must not be on the same node (self-loop prevention)
        if srcPort.nodeID == dstPort.nodeID {
            return .invalid(reason: "Cannot connect a node to itself")
        }

        let sourceNodeID = srcPort.portType == .output ? srcPort.nodeID : dstPort.nodeID
        let destNodeID = srcPort.portType == .output ? dstPort.nodeID : srcPort.nodeID

        guard let srcNode = nodes.first(where: { $0.id == sourceNodeID }),
              let dstNode = nodes.first(where: { $0.id == destNodeID }),
              let srcID = srcNode.sourceID,
              let dstID = dstNode.destinationID else {
            return .invalid(reason: "Missing endpoint mappings")
        }

        // Check if route already exists
        let exists = connections.contains(where: { $0.sourceID == srcID && $0.destinationID == dstID })
        if exists {
            return .invalid(reason: "Route already exists")
        }

        return .valid
    }

    // ── Command Dispatchers ──

    public func createRoute(sourceID: SourceID, destinationID: DestinationID) async {
        let cmd = AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: sourceID,
            destinationID: destinationID
        ))
        do {
            try await engine.send(cmd)
            await refresh()
        } catch {
            validationError = "Route rejected: \(error)"
        }
    }

    public func deleteRoute(routeID: RouteID) async {
        let cmd = AudioRouterCommand.deleteRoute(DeleteRouteCommand(routeID: routeID))
        do {
            try await engine.send(cmd)
            if selection.selectedRouteID == routeID {
                selection.selectedRouteID = nil
            }
            await refresh()
        } catch {
            validationError = "Delete failed: \(error)"
        }
    }

    public func setGain(routeID: RouteID, gain: Float) async {
        let cmd = AudioRouterCommand.setRouteGain(routeID: routeID, gain: gain)
        do {
            try await engine.send(cmd)
        } catch {
            print("Failed to set gain: \(error)")
        }
    }

    public func setMute(routeID: RouteID, isMuted: Bool) async {
        let cmd = AudioRouterCommand.setRouteMuted(routeID: routeID, isMuted: isMuted)
        do {
            try await engine.send(cmd)
        } catch {
            print("Failed to set mute: \(error)")
        }
    }

    public func setBalance(routeID: RouteID, balance: Float) async {
        let cmd = AudioRouterCommand.setRouteBalance(routeID: routeID, balance: balance)
        do {
            try await engine.send(cmd)
        } catch {
            print("Failed to set balance: \(error)")
        }
    }

    public func setEnabled(routeID: RouteID, isEnabled: Bool) async {
        let cmd = AudioRouterCommand.setRouteEnabled(routeID: routeID, enabled: isEnabled)
        do {
            try await engine.send(cmd)
            await refresh()
        } catch {
            print("Failed to set enabled: \(error)")
        }
    }

    // ── Geometry Helpers ──

    public func portPosition(for port: GraphPortModel, on node: GraphNodeModel) -> GraphPoint {
        let cardWidth = 220.0
        let portY = node.position.y + 60.0 // vertically centered below header

        if port.portType == .output {
            return GraphPoint(x: node.position.x + cardWidth, y: portY)
        } else {
            return GraphPoint(x: node.position.x, y: portY)
        }
    }

    // ── Stream Subscriptions ──

    private func subscribeToEvents() {
        eventSubscriptionTask?.cancel()
        let stream = engine.events()
        eventSubscriptionTask = Task { [weak self] in
            guard let self else { return }
            for await _ in stream {
                await self.refresh()
            }
        }
    }
}
