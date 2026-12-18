import Foundation

// MARK: - OverlayConfiguration

/// Configuration for screen overlays (text, image, grid, guides).
public struct OverlayConfiguration: Codable, Sendable, Hashable {
    public var text: String?
    public var textSize: Float
    public var textColor: String
    public var imageData: Data?
    public var showGrid: Bool
    public var gridSpacing: Float
    public var showCrosshair: Bool
    public var opacity: Float

    public init(
        text: String? = nil,
        textSize: Float = 24.0,
        textColor: String = "#FFFFFF",
        imageData: Data? = nil,
        showGrid: Bool = false,
        gridSpacing: Float = 50.0,
        showCrosshair: Bool = false,
        opacity: Float = 1.0
    ) {
        self.text = text
        self.textSize = textSize
        self.textColor = textColor
        self.imageData = imageData
        self.showGrid = showGrid
        self.gridSpacing = gridSpacing
        self.showCrosshair = showCrosshair
        self.opacity = opacity
    }
}

// MARK: - VisualRouterCommand

/// State-mutating commands for the VisualRouter engine (mirrors AudioRouterCommand pattern).
public enum VisualRouterCommand: Sendable {
    /// Create a new visual route from source through pipeline to destinations.
    case createRoute(
        sourceID: VisualSourceID,
        pipeline: PipelineConfiguration,
        destinations: [DisplayOutputID]
    )

    /// Destroy an active route and release all resources.
    case destroyRoute(routeID: VisualRouteID)

    /// Start streaming on a created route.
    case startRoute(routeID: VisualRouteID)

    /// Stop streaming on an active route (keeps it in idle for restart).
    case stopRoute(routeID: VisualRouteID)

    /// Update the pipeline configuration on a running route (hot-swap, no restart).
    case updatePipeline(routeID: VisualRouteID, config: PipelineConfiguration)

    /// Begin recording processed frames to disk.
    case startRecording(routeID: VisualRouteID, config: RecordingConfiguration)

    /// Stop an active recording.
    case stopRecording(routeID: VisualRouteID)

    /// Capture a single screenshot from the pipeline.
    case takeScreenshot(routeID: VisualRouteID, outputURL: URL, format: ScreenshotFormat)

    /// Show an overlay on a specific display.
    case setOverlay(displayID: DisplayOutputID, config: OverlayConfiguration)

    /// Remove overlay from a display.
    case clearOverlay(displayID: DisplayOutputID)

    /// Mirror processed frames to an external display (HDMI, USB-C, AirPlay).
    case mirrorToDisplay(routeID: VisualRouteID, displayID: DisplayOutputID)

    /// Stop mirroring to a specific display.
    case stopMirror(routeID: VisualRouteID, displayID: DisplayOutputID)
}
