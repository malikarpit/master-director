import SwiftUI

/// Hardware-accelerated studio dot matrix canvas grid responsive to viewport zoom.
public struct GraphGrid: View {
    public let viewport: GraphViewportState
    public let spacing: Double

    public init(viewport: GraphViewportState, spacing: Double = 24.0) {
        self.viewport = viewport
        self.spacing = spacing
    }

    public var body: some View {
        Canvas { context, size in
            let effectiveSpacing = spacing * viewport.scale
            guard effectiveSpacing >= 8.0 else { return }

            let offsetX = viewport.offset.width.truncatingRemainder(dividingBy: effectiveSpacing)
            let offsetY = viewport.offset.height.truncatingRemainder(dividingBy: effectiveSpacing)

            let dotRadius: Double = max(1.0, 1.2 * viewport.scale)
            let opacity = min(max((viewport.scale - 0.25) / 0.5, 0.2), 0.7)

            var x = offsetX < 0 ? offsetX + effectiveSpacing : offsetX
            while x < size.width {
                var y = offsetY < 0 ? offsetY + effectiveSpacing : offsetY
                while y < size.height {
                    let rect = CGRect(
                        x: x - dotRadius,
                        y: y - dotRadius,
                        width: dotRadius * 2,
                        height: dotRadius * 2
                    )
                    context.fill(
                        Path(ellipseIn: rect),
                        with: .color(AppColorTokens.textMuted.opacity(opacity * 0.4))
                    )
                    y += effectiveSpacing
                }
                x += effectiveSpacing
            }
        }
        .background(AppColorTokens.backgroundDark)
    }
}
