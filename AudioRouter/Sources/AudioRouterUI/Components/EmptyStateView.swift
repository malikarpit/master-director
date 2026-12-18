import SwiftUI

/// Guidance placeholder shown when no audio applications or destinations are detected.
public struct EmptyStateView: View {
    public let title: String
    public let message: String
    public let systemImage: String

    public init(
        title: String = "No Audio Sources Detected",
        message: String = "Play audio in Spotify, Safari, or another app to start routing.",
        systemImage: String = "waveform.slash"
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .light))
                .foregroundColor(AppColorTokens.textMuted)

            Text(title)
                .font(AppTypography.title)
                .foregroundColor(AppColorTokens.textPrimary)

            Text(message)
                .font(AppTypography.subtitle)
                .foregroundColor(AppColorTokens.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .padding(32)
        .background(
            RoundedRectangle(cornerRadius: AppLayout.cornerRadius)
                .fill(AppColorTokens.surfaceGraphite)
                .overlay(
                    RoundedRectangle(cornerRadius: AppLayout.cornerRadius)
                        .stroke(AppColorTokens.cardBorder, lineWidth: 1)
                )
        )
    }
}
