import SwiftUI

/// Dynamic preview wire rendered during port drag-and-drop authoring.
public struct ConnectionPreview: View {
    public let startPoint: CGPoint
    public let currentPoint: CGPoint
    public let validationStatus: ConnectionValidationStatus

    public init(
        startPoint: CGPoint,
        currentPoint: CGPoint,
        validationStatus: ConnectionValidationStatus
    ) {
        self.startPoint = startPoint
        self.currentPoint = currentPoint
        self.validationStatus = validationStatus
    }

    public var body: some View {
        ZStack {
            let path = GraphConnectionPath.path(from: startPoint, to: currentPoint)

            path
                .stroke(
                    previewColor,
                    style: StrokeStyle(lineWidth: 2.5, dash: [6, 4])
                )
                .shadow(color: previewColor.opacity(0.4), radius: 4)

            let arrow = GraphConnectionPath.arrowhead(at: currentPoint)
            arrow
                .fill(previewColor)
        }
    }

    private var previewColor: Color {
        switch validationStatus {
        case .valid:
            return AppColorTokens.statusAvailable
        case .invalid:
            return AppColorTokens.meterRed
        }
    }
}
