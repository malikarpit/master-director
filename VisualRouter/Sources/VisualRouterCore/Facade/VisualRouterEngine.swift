import Foundation

// MARK: - VisualRouterSnapshot

/// Immutable snapshot of the current VisualRouter state.
public struct VisualRouterSnapshot: Sendable {
    /// All known capture sources.
    public let sources: [VisualSource]

    /// All connected display destinations.
    public let displays: [DisplayDestination]

    /// All active and idle routes.
    public let routes: [VisualRoute]

    /// Whether screen recording permission is granted.
    public let hasScreenRecordingPermission: Bool

    public init(
        sources: [VisualSource] = [],
        displays: [DisplayDestination] = [],
        routes: [VisualRoute] = [],
        hasScreenRecordingPermission: Bool = false
    ) {
        self.sources = sources
        self.displays = displays
        self.routes = routes
        self.hasScreenRecordingPermission = hasScreenRecordingPermission
    }
}

// MARK: - VisualEngineCapabilities

/// Static and dynamic capabilities of the visual engine.
public struct VisualEngineCapabilities: Sendable {
    /// Whether ScreenCaptureKit is available (macOS 12.3+).
    public let hasScreenCaptureKit: Bool

    /// Whether Metal GPU acceleration is available.
    public let hasMetalGPU: Bool

    /// Whether hardware video encoding is available.
    public let hasHardwareEncoder: Bool

    /// Maximum supported capture resolution.
    public let maxCaptureResolution: (width: Int, height: Int)

    /// Maximum supported frame rate.
    public let maxFrameRate: Double

    /// Number of connected displays.
    public let connectedDisplayCount: Int

    /// Supported video codecs.
    public let supportedCodecs: [VideoCodec]

    public init(
        hasScreenCaptureKit: Bool = true,
        hasMetalGPU: Bool = true,
        hasHardwareEncoder: Bool = true,
        maxCaptureResolution: (width: Int, height: Int) = (7680, 4320),
        maxFrameRate: Double = 120.0,
        connectedDisplayCount: Int = 1,
        supportedCodecs: [VideoCodec] = [.h264, .hevc, .proRes422, .proRes4444]
    ) {
        self.hasScreenCaptureKit = hasScreenCaptureKit
        self.hasMetalGPU = hasMetalGPU
        self.hasHardwareEncoder = hasHardwareEncoder
        self.maxCaptureResolution = maxCaptureResolution
        self.maxFrameRate = maxFrameRate
        self.connectedDisplayCount = connectedDisplayCount
        self.supportedCodecs = supportedCodecs
    }
}

// MARK: - VisualRouterEngine

/// The central public programming interface of VisualRouter.
///
/// Feature and UI modules interact exclusively through this facade protocol.
/// Callers need no knowledge of ScreenCaptureKit, CoreGraphics display services,
/// CoreImage filter chains, AVAssetWriter, or Metal rendering internals.
public protocol VisualRouterEngine: Sendable {
    /// Returns the current immutable domain snapshot.
    func snapshot() async -> VisualRouterSnapshot

    /// Submits a state-mutating command. Throws if validation fails.
    func send(_ command: VisualRouterCommand) async throws

    /// Asynchronous stream of domain state change notifications.
    func events() -> AsyncStream<VisualRouterEvent>

    /// Asynchronous stream of real-time frame metrics telemetry (on-demand).
    func metrics() -> AsyncStream<FrameMetrics>

    /// Queries the static and dynamic capabilities of the visual engine.
    func capabilities() async -> VisualEngineCapabilities
}
