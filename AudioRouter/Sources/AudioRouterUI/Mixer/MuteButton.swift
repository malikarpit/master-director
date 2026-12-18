import SwiftUI

/// Hardware-style illuminated mute button with vivid crimson active glow.
public struct MuteButton: View {
    public let isMuted: Bool
    public let onMuteToggled: (Bool) -> Void

    public init(isMuted: Bool, onMuteToggled: @escaping (Bool) -> Void) {
        self.isMuted = isMuted
        self.onMuteToggled = onMuteToggled
    }

    public var body: some View {
        Button(action: {
            onMuteToggled(!isMuted)
        }) {
            Text("MUTE")
                .font(AppTypography.badge)
                .fontWeight(.bold)
                .foregroundColor(isMuted ? .white : AppColorTokens.textMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isMuted ? AppColorTokens.muteRed : AppColorTokens.muteInactive)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(isMuted ? Color.white.opacity(0.4) : AppColorTokens.cardBorder, lineWidth: 1)
                        )
                        .shadow(color: isMuted ? AppColorTokens.muteGlow : .clear, radius: 4)
                )
        }
        .buttonStyle(.plain)
    }
}
