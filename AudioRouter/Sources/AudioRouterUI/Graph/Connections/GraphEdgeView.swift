import SwiftUI

/// Visual rendering of an active audio cable connecting two node ports.
public struct GraphEdgeView: View {
    public let connection: GraphConnectionModel
    public let startPoint: CGPoint
    public let endPoint: CGPoint
    public let isSelected: Bool

    public init(
        connection: GraphConnectionModel,
        startPoint: CGPoint,
        endPoint: CGPoint,
        isSelected: Bool = false
    ) {
        self.connection = connection
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.isSelected = isSelected
    }

    public var body: some View {
        ZStack {
            // Cable Curve
            let curvePath = GraphConnectionPath.path(from: startPoint, to: endPoint)

            if connection.isDegraded {
                curvePath
                    .stroke(
                        AppColorTokens.statusDegraded,
                        style: StrokeStyle(lineWidth: strokeWidth, dash: [6, 4])
                    )
            } else if connection.isMuted {
                curvePath
                    .stroke(
                        AppColorTokens.muteInactive,
                        style: StrokeStyle(lineWidth: 2.0)
                    )
            } else {
                curvePath
                    .stroke(
                        strokeColor,
                        style: StrokeStyle(lineWidth: strokeWidth)
                    )
                    .shadow(
                        color: isSelected ? AppColorTokens.accentCyanGlow : Color.clear,
                        radius: 5
                    )
            }

            // Directional Arrowhead
            let arrowPath = GraphConnectionPath.arrowhead(at: endPoint)
            arrowPath
                .fill(arrowColor)
        }
    }

    private var strokeWidth: CGFloat {
        isSelected ? 3.5 : 2.5
    }

    private var strokeColor: Color {
        if isSelected {
            return AppColorTokens.accentCyan
        }
        return AppColorTokens.accentBlue.opacity(0.85)
    }

    private var arrowColor: Color {
        if connection.isDegraded {
            return AppColorTokens.statusDegraded
        }
        if connection.isMuted {
            return AppColorTokens.muteInactive
        }
        if isSelected {
            return AppColorTokens.accentCyan
        }
        return AppColorTokens.accentBlue
    }
}
