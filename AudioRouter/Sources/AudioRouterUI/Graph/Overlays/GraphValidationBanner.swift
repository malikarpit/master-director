import SwiftUI

/// Floating non-intrusive notification pill displaying validation or command error feedback.
public struct GraphValidationBanner: View {
    public let message: String
    public let onDismiss: () -> Void

    public init(message: String, onDismiss: @escaping () -> Void) {
        self.message = message
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(AppColorTokens.meterAmber)
                .font(.system(size: 12))

            Text(message)
                .font(AppTypography.caption)
                .foregroundColor(AppColorTokens.textPrimary)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(AppColorTokens.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(AppColorTokens.cardSurface)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(AppColorTokens.meterAmber.opacity(0.5), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.4), radius: 8, y: 3)
    }
}
