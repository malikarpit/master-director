import SwiftUI
import AudioRouterCore

/// Detailed inspector panel for a selected route, reusing hardened M12 mixer controls.
public struct RouteInspector: View {
    public let connection: GraphConnectionModel
    public let sourceTitle: String
    public let destinationTitle: String
    public let onGainChanged: (Float) -> Void
    public let onMuteChanged: (Bool) -> Void
    public let onBalanceChanged: (Float) -> Void
    public let onEnabledChanged: (Bool) -> Void
    public let onDelete: () -> Void

    public init(
        connection: GraphConnectionModel,
        sourceTitle: String,
        destinationTitle: String,
        onGainChanged: @escaping (Float) -> Void,
        onMuteChanged: @escaping (Bool) -> Void,
        onBalanceChanged: @escaping (Float) -> Void,
        onEnabledChanged: @escaping (Bool) -> Void = { _ in },
        onDelete: @escaping () -> Void
    ) {
        self.connection = connection
        self.sourceTitle = sourceTitle
        self.destinationTitle = destinationTitle
        self.onGainChanged = onGainChanged
        self.onMuteChanged = onMuteChanged
        self.onBalanceChanged = onBalanceChanged
        self.onEnabledChanged = onEnabledChanged
        self.onDelete = onDelete
    }

    private var gainBinding: Binding<Float> {
        Binding(
            get: { connection.gain },
            set: { onGainChanged($0) }
        )
    }

    private var balanceBinding: Binding<Float> {
        Binding(
            get: { connection.balance },
            set: { onBalanceChanged($0) }
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            VStack(alignment: .leading, spacing: 4) {
                Text("ROUTE INSPECTOR")
                    .font(AppTypography.caption)
                    .foregroundColor(AppColorTokens.accentCyan)
                    .tracking(1.0)

                HStack(spacing: 6) {
                    Text(sourceTitle)
                        .font(AppTypography.title)
                        .foregroundColor(AppColorTokens.textPrimary)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(AppColorTokens.textMuted)

                    Text(destinationTitle)
                        .font(AppTypography.title)
                        .foregroundColor(AppColorTokens.textPrimary)
                }
            }

            Divider()
                .background(AppColorTokens.cardBorder)

            // Primary Audio Controls: Fader, Meter, Mute, Pan
            HStack(alignment: .bottom, spacing: 20) {
                // Vertical Gain Fader (Reused from M12)
                VStack(spacing: 8) {
                    Text("GAIN")
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.textMuted)

                    FaderControl(
                        gain: gainBinding,
                        onGainChanged: onGainChanged
                    )
                }

                // Balance & Mute Controls
                VStack(spacing: 16) {
                    VStack(spacing: 6) {
                        Text("PAN")
                            .font(AppTypography.caption)
                            .foregroundColor(AppColorTokens.textMuted)

                        PanControl(
                            balance: balanceBinding,
                            onBalanceChanged: onBalanceChanged
                        )
                    }

                    VStack(spacing: 6) {
                        Text("MUTE")
                            .font(AppTypography.caption)
                            .foregroundColor(AppColorTokens.textMuted)

                        MuteButton(
                            isMuted: connection.isMuted,
                            onMuteToggled: onMuteChanged
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            Divider()
                .background(AppColorTokens.cardBorder)

            // Status & Actions
            VStack(spacing: 10) {
                HStack {
                    Text("Status")
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.textMuted)
                    Spacer()
                    if connection.isDegraded {
                        StatusBadge(state: .degraded(reason: "Degraded"))
                    } else if !connection.isEnabled {
                        StatusBadge(state: .inactive)
                    } else {
                        StatusBadge(state: .active)
                    }
                }

                Button(role: .destructive, action: onDelete) {
                    HStack {
                        Image(systemName: "trash")
                        Text("Remove Route")
                    }
                    .font(AppTypography.caption)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .tint(AppColorTokens.muteRed)
            }

            Spacer()
        }
        .padding(16)
        .frame(width: 260)
        .background(AppColorTokens.surfaceGraphite)
    }
}
