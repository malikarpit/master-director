import SwiftUI
import CoreGraphics

/// Mathematical geometry generator for horizontal Cubic Bézier patch cables and directional arrowheads.
public struct GraphConnectionPath {

    /// Constructs a smooth horizontal Cubic Bézier path between start and end anchor points.
    public static func path(from start: CGPoint, to end: CGPoint) -> Path {
        let dx = abs(end.x - start.x)
        let curvature = max(dx * 0.5, 50.0)
        let control1 = CGPoint(x: start.x + curvature, y: start.y)
        let control2 = CGPoint(x: end.x - curvature, y: end.y)

        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)
        return path
    }

    /// Constructs an arrowhead marker at the target destination point indicating signal flow direction.
    public static func arrowhead(at tip: CGPoint, length: Double = 9.0, width: Double = 6.0) -> Path {
        var path = Path()
        let top = CGPoint(x: tip.x - length, y: tip.y - width)
        let bottom = CGPoint(x: tip.x - length, y: tip.y + width)

        path.move(to: tip)
        path.addLine(to: top)
        path.addLine(to: bottom)
        path.closeSubpath()
        return path
    }

    /// Computes minimum distance from a query point to a sample of points along the Bézier curve.
    public static func distance(from point: CGPoint, to start: CGPoint, and end: CGPoint) -> Double {
        let dx = abs(end.x - start.x)
        let curvature = max(dx * 0.5, 50.0)
        let p0 = start
        let p1 = CGPoint(x: start.x + curvature, y: start.y)
        let p2 = CGPoint(x: end.x - curvature, y: end.y)
        let p3 = end

        var minDistance: Double = .infinity
        let samples = 20

        for i in 0...samples {
            let t = Double(i) / Double(samples)
            let oneMinusT = 1.0 - t
            let b0 = oneMinusT * oneMinusT * oneMinusT
            let b1 = 3.0 * oneMinusT * oneMinusT * t
            let b2 = 3.0 * oneMinusT * t * t
            let b3 = t * t * t

            let bx = b0 * Double(p0.x) + b1 * Double(p1.x) + b2 * Double(p2.x) + b3 * Double(p3.x)
            let by = b0 * Double(p0.y) + b1 * Double(p1.y) + b2 * Double(p2.y) + b3 * Double(p3.y)

            let dist = hypot(Double(point.x) - bx, Double(point.y) - by)
            if dist < minDistance {
                minDistance = dist
            }
        }

        return minDistance
    }
}
