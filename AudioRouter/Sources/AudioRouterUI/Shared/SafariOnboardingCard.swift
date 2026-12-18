import SwiftUI
import AudioRouterCore

/// Informative card explaining the Safari Web Extension companion role, privacy guarantees, and status.
public struct SafariOnboardingCard: View {
    public let isConnected: Bool
    public let onOpenSafari: () -> Void

    public init(
        isConnected: Bool,
        onOpenSafari: @escaping () -> Void = { OnboardingState.shared.openSafariExtensions() }
    ) {
        self.isConnected = isConnected
        self.onOpenSafari = onOpenSafari
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "safari")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(AppColorTokens.accentCyan)

                Text("Safari Companion Integration")
                    .font(AppTypography.captionBold)
                    .foregroundColor(AppColorTokens.textPrimary)

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(isConnected ? AppColorTokens.accentGreen : AppColorTokens.accentAmber)
                        .frame(width: 7, height: 7)

                    Text(isConnected ? "Connected" : "Not Connected")
                        .font(AppTypography.caption)
                        .foregroundColor(isConnected ? AppColorTokens.accentGreen : AppColorTokens.accentAmber)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(AppColorTokens.surfaceGraphite)
                .cornerRadius(4)
                .accessibilityIdentifier("SafariStatusIndicator")
            }

            Text("The companion extension identifies active media tabs (YouTube, Spotify, etc.) so you can identify and manage browser audio in AudioRouter.")
                .font(AppTypography.caption)
                .foregroundColor(AppColorTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Label("Tab identity only", systemImage: "checkmark.shield")
                Label("Zero page scraping", systemImage: "lock.shield")
                Label("Zero credentials", systemImage: "eye.slash")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(AppColorTokens.textSecondary)

            HStack {
                Spacer()
                Button(action: onOpenSafari) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.forward.app")
                        Text("Open Safari Extensions")
                    }
                    .font(AppTypography.captionBold)
                    .foregroundColor(AppColorTokens.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AppColorTokens.accentCyan.opacity(0.2))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(AppColorTokens.accentCyan.opacity(0.4), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("OpenSafariExtensionsButton")
            }
        }
        .padding(12)
        .background(AppColorTokens.surfaceElevated)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppColorTokens.cardBorder, lineWidth: 1)
        )
        .accessibilityIdentifier("SafariOnboardingCard")
    }
}
