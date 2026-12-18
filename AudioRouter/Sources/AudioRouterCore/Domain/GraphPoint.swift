import Foundation

/// 2D Cartesian coordinate within virtual canvas or profile layout space.
public struct GraphPoint: Hashable, Sendable, Codable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = GraphPoint(x: 0, y: 0)
}
