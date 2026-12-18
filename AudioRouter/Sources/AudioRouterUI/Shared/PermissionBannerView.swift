import SwiftUI
import AudioRouterCore

/// Polished permission banner replacing raw OSStatus error codes with human-readable guidance.
public struct PermissionBannerView: View {
    public let status: PermissionAuthorizationStatus
    public let onOpenSettings: () -> Void
    public let onDismiss: (() -> Void)?

    public init(
        status: PermissionAuthorizationStatus,
        onOpenSettings: @escaping () -> Void = { OnboardingState.shared.openSystemSettings() },
        onDismiss: (() -> Void)? = nil
    ) {
        self.status = status
        self.onOpenSettings = onOpenSettings
        self.onDismiss = onDismiss
    }

    public var body: some View {
        if status == .authorized {
            HStack(spacing: 6) {
                Circle()
                    .fill(AppColorTokens.accentGreen)
                    .frame(width: 8, height: 8)
                Text("Audio Capture Ready")
                    .font(AppTypography.caption)
                    .foregroundColor(AppColorTokens.textSecondary)
            }
            .accessibilityIdentifier("PermissionStatusReady")
        } else {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: iconName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(iconColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(titleText)
                        .font(AppTypography.captionBold)
                        .foregroundColor(AppColorTokens.textPrimary)

                    Text(descriptionText)
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.textSecondary)
                        .lineLimit(2)
                }

                Spacer()

                Button(action: onOpenSettings) {
                    Text("Open System Settings")
                        .font(AppTypography.captionBold)
                        .foregroundColor(AppColorTokens.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(buttonBackgroundColor)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("OpenSystemSettingsButton")

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(AppColorTokens.textMuted)
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss warning")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(bannerBackgroundColor)
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(borderColor, lineWidth: 1)
            )
            .accessibilityIdentifier("PermissionBannerWarning")
        }
    }

    private var iconName: String {
        switch status {
        case .authorized:
            return "checkmark.circle.fill"
        case .notRequested, .temporarilyUnavailable:
            return "exclamationmark.triangle.fill"
        case .denied, .restricted:
            return "exclamationmark.octagon.fill"
        }
    }

    private var iconColor: Color {
        switch status {
        case .authorized:
            return AppColorTokens.accentGreen
        case .notRequested, .temporarilyUnavailable:
            return AppColorTokens.accentAmber
        case .denied, .restricted:
            return Color.red
        }
    }

    private var titleText: String {
        switch status {
        case .authorized:
            return "Audio Capture Ready"
        case .notRequested:
            return "System Audio Capture Permission Required"
        case .denied:
            return "Audio Capture Permission Denied"
        case .restricted:
            return "Audio Capture Restricted by System Policy"
        case .temporarilyUnavailable:
            return "Audio Capture Temporarily Unavailable"
        }
    }

    private var descriptionText: String {
        switch status {
        case .authorized:
            return "Audio routing is active and operating normally."
        case .notRequested:
            return "AudioRouter requires Screen & System Audio Recording authorization to route application audio via Core Audio."
        case .denied:
            return "Application audio routing is paused. Please grant Screen & System Audio Recording permission in macOS System Settings."
        case .restricted:
            return "Audio capture access is restricted by parental controls or MDM profiles on this Mac."
        case .temporarilyUnavailable:
            return "Core Audio HAL is currently busy or initializing. Reconnecting shortly."
        }
    }

    private var bannerBackgroundColor: Color {
        switch status {
        case .authorized:
            return Color.clear
        case .notRequested, .temporarilyUnavailable:
            return AppColorTokens.accentAmber.opacity(0.12)
        case .denied, .restricted:
            return Color.red.opacity(0.14)
        }
    }

    private var borderColor: Color {
        switch status {
        case .authorized:
            return Color.clear
        case .notRequested, .temporarilyUnavailable:
            return AppColorTokens.accentAmber.opacity(0.35)
        case .denied, .restricted:
            return Color.red.opacity(0.35)
        }
    }

    private var buttonBackgroundColor: Color {
        switch status {
        case .authorized:
            return AppColorTokens.surfaceGraphite
        case .notRequested, .temporarilyUnavailable:
            return AppColorTokens.accentAmber.opacity(0.25)
        case .denied, .restricted:
            return Color.red.opacity(0.25)
        }
    }
}
