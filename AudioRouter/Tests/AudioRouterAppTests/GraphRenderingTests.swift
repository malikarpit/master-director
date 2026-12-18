import Testing
import Foundation
import CoreGraphics
import AudioRouterCore
@testable import AudioRouterUI

@Suite("M13 Graph Rendering & Viewport Tests")
struct GraphRenderingTests {

    @Test("Gate 6: Viewport Pan and Zoom Transformation Math")
    func testViewportTransformationMath() {
        var viewport = GraphViewportState(offset: CGSize(width: 100, height: 50), scale: 2.0)

        let graphPoint = GraphPoint(x: 200, y: 150)
        let screenPoint = viewport.toScreen(graphPoint: graphPoint)

        // Screen = (200 * 2.0 + 100, 150 * 2.0 + 50) = (500, 350)
        #expect(screenPoint.x == 500)
        #expect(screenPoint.y == 350)

        // Round trip back to graph space
        let reconstructed = viewport.toGraph(screenPoint: screenPoint)
        #expect(abs(reconstructed.x - graphPoint.x) < 0.001)
        #expect(abs(reconstructed.y - graphPoint.y) < 0.001)

        // Zoom stepping
        viewport.zoomIn()
        #expect(viewport.scale == 2.25)
        viewport.zoomOut()
        #expect(viewport.scale == 2.0)
        viewport.resetZoom()
        #expect(viewport.scale == 1.0)
    }

    @Test("Gate 6b: Auto-Fit Bounding Box Math")
    func testAutoFitBoundingBoxMath() {
        var viewport = GraphViewportState()
        let boundingBox = CGRect(x: 100, y: 100, width: 800, height: 400)
        let viewportSize = CGSize(width: 1000, height: 600)

        viewport.fit(boundingBox: boundingBox, in: viewportSize, padding: 50.0)

        // graphWidth = 800 + 100 = 900. graphHeight = 400 + 100 = 500.
        // scaleX = 1000 / 900 = 1.111, scaleY = 600 / 500 = 1.200
        // optimalScale = min(1.111, 1.200) = 1.111 (clamped to <= 1.25)
        #expect(viewport.scale > 1.0 && viewport.scale <= 1.20)

        // Ensure center of bounding box projects near center of viewport
        let centerGraph = GraphPoint(x: Double(boundingBox.midX), y: Double(boundingBox.midY))
        let centerScreen = viewport.toScreen(graphPoint: centerGraph)

        #expect(abs(Double(centerScreen.x) - Double(viewportSize.width) / 2.0) < 1.0)
        #expect(abs(Double(centerScreen.y) - Double(viewportSize.height) / 2.0) < 1.0)
    }

    @Test("Gate 7: Connection Bézier Geometry and Hit-Testing Math")
    func testConnectionBézierAndHitTestingMath() {
        let p0 = CGPoint(x: 100, y: 100)
        let p1 = CGPoint(x: 400, y: 300)

        let path = GraphConnectionPath.path(from: p0, to: p1)
        #expect(!path.isEmpty)

        // Distance at endpoints must be ~0
        let distAtStart = GraphConnectionPath.distance(from: p0, to: p0, and: p1)
        let distAtEnd = GraphConnectionPath.distance(from: p1, to: p0, and: p1)
        #expect(distAtStart < 1.0)
        #expect(distAtEnd < 1.0)

        // Point far away must have large distance
        let distFar = GraphConnectionPath.distance(from: CGPoint(x: 800, y: 800), to: p0, and: p1)
        #expect(distFar > 200.0)

        // Arrowhead path must be closed and non-empty
        let arrow = GraphConnectionPath.arrowhead(at: p1)
        #expect(!arrow.isEmpty)
    }
}
