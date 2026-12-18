import SwiftUI
import AudioRouterCore

/// Interactive connection port circle anchor on a node.
public struct NodePortView: View {
    public let port: GraphPortModel
    public let isHighlighted: Bool
    public let isValidCandidate: Bool
    public let onDragStart: ((CGPoint) -> Void)?
    public let onDragChanged: ((CGPoint) -> Void)?
    public let onDragEnded: (() -> Void)?

    public init(
        port: GraphPortModel,
        isHighlighted: Bool = false,
        isValidCandidate: Bool = false,
        onDragStart: ((CGPoint) -> Void)? = nil,
        onDragChanged: ((CGPoint) -> Void)? = nil,
        onDragEnded: (() -> Void)? = nil
    ) {
        self.port = port
        self.isHighlighted = isHighlighted
        self.isValidCandidate = isValidCandidate
        self.onDragStart = onDragStart
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    public var body: some View {
        HStack(spacing: 6) {
            if port.portType == .input {
                portCircle
                Text(port.label)
                    .font(AppTypography.caption)
                    .foregroundColor(AppColorTokens.textSecondary)
            } else {
                Text(port.label)
                    .font(AppTypography.caption)
                    .foregroundColor(AppColorTokens.textSecondary)
                portCircle
            }
        }
    }

    private var portCircle: some View {
        Circle()
            .fill(circleFillColor)
            .frame(width: 12, height: 12)
            .overlay(
                Circle()
                    .stroke(circleStrokeColor, lineWidth: 2)
            )
            .shadow(
                color: isHighlighted ? AppColorTokens.accentCyanGlow : Color.clear,
                radius: 4
            )
            .gesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { value in
                        if onDragStart != nil {
                            onDragStart?(value.startLocation)
                        }
                        onDragChanged?(value.location)
                    }
                    .onEnded { _ in
                        onDragEnded?()
                    }
            )
    }

    private var circleFillColor: Color {
        if isValidCandidate {
            return AppColorTokens.meterGreen
        }
        if isHighlighted {
            return AppColorTokens.accentCyan
        }
        return AppColorTokens.cardBorder
    }

    private var circleStrokeColor: Color {
        if isValidCandidate {
            return AppColorTokens.statusAvailable
        }
        if isHighlighted {
            return AppColorTokens.accentCyan
        }
        return AppColorTokens.textMuted
    }
}
