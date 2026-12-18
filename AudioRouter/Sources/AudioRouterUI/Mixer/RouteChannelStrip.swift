import SwiftUI
import AudioRouterCore

/// Nested route-local controls card under a source channel strip.
/// Provides independent gain, mute, balance, and deletion for 1→N fan-out routing.
public struct RouteChannelStrip: View {
    public let route: MixerRoute
    @ObservedObject public var telemetry: MixerTelemetry
    public let onGainChanged: (Float) -> Void
    public let onMuteToggled: (Bool) -> Void
    public let onBalanceChanged: (Float) -> Void
    public let onEnabledToggled: (Bool) -> Void
    public let onDelete: () -> Void

    @State private var localGain: Float
    @State private var localBalance: Float
    @State private var showAdvanced: Bool = false

    public init(
        route: MixerRoute,
        telemetry: MixerTelemetry,
        onGainChanged: @escaping (Float) -> Void,
        onMuteToggled: @escaping (Bool) -> Void,
        onBalanceChanged: @escaping (Float) -> Void,
        onEnabledToggled: @escaping (Bool) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.route = route
        self.telemetry = telemetry
        self.onGainChanged = onGainChanged
        self.onMuteToggled = onMuteToggled
        self.onBalanceChanged = onBalanceChanged
        self.onEnabledToggled = onEnabledToggled
        self.onDelete = onDelete
        self._localGain = State(initialValue: route.gain)
        self._localBalance = State(initialValue: route.balance)
    }

    public var body: some View {
        VStack(spacing: 6) {
            // Header: Destination name, Enable toggle, Delete button
            HStack(spacing: 6) {
                Toggle("", isOn: Binding(
                    get: { route.isEnabled },
                    set: { onEnabledToggled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()

                Image(systemName: destinationIcon)
                    .font(.system(size: 10))
                    .foregroundColor(route.isEnabled ? AppColorTokens.accentCyan : AppColorTokens.textMuted)

                Text(route.destinationName)
                    .font(AppTypography.label)
                    .foregroundColor(route.isEnabled ? AppColorTokens.textPrimary : AppColorTokens.textMuted)
                    .lineLimit(1)

                if route.actualState == .unavailable {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundColor(AppColorTokens.statusDegraded)
                        .help(route.failureReason ?? "Route is unavailable")
                }

                Spacer()

                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(AppColorTokens.textMuted)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("Remove Route")
            }

            // Compact Gain & Mute Row
            HStack(spacing: 6) {
                Button(action: { onMuteToggled(!route.isMuted) }) {
                    Text(route.isMuted ? "MUTED" : "M")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(route.isMuted ? .white : AppColorTokens.textSecondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 3)
                                .fill(route.isMuted ? Color.red.opacity(0.8) : Color.white.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)

                Slider(value: Binding(
                    get: { Double(localGain) },
                    set: {
                        localGain = Float($0)
                        onGainChanged(Float($0))
                    }
                ), in: 0.0...1.5)
                .tint(route.isMuted ? Color.gray : AppColorTokens.accentCyan)
                .controlSize(.mini)

                let db = MixerCommandAdapter.linearToDB(localGain)
                Text(MixerCommandAdapter.formatDB(db))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundColor(AppColorTokens.textSecondary)
                    .frame(width: 42, alignment: .trailing)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: AppLayout.cardCornerRadius)
                .fill(AppColorTokens.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: AppLayout.cardCornerRadius)
                        .stroke(
                            route.actualState == .unavailable ? AppColorTokens.statusDegraded :
                            (route.isEnabled ? AppColorTokens.accentCyan.opacity(0.3) : AppColorTokens.cardBorder),
                            lineWidth: 1
                        )
                )
        )
    }

    private var destinationIcon: String {
        let name = route.destinationName.lowercased()
        if name.contains("airpod") || name.contains("headphone") {
            return "headphones"
        } else if name.contains("speaker") {
            return "speaker.wave.2.fill"
        } else if name.contains("usb") || name.contains("dac") {
            return "waveform.circle.fill"
        }
        return "speaker.fill"
    }
}
