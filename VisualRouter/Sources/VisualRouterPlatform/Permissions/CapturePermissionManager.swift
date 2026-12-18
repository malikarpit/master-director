import Foundation
import CoreGraphics
import ScreenCaptureKit
import OSLog
import VisualRouterCore

private let logger = Logger(subsystem: "com.visualrouter.platform", category: "Permissions")

// MARK: - CapturePermissionState

/// The current state of screen recording permission.
public enum CapturePermissionState: String, Sendable {
    case granted = "granted"
    case denied = "denied"
    case unknown = "unknown"
}

// MARK: - CapturePermissionManager

/// Manages Screen Recording permission for ScreenCaptureKit and CoreGraphics capture.
public final class CapturePermissionManager: Sendable {

    public init() {}

    // MARK: - Permission Check

    /// Checks the current screen recording permission status.
    ///
    /// Uses `CGPreflightScreenCaptureAccess()` which does NOT trigger a permission dialog.
    public func checkPermission() -> CapturePermissionState {
        if CGPreflightScreenCaptureAccess() {
            logger.info("Screen recording permission: granted")
            return .granted
        } else {
            logger.info("Screen recording permission: denied or unknown")
            return .denied
        }
    }

    /// Requests screen recording permission, potentially showing the system dialog.
    ///
    /// Uses `CGRequestScreenCaptureAccess()` which will trigger the permission dialog
    /// on first call. Returns the result.
    public func requestPermission() -> CapturePermissionState {
        let granted = CGRequestScreenCaptureAccess()
        if granted {
            logger.info("Screen recording permission granted after request")
            return .granted
        } else {
            logger.warning("Screen recording permission denied after request")
            return .denied
        }
    }

    /// Attempts to verify permission by actually querying ScreenCaptureKit.
    ///
    /// This is the most reliable check — if SCShareableContent succeeds,
    /// we definitely have permission.
    public func verifyPermissionAsync() async -> CapturePermissionState {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            logger.info("Screen recording permission verified via SCShareableContent")
            return .granted
        } catch {
            logger.warning("Screen recording permission verification failed: \(error.localizedDescription)")
            return .denied
        }
    }

    /// Opens System Settings to the Screen Recording privacy pane.
    @MainActor
    public func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
            logger.info("Opened Screen Recording privacy settings")
        }
    }
}
