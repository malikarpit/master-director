import Foundation
import SwiftUI
import AppKit
import CoreGraphics
import AudioRouterCore

/// Coordinator managing first-launch onboarding, permission state checks, and setup guidance.
@MainActor
public final class OnboardingState: ObservableObject {
    public static let shared = OnboardingState()

    private let userDefaultsKey = "com.audiorouter.hasCompletedOnboarding"
    private nonisolated(unsafe) var activeObserver: (any NSObjectProtocol)?

    @Published public var hasCompletedOnboarding: Bool
    @Published public var permissionStatus: PermissionAuthorizationStatus
    @Published public var isSafariConnected: Bool
    @Published public var showOnboardingSheet: Bool

    public init() {
        let completed = UserDefaults.standard.bool(forKey: userDefaultsKey)
        self.hasCompletedOnboarding = completed
        var isAuthorized = CGPreflightScreenCaptureAccess()
        if !isAuthorized && !completed {
            _ = CGRequestScreenCaptureAccess()
            isAuthorized = CGPreflightScreenCaptureAccess()
        }
        self.permissionStatus = isAuthorized ? .authorized : .notRequested
        self.isSafariConnected = false
        self.showOnboardingSheet = !completed

        self.setupActiveObserver()
    }

    /// Explicit initializer for testing with injected states.
    public init(
        hasCompletedOnboarding: Bool,
        permissionStatus: PermissionAuthorizationStatus = .notRequested,
        isSafariConnected: Bool = false
    ) {
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.permissionStatus = permissionStatus
        self.isSafariConnected = isSafariConnected
        self.showOnboardingSheet = !hasCompletedOnboarding
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    private func setupActiveObserver() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissionStatus()
            }
        }
    }

    /// Polls or refreshes the live permission status from CoreGraphics.
    public func refreshPermissionStatus() {
        if CGPreflightScreenCaptureAccess() {
            self.permissionStatus = .authorized
            self.showOnboardingSheet = false
        }
    }

    /// Updates permission status and updates sheet visibility if necessary.
    public func updatePermissionStatus(_ status: PermissionAuthorizationStatus) {
        self.permissionStatus = status
    }

    /// Updates Safari extension connection status.
    public func updateSafariConnectionStatus(_ isConnected: Bool) {
        self.isSafariConnected = isConnected
    }

    /// Marks the first-launch onboarding as completed.
    public func completeOnboarding() {
        self.hasCompletedOnboarding = true
        self.showOnboardingSheet = false
        UserDefaults.standard.set(true, forKey: userDefaultsKey)
    }

    /// Re-opens the onboarding / setup guide.
    public func presentOnboarding() {
        self.showOnboardingSheet = true
    }

    /// Requests system audio/screen capture authorization from macOS (registering the app in TCC)
    /// and opens macOS System Settings directly to Privacy & Security -> Screen & System Audio Recording.
    public func openSystemSettings() {
        // 1. Explicitly request screen capture access from macOS CoreGraphics.
        // This causes macOS to register AudioRouter with TCC, display the system authorization dialog,
        // and add AudioRouter to the "Screen & System Audio Recording" list in System Settings.
        let granted = CGRequestScreenCaptureAccess()
        if granted {
            self.permissionStatus = .authorized
            self.showOnboardingSheet = false
        }

        // 2. Open System Settings directly into Privacy & Security -> Screen Recording
        if let directURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(directURL)
        } else if let modernURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(modernURL)
        }

        // 3. AppleScript reveal command to ensure direct subpane selection
        let script = """
        tell application "System Settings"
            activate
            reveal anchor "Privacy_ScreenCapture" of pane id "com.apple.settings.PrivacySecurity.extension"
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
        }
    }

    /// Guides the user to Safari Extensions preferences.
    public func openSafariExtensions() {
        let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: safariURL, configuration: config) { _, _ in
            // Safari launched or brought to foreground
        }
    }
}
