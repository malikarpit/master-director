import SwiftUI
import AudioRouterCore

/// Top-level visual routing graph view combining canvas, toolbar, minimap, and inspector.
public struct GraphView: View {
    @ObservedObject public var viewModel: GraphViewModel

    public init(viewModel: GraphViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                // Top Control Bar
                GraphToolbar(
                    viewModel: viewModel,
                    onFitGraph: {
                        fitAllNodes(in: geometry.size)
                    }
                )

                // Main Workspace: Canvas + Overlays + Inspector
                HStack(spacing: 0) {
                    ZStack(alignment: .bottomTrailing) {
                        // Interactive Canvas
                        GraphCanvas(viewModel: viewModel)

                        // Radar MiniMap Overlay
                        GraphMiniMap(
                            nodes: viewModel.nodes,
                            viewport: viewModel.viewport,
                            canvasSize: geometry.size
                        )
                        .padding(16)

                        // Floating Validation Feedback Toast
                        if let errorMsg = viewModel.validationError {
                            VStack {
                                GraphValidationBanner(message: errorMsg) {
                                    viewModel.validationError = nil
                                }
                                .padding(.top, 16)
                                Spacer()
                            }
                            .frame(maxWidth: .infinity)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .clipped()

                    // Right Inspector Panel
                    GraphInspector(viewModel: viewModel)
                }
            }
            .background(AppColorTokens.backgroundDark)
            .onAppear {
                Task {
                    await viewModel.start()
                }
            }
            .onDisappear {
                viewModel.stop()
            }
        }
    }

    private func fitAllNodes(in size: CGSize) {
        guard !viewModel.nodes.isEmpty else { return }

        let minX = viewModel.nodes.map { $0.position.x }.min() ?? 0
        let maxX = viewModel.nodes.map { $0.position.x + 220 }.max() ?? 800
        let minY = viewModel.nodes.map { $0.position.y }.min() ?? 0
        let maxY = viewModel.nodes.map { $0.position.y + 100 }.max() ?? 600

        let boundingBox = CGRect(
            x: minX,
            y: minY,
            width: max(maxX - minX, 100),
            height: max(maxY - minY, 100)
        )

        viewModel.viewport.fit(boundingBox: boundingBox, in: size, padding: 60.0)
    }
}
