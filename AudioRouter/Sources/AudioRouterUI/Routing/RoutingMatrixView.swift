import SwiftUI
import AudioRouterCore

/// Interactive 2D matrix view showing sources along rows and destinations along columns.
/// Provides one-click cross-point toggles to create or delete routes immediately.
public struct RoutingMatrixView: View {
    public let sources: [MixerChannel]
    public let destinations: [MixerDestination]
    public let onToggleRoute: (SourceID, DestinationID, RouteID?) -> Void

    public init(
        sources: [MixerChannel],
        destinations: [MixerDestination],
        onToggleRoute: @escaping (SourceID, DestinationID, RouteID?) -> Void
    ) {
        self.sources = sources
        self.destinations = destinations
        self.onToggleRoute = onToggleRoute
    }

    public var body: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 1) {
                // Column Headers (Destinations)
                HStack(spacing: 1) {
                    // Empty top-left cell
                    Text("SOURCES \\ OUTPUTS")
                        .font(AppTypography.badge)
                        .foregroundColor(AppColorTokens.textMuted)
                        .frame(width: 160, height: 40, alignment: .leading)
                        .padding(.leading, 8)
                        .background(AppColorTokens.surfaceGraphite)

                    ForEach(destinations) { dst in
                        VStack(spacing: 2) {
                            Text(dst.title)
                                .font(AppTypography.caption)
                                .foregroundColor(AppColorTokens.textPrimary)
                                .lineLimit(1)
                            AvailabilityBadge(availability: dst.availability)
                        }
                        .frame(width: 120, height: 40)
                        .background(AppColorTokens.surfaceGraphite)
                    }
                }

                // Rows (Sources)
                ForEach(sources) { src in
                    HStack(spacing: 1) {
                        // Row Header
                        HStack(spacing: 6) {
                            Image(systemName: src.iconName)
                                .font(.system(size: 12))
                                .foregroundColor(src.isAvailable ? AppColorTokens.accentCyan : AppColorTokens.textMuted)
                            Text(src.title)
                                .font(AppTypography.caption)
                                .foregroundColor(AppColorTokens.textPrimary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .frame(width: 160, height: 36)
                        .padding(.horizontal, 8)
                        .background(AppColorTokens.surfaceGraphite)

                        // Cross-Point Cells
                        ForEach(destinations) { dst in
                            let existingRoute = src.activeRoutes.first { $0.destinationID == dst.id }
                            let isConnected = existingRoute != nil

                            Button(action: {
                                onToggleRoute(src.id, dst.id, existingRoute?.id)
                            }) {
                                ZStack {
                                    Rectangle()
                                        .fill(isConnected ? AppColorTokens.cardSurface : AppColorTokens.surfaceGraphite)

                                    if let route = existingRoute {
                                        HStack(spacing: 3) {
                                            Circle()
                                                .fill(route.isMuted ? AppColorTokens.muteRed : AppColorTokens.statusAvailable)
                                                .frame(width: 6, height: 6)
                                            Text(MixerCommandAdapter.formatDB(route.gainDB))
                                                .font(AppTypography.numericReadoutSmall)
                                                .foregroundColor(AppColorTokens.accentCyan)
                                        }
                                    } else {
                                        Image(systemName: "plus")
                                            .font(.system(size: 8, weight: .semibold))
                                            .foregroundColor(AppColorTokens.textMuted.opacity(0.4))
                                    }
                                }
                                .frame(width: 120, height: 36)
                            }
                            .buttonStyle(.plain)
                            .disabled(!dst.isAvailable)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(AppColorTokens.backgroundDark)
    }
}
