import Foundation
import CoreGraphics

// MARK: - VisualSourceKind

/// The kind of visual capture source.
public enum VisualSourceKind: Codable, Sendable, Hashable {
    /// An entire display (monitor).
    case display(displayID: UInt32)

    /// A single window.
    case window(windowID: UInt32)

    /// All windows belonging to a specific application.
    case application(pid: Int32, bundleID: String)

    /// A physical camera device.
    case camera(deviceUID: String)
}

// MARK: - VisualSource

/// Describes a capturable visual source on the system.
public struct VisualSource: Sendable, Hashable, Identifiable {
    public let id: VisualSourceID
    public let kind: VisualSourceKind
    public let name: String
    public let bundleIdentifier: String?
    public let frame: CGRect
    public let isOnScreen: Bool
    public let isActive: Bool

    public init(
        id: VisualSourceID,
        kind: VisualSourceKind,
        name: String,
        bundleIdentifier: String? = nil,
        frame: CGRect = .zero,
        isOnScreen: Bool = true,
        isActive: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.frame = frame
        self.isOnScreen = isOnScreen
        self.isActive = isActive
    }
}
