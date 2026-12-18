import SwiftUI
import AudioRouterCore

/// Infinite 2D virtual canvas orchestrating grid background, node views, cables, and pan/zoom gestures.
public struct GraphCanvas: View {
    @ObservedObject public var viewModel: GraphViewModel

    public init(viewModel: GraphViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                // 1. Studio Dot Matrix Grid
                GraphGrid(viewport: viewModel.viewport)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        viewModel.selection.clear()
                    }
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                viewModel.viewport.offset = CGSize(
                                    width: viewModel.viewport.offset.width + value.translation.width,
                                    height: viewModel.viewport.offset.height + value.translation.height
                                )
                            }
                    )

                // 2. Render Active Routing Cables
                ForEach(viewModel.connections) { conn in
                    if let srcNode = viewModel.nodes.first(where: { $0.id == conn.sourceNodeID }),
                       let dstNode = viewModel.nodes.first(where: { $0.id == conn.destinationNodeID }),
                       let srcPort = srcNode.outputPorts.first,
                       let dstPort = dstNode.inputPorts.first {

                        let startGraph = viewModel.portPosition(for: srcPort, on: srcNode)
                        let endGraph = viewModel.portPosition(for: dstPort, on: dstNode)

                        let startScreen = viewModel.viewport.toScreen(graphPoint: startGraph)
                        let endScreen = viewModel.viewport.toScreen(graphPoint: endGraph)

                        RouteConnectionView(
                            connection: conn,
                            startPoint: startScreen,
                            endPoint: endScreen,
                            isSelected: viewModel.selection.isSelected(routeID: conn.id),
                            onSelect: {
                                viewModel.selection.select(routeID: conn.id)
                            }
                        )
                    }
                }

                // 3. Render Interactive Connection Preview Wire
                if let drag = viewModel.connectionDrag {
                    let startScreen = viewModel.viewport.toScreen(graphPoint: drag.sourcePosition)
                    let currentScreen = viewModel.viewport.toScreen(graphPoint: drag.currentPosition)

                    ConnectionPreview(
                        startPoint: startScreen,
                        currentPoint: currentScreen,
                        validationStatus: drag.validationStatus
                    )
                }

                // 4. Render Node Cards
                ForEach(viewModel.nodes) { node in
                    let screenPos = viewModel.viewport.toScreen(graphPoint: node.position)

                    GraphNodeView(
                        node: node,
                        isSelected: viewModel.selection.isSelected(nodeID: node.id),
                        isValidCandidate: viewModel.connectionDrag?.candidatePort?.nodeID == node.id,
                        onSelect: {
                            viewModel.selection.select(nodeID: node.id)
                        },
                        onPositionChanged: { newPos in
                            viewModel.updateNodePosition(nodeID: node.id, position: newPos)
                        },
                        onPortDragStart: { screenStart in
                            if let outPort = node.outputPorts.first {
                                let graphStart = viewModel.viewport.toGraph(screenPoint: screenStart)
                                viewModel.startPortDrag(from: outPort, at: graphStart)
                            }
                        },
                        onPortDragChanged: { screenCurrent in
                            let graphCurrent = viewModel.viewport.toGraph(screenPoint: screenCurrent)
                            viewModel.updatePortDrag(currentPoint: graphCurrent)
                        },
                        onPortDragEnded: {
                            Task {
                                await viewModel.endPortDrag()
                            }
                        }
                    )
                    .position(
                        x: screenPos.x + 110, // center offset (half of 220 width)
                        y: screenPos.y + 50   // center offset (half of 100 height)
                    )
                }
            }
        }
    }
}
