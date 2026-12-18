import Foundation

// MARK: - VisualRouterEvent

/// Asynchronous event notifications emitted by the VisualRouter engine.
public enum VisualRouterEvent: Sendable {
    // ── Route Lifecycle ──
    case routeCreated(routeID: VisualRouteID, sourceID: VisualSourceID)
    case routeStarted(routeID: VisualRouteID)
    case routeStopped(routeID: VisualRouteID)
    case routeDestroyed(routeID: VisualRouteID)
    case routeFailed(routeID: VisualRouteID, error: String)

    // ── Recording Lifecycle ──
    case recordingStarted(routeID: VisualRouteID, outputURL: URL)
    case recordingStopped(routeID: VisualRouteID, outputURL: URL, durationSeconds: Double)
    case recordingFailed(routeID: VisualRouteID, error: String)

    // ── Screenshot ──
    case screenshotCaptured(routeID: VisualRouteID, outputURL: URL)
    case screenshotFailed(routeID: VisualRouteID, error: String)

    // ── Display Lifecycle ──
    case displayConnected(displayID: DisplayOutputID, name: String, connectionType: DisplayConnectionType)
    case displayDisconnected(displayID: DisplayOutputID, name: String)
    case displayReconfigured(displayID: DisplayOutputID)

    // ── Pipeline ──
    case pipelineUpdated(routeID: VisualRouteID)
    case frameDropped(routeID: VisualRouteID, reason: String)
    case pipelineError(routeID: VisualRouteID, error: String)

    // ── Overlay ──
    case overlayShown(displayID: DisplayOutputID)
    case overlayCleared(displayID: DisplayOutputID)

    // ── Mirroring ──
    case mirroringStarted(routeID: VisualRouteID, displayID: DisplayOutputID)
    case mirroringStopped(routeID: VisualRouteID, displayID: DisplayOutputID)

    // ── Permissions ──
    case screenRecordingPermissionGranted
    case screenRecordingPermissionDenied
}
