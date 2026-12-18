import SwiftUI
import AudioRouterCore

/// Slide-out right-side inspector container hosting either RouteInspector or NodeInspector.
public struct GraphInspector: View {
    @ObservedObject public var viewModel: GraphViewModel

    public init(viewModel: GraphViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        Group {
            if let selectedRouteID = viewModel.selection.selectedRouteID,
               let conn = viewModel.connections.first(where: { $0.id == selectedRouteID }) {
                let srcNode = viewModel.nodes.first(where: { $0.id == conn.sourceNodeID })
                let dstNode = viewModel.nodes.first(where: { $0.id == conn.destinationNodeID })

                RouteInspector(
                    connection: conn,
                    sourceTitle: srcNode?.title ?? "Source",
                    destinationTitle: dstNode?.title ?? "Destination",
                    onGainChanged: { gain in
                        Task { await viewModel.setGain(routeID: conn.id, gain: gain) }
                    },
                    onMuteChanged: { isMuted in
                        Task { await viewModel.setMute(routeID: conn.id, isMuted: isMuted) }
                    },
                    onBalanceChanged: { balance in
                        Task { await viewModel.setBalance(routeID: conn.id, balance: balance) }
                    },
                    onDelete: {
                        Task { await viewModel.deleteRoute(routeID: conn.id) }
                    }
                )
                .transition(.move(edge: .trailing))
            } else if let selectedNodeID = viewModel.selection.selectedNodes.first,
                      let node = viewModel.nodes.first(where: { $0.id == selectedNodeID }) {
                let count = viewModel.connections.filter {
                    $0.sourceNodeID == node.id || $0.destinationNodeID == node.id
                }.count

                NodeInspector(
                    node: node,
                    connectedRoutesCount: count,
                    onClose: {
                        viewModel.selection.clear()
                    }
                )
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.selection.selectedRouteID)
        .animation(.easeInOut(duration: 0.2), value: viewModel.selection.selectedNodes)
    }
}
