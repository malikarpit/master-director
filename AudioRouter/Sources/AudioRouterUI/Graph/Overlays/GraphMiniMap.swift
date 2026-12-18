import SwiftUI

/// Bottom-right radar overview displaying all node positions and the visible viewport frame.
public struct GraphMiniMap: View {
    public let nodes: [GraphNodeModel]
    public let viewport: GraphViewportState
    public let canvasSize: CGSize

    public init(nodes: [GraphNodeModel], viewport: GraphViewportState, canvasSize: CGSize) {
        self.nodes = nodes
        self.viewport = viewport
        self.canvasSize = canvasSize
    }

    public var body: some View {
        Canvas { context, size in
            guard !nodes.isEmpty else { return }

            // 1. Calculate bounding box of all nodes in virtual graph coordinates
            let minX = nodes.map { $0.position.x }.min() ?? 0
            let maxX = nodes.map { $0.position.x + 220 }.max() ?? 1000
            let minY = nodes.map { $0.position.y }.min() ?? 0
            let maxY = nodes.map { $0.position.y + 100 }.max() ?? 600

            let graphW = max(maxX - minX + 200, 500)
            let graphH = max(maxY - minY + 200, 300)

            let scaleX = size.width / graphW
            let scaleY = size.height / graphH
            let miniScale = min(scaleX, scaleY)

            // 2. Draw Mini Nodes
            for node in nodes {
                let nx = (node.position.x - minX + 100) * miniScale
                let ny = (node.position.y - minY + 100) * miniScale
                let nw = 220.0 * miniScale
                let nh = 80.0 * miniScale

                let nodeRect = CGRect(x: nx, y: ny, width: nw, height: nh)
                let color = node.isAvailable ? AppColorTokens.accentCyan : AppColorTokens.statusDegraded
                context.fill(Path(roundedRect: nodeRect, cornerRadius: 2), with: .color(color.opacity(0.7)))
            }

            // 3. Draw Viewport Indicator Box
            let vpTopLeft = viewport.toGraph(screenPoint: .zero)
            let vpBottomRight = viewport.toGraph(screenPoint: CGPoint(x: canvasSize.width, y: canvasSize.height))

            let vx = (vpTopLeft.x - minX + 100) * miniScale
            let vy = (vpTopLeft.y - minY + 100) * miniScale
            let vw = (vpBottomRight.x - vpTopLeft.x) * miniScale
            let vh = (vpBottomRight.y - vpTopLeft.y) * miniScale

            let vpRect = CGRect(x: vx, y: vy, width: vw, height: vh)
            context.stroke(
                Path(roundedRect: vpRect, cornerRadius: 2),
                with: .color(AppColorTokens.textPrimary.opacity(0.8)),
                lineWidth: 1.5
            )
        }
        .frame(width: 140, height: 90)
        .background(AppColorTokens.backgroundDark.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(AppColorTokens.cardBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.4), radius: 6, y: 2)
    }
}
