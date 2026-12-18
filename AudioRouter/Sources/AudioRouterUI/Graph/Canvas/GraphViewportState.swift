import Foundation
import CoreGraphics
import AudioRouterCore

/// Viewport transformation state managing virtual canvas zoom and pan translation.
public struct GraphViewportState: Equatable, Sendable, Codable {
    public var offset: CGSize
    public var scale: Double

    public static let minScale: Double = 0.25
    public static let maxScale: Double = 2.50
    public static let defaultScale: Double = 1.0

    public init(offset: CGSize = .zero, scale: Double = 1.0) {
        self.offset = offset
        self.scale = min(max(scale, Self.minScale), Self.maxScale)
    }

    /// Transforms a point from Virtual Graph Space into Screen View Space.
    public func toScreen(graphPoint: GraphPoint) -> CGPoint {
        CGPoint(
            x: (graphPoint.x * scale) + Double(offset.width),
            y: (graphPoint.y * scale) + Double(offset.height)
        )
    }

    /// Transforms a point from Screen View Space into Virtual Graph Space.
    public func toGraph(screenPoint: CGPoint) -> GraphPoint {
        GraphPoint(
            x: (Double(screenPoint.x) - Double(offset.width)) / scale,
            y: (Double(screenPoint.y) - Double(offset.height)) / scale
        )
    }

    /// Zooms in by a discrete 25% step.
    public mutating func zoomIn() {
        scale = min(scale + 0.25, Self.maxScale)
    }

    /// Zooms out by a discrete 25% step.
    public mutating func zoomOut() {
        scale = max(scale - 0.25, Self.minScale)
    }

    /// Resets zoom to unity 100%.
    public mutating func resetZoom() {
        scale = Self.defaultScale
    }

    /// Calculates optimal scale and translation offset to frame a bounding box within the viewport.
    public mutating func fit(boundingBox: CGRect, in viewportSize: CGSize, padding: Double = 60.0) {
        guard boundingBox.width > 0, boundingBox.height > 0,
              viewportSize.width > 0, viewportSize.height > 0 else {
            return
        }

        let graphW = Double(boundingBox.width) + padding * 2.0
        let graphH = Double(boundingBox.height) + padding * 2.0

        let scaleX = Double(viewportSize.width) / graphW
        let scaleY = Double(viewportSize.height) / graphH
        let optimalScale = min(min(scaleX, scaleY), 1.25)
        let clampedScale = min(max(optimalScale, Self.minScale), Self.maxScale)

        let centerX = Double(boundingBox.midX)
        let centerY = Double(boundingBox.midY)

        let targetOffsetX = (Double(viewportSize.width) / 2.0) - (centerX * clampedScale)
        let targetOffsetY = (Double(viewportSize.height) / 2.0) - (centerY * clampedScale)

        self.scale = clampedScale
        self.offset = CGSize(width: targetOffsetX, height: targetOffsetY)
    }
}
