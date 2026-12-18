import SwiftUI
import AudioRouterCore

/// Master node view container dispatching to specialized card views and managing canvas dragging.
public struct GraphNodeView: View {
    public let node: GraphNodeModel
    public let isSelected: Bool
    public let isDragging: Bool
    public let isValidCandidate: Bool
    public let onSelect: () -> Void
    public let onPositionChanged: (GraphPoint) -> Void
    public let onPortDragStart: ((CGPoint) -> Void)?
    public let onPortDragChanged: ((CGPoint) -> Void)?
    public let onPortDragEnded: (() -> Void)?

    @State private var dragOffset: CGSize = .zero

    public init(
        node: GraphNodeModel,
        isSelected: Bool = false,
        isDragging: Bool = false,
        isValidCandidate: Bool = false,
        onSelect: @escaping () -> Void,
        onPositionChanged: @escaping (GraphPoint) -> Void,
        onPortDragStart: ((CGPoint) -> Void)? = nil,
        onPortDragChanged: ((CGPoint) -> Void)? = nil,
        onPortDragEnded: (() -> Void)? = nil
    ) {
        self.node = node
        self.isSelected = isSelected
        self.isDragging = isDragging
        self.isValidCandidate = isValidCandidate
        self.onSelect = onSelect
        self.onPositionChanged = onPositionChanged
        self.onPortDragStart = onPortDragStart
        self.onPortDragChanged = onPortDragChanged
        self.onPortDragEnded = onPortDragEnded
    }

    public var body: some View {
        Group {
            switch node.kind {
            case .source:
                SourceNodeView(
                    node: node,
                    isSelected: isSelected,
                    onPortDragStart: onPortDragStart,
                    onPortDragChanged: onPortDragChanged,
                    onPortDragEnded: onPortDragEnded
                )
            case .destination:
                DestinationNodeView(
                    node: node,
                    isSelected: isSelected,
                    isValidTarget: isValidCandidate
                )
            case .bus:
                SourceNodeView(
                    node: node,
                    isSelected: isSelected
                )
            }
        }
        .offset(dragOffset)
        .onTapGesture {
            onSelect()
        }
        .simultaneousGesture(
            DragGesture(coordinateSpace: .local)
                .onChanged { value in
                    dragOffset = value.translation
                }
                .onEnded { value in
                    let newPoint = GraphPoint(
                        x: node.position.x + Double(value.translation.width),
                        y: node.position.y + Double(value.translation.height)
                    )
                    dragOffset = .zero
                    onPositionChanged(newPoint)
                }
        )
    }
}
