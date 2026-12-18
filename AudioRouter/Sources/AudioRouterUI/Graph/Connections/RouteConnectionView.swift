import SwiftUI

/// Interactive wrapper around `GraphEdgeView` providing hit-testing and tap-to-select support.
public struct RouteConnectionView: View {
    public let connection: GraphConnectionModel
    public let startPoint: CGPoint
    public let endPoint: CGPoint
    public let isSelected: Bool
    public let onSelect: () -> Void

    public init(
        connection: GraphConnectionModel,
        startPoint: CGPoint,
        endPoint: CGPoint,
        isSelected: Bool = false,
        onSelect: @escaping () -> Void
    ) {
        self.connection = connection
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.isSelected = isSelected
        self.onSelect = onSelect
    }

    public var body: some View {
        ZStack {
            // Invisible wider stroke for hit-testing
            let curvePath = GraphConnectionPath.path(from: startPoint, to: endPoint)
            curvePath
                .stroke(Color.white.opacity(0.001), lineWidth: 24)
                .contentShape(curvePath)
                .onTapGesture {
                    onSelect()
                }

            // Visible styled cable
            GraphEdgeView(
                connection: connection,
                startPoint: startPoint,
                endPoint: endPoint,
                isSelected: isSelected
            )
            .allowsHitTesting(false)
        }
    }
}
