import SwiftUI
import AudioRouterCore

/// Master destination output channel strip in the master rack.
/// Displays hardware device details, dual stereo meters, availability, and incoming source connections.
public struct DestinationChannelStrip: View {
    public let destination: MixerDestination
    public let sources: [MixerChannel]
    @ObservedObject public var telemetry: MixerTelemetry

    @State private var showFormatInfo: Bool = false

    public init(
        destination: MixerDestination,
        sources: [MixerChannel],
        telemetry: MixerTelemetry
    ) {
        self.destination = destination
        self.sources = sources
        self.telemetry = telemetry
    }

    public var body: some View {
        VStack(spacing: 8) {
            // Header: Hardware Icon, Name, Default Tag
            VStack(spacing: 3) {
                Image(systemName: hardwareIcon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(destination.isAvailable ? AppColorTokens.accentCyan : AppColorTokens.textMuted)
                    .frame(height: 24)

                Text(destination.title)
                    .font(AppTypography.title)
                    .foregroundColor(AppColorTokens.textPrimary)
                    .lineLimit(1)

                AvailabilityBadge(availability: destination.availability)
                    .padding(.top, 2)
            }
            .frame(height: 74)

            Divider()
                .background(AppColorTokens.cardBorderSubtle)

            // Dual Stereo Level Meters (L and R)
            HStack(spacing: 8) {
                let currentLevel = telemetry.level(for: destination.id)

                VStack(spacing: 2) {
                    AudioLevelMeter(levelLinear: currentLevel, showReadout: false)
                        .frame(height: AppLayout.faderHeight)
                    Text("L")
                        .font(AppTypography.numericReadoutSmall)
                        .foregroundColor(AppColorTokens.textMuted)
                }

                VStack(spacing: 2) {
                    AudioLevelMeter(levelLinear: currentLevel, showReadout: false)
                        .frame(height: AppLayout.faderHeight)
                    Text("R")
                        .font(AppTypography.numericReadoutSmall)
                        .foregroundColor(AppColorTokens.textMuted)
                }
            }
            .padding(.vertical, 4)

            // Format Info Disclosure (Sample Rate, Channels)
            DisclosureControl(title: "Hardware Spec", isExpanded: $showFormatInfo)

            if showFormatInfo {
                VStack(alignment: .leading, spacing: 2) {
                    Text(destination.formatDescription)
                        .font(AppTypography.numericReadoutSmall)
                        .foregroundColor(AppColorTokens.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: AppLayout.cardCornerRadius)
                        .fill(AppColorTokens.cardSurface)
                )
            }

            // Incoming Routes (N→1 Mix-In Visibility)
            VStack(alignment: .leading, spacing: 4) {
                Text("INCOMING (\(connectedSources.count))")
                    .font(AppTypography.badge)
                    .foregroundColor(AppColorTokens.textMuted)

                if connectedSources.isEmpty {
                    Text("None")
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.textMuted)
                } else {
                    ForEach(connectedSources) { src in
                        HStack(spacing: 4) {
                            Image(systemName: src.iconName)
                                .font(.system(size: 8))
                                .foregroundColor(AppColorTokens.accentCyan)
                            Text(src.title)
                                .font(AppTypography.caption)
                                .foregroundColor(AppColorTokens.textPrimary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: AppLayout.cardCornerRadius)
                    .fill(AppColorTokens.cardSurface)
            )

            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: AppLayout.destinationStripWidth)
        .background(
            RoundedRectangle(cornerRadius: AppLayout.cornerRadius)
                .fill(AppColorTokens.surfaceGraphite)
                .overlay(
                    RoundedRectangle(cornerRadius: AppLayout.cornerRadius)
                        .stroke(AppColorTokens.cardBorder, lineWidth: 1)
                )
        )
    }

    private var connectedSources: [MixerChannel] {
        sources.filter { destination.incomingSourceIDs.contains($0.id) }
    }

    private var hardwareIcon: String {
        let name = destination.title.lowercased()
        if name.contains("airpod") { return "airpodspro" }
        if name.contains("speaker") || name.contains("builtin") { return "hifispeaker.fill" }
        if name.contains("headphone") { return "headphones" }
        if name.contains("hdmi") || name.contains("display") { return "display" }
        return "speaker.wave.2.fill"
    }
}
