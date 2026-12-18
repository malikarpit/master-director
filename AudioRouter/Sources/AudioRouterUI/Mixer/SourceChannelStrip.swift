import SwiftUI
import AudioRouterCore

/// Source application channel strip in the mixer rack.
/// Displays source metadata, master fader/meter/mute, route count,
/// and an expandable drawer with independent route-local strips.
public struct SourceChannelStrip: View {
    public let channel: MixerChannel
    public let destinations: [MixerDestination]
    @ObservedObject public var telemetry: MixerTelemetry
    public let onAddRoute: () -> Void
    public let onGainChanged: (RouteID, Float) -> Void
    public let onMuteToggled: (RouteID, Bool) -> Void
    public let onBalanceChanged: (RouteID, Float) -> Void
    public let onEnabledToggled: (RouteID, Bool) -> Void
    public let onDeleteRoute: (RouteID) -> Void

    @State private var isDrawerExpanded: Bool = true
    @State private var masterGain: Float = 1.0

    public init(
        channel: MixerChannel,
        destinations: [MixerDestination],
        telemetry: MixerTelemetry,
        onAddRoute: @escaping () -> Void,
        onGainChanged: @escaping (RouteID, Float) -> Void,
        onMuteToggled: @escaping (RouteID, Bool) -> Void,
        onBalanceChanged: @escaping (RouteID, Float) -> Void,
        onEnabledToggled: @escaping (RouteID, Bool) -> Void,
        onDeleteRoute: @escaping (RouteID) -> Void
    ) {
        self.channel = channel
        self.destinations = destinations
        self.telemetry = telemetry
        self.onAddRoute = onAddRoute
        self.onGainChanged = onGainChanged
        self.onMuteToggled = onMuteToggled
        self.onBalanceChanged = onBalanceChanged
        self.onEnabledToggled = onEnabledToggled
        self.onDeleteRoute = onDeleteRoute

        let firstGain = channel.activeRoutes.first?.gain ?? 1.0
        self._masterGain = State(initialValue: firstGain)
    }

    public var body: some View {
        VStack(spacing: 8) {
            // Header: Icon, Name, Subtitle
            VStack(spacing: 3) {
                Image(systemName: channel.iconName)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(channel.isAvailable ? AppColorTokens.accentCyan : AppColorTokens.textMuted)
                    .frame(height: 24)

                Text(channel.title)
                    .font(AppTypography.title)
                    .foregroundColor(AppColorTokens.textPrimary)
                    .lineLimit(1)

                if let subtitle = channel.subtitle {
                    Text(subtitle)
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.textSecondary)
                        .lineLimit(1)
                }

                AvailabilityBadge(availability: channel.availability)
                    .padding(.top, 2)
            }
            .frame(height: 74)

            Divider()
                .background(AppColorTokens.cardBorderSubtle)

            // Child Browser Tabs Hierarchy (M14)
            if !channel.childTabs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(channel.childTabs) { tab in
                        MixerTabRowView(tab: tab)
                    }
                }
                .padding(.vertical, 2)

                Divider()
                    .background(AppColorTokens.cardBorderSubtle)
            }

            // Primary Channel Strip: Meter + Master Fader
            HStack(spacing: 8) {
                let maxLevel = channel.activeRoutes.compactMap { telemetry.level(for: $0.id) }.max() ?? 0.0
                AudioLevelMeter(levelLinear: maxLevel, showReadout: true)

                FaderControl(gain: $masterGain) { newGain in
                    // Apply to first or all active routes
                    for r in channel.activeRoutes {
                        onGainChanged(r.id, newGain)
                    }
                }
            }
            .padding(.vertical, 4)

            // Master Mute Button
            let allMuted = !channel.activeRoutes.isEmpty && channel.activeRoutes.allSatisfy { $0.isMuted }
            MuteButton(isMuted: allMuted) { shouldMute in
                for r in channel.activeRoutes {
                    onMuteToggled(r.id, shouldMute)
                }
            }

            // Route Drawer Header: Count Badge + Add Route Action
            HStack {
                RouteIndicator(
                    routeCount: channel.routeCount,
                    isExpanded: isDrawerExpanded
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isDrawerExpanded.toggle()
                    }
                }

                Spacer()

                Button(action: onAddRoute) {
                    HStack(spacing: 2) {
                        Image(systemName: "plus")
                            .font(.system(size: 8, weight: .bold))
                        Text("Route")
                            .font(AppTypography.badge)
                    }
                    .foregroundColor(AppColorTokens.accentCyan)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(AppColorTokens.accentCyan.opacity(0.12))
                            .overlay(
                                Capsule()
                                    .stroke(AppColorTokens.accentCyan.opacity(0.35), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)

            // Expandable Route Drawer (1→N Fan-Out Routing Cards)
            if isDrawerExpanded && !channel.activeRoutes.isEmpty {
                VStack(spacing: 6) {
                    ForEach(channel.activeRoutes) { r in
                        RouteChannelStrip(
                            route: r,
                            telemetry: telemetry,
                            onGainChanged: { onGainChanged(r.id, $0) },
                            onMuteToggled: { onMuteToggled(r.id, $0) },
                            onBalanceChanged: { onBalanceChanged(r.id, $0) },
                            onEnabledToggled: { onEnabledToggled(r.id, $0) },
                            onDelete: { onDeleteRoute(r.id) }
                        )
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: AppLayout.channelStripWidth)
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

private struct MixerTabRowView: View {
    let tab: MixerTabItem

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: tab.isAudible ? "speaker.wave.2.fill" : "speaker.slash")
                .font(.system(size: 8))
                .foregroundColor(tab.isAudible ? AppColorTokens.accentCyan : AppColorTokens.textMuted)
            Text(tab.title)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(AppColorTokens.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text("PARENT CONTROLLED")
                .font(.system(size: 7, weight: .bold))
                .foregroundColor(AppColorTokens.textMuted)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.white.opacity(0.06)))
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(AppColorTokens.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(AppColorTokens.cardBorderSubtle, lineWidth: 1)
                )
        )
    }
}
