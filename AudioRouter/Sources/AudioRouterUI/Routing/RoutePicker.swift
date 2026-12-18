import SwiftUI
import AudioRouterCore

/// Popover menu allowing instant one-click route creation from a source to an available output.
public struct RoutePicker: View {
    public let sourceChannel: MixerChannel
    public let destinations: [MixerDestination]
    public let onSelectDestination: (DestinationID) -> Void
    public let onDismiss: () -> Void

    public init(
        sourceChannel: MixerChannel,
        destinations: [MixerDestination],
        onSelectDestination: @escaping (DestinationID) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.sourceChannel = sourceChannel
        self.destinations = destinations
        self.onSelectDestination = onSelectDestination
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Route '\(sourceChannel.title)' to...")
                    .font(AppTypography.label)
                    .foregroundColor(AppColorTokens.textPrimary)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(AppColorTokens.textMuted)
                }
                .buttonStyle(.plain)
            }

            Divider()
                .background(AppColorTokens.cardBorder)

            if destinations.isEmpty {
                Text("No output devices found.")
                    .font(AppTypography.caption)
                    .foregroundColor(AppColorTokens.textMuted)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 6) {
                    ForEach(destinations) { dst in
                        let isAlreadyRouted = sourceChannel.activeRoutes.contains { $0.destinationID == dst.id }

                        Button(action: {
                            if !isAlreadyRouted {
                                onSelectDestination(dst.id)
                                onDismiss()
                            }
                        }) {
                            HStack(spacing: 8) {
                                Image(systemName: isAlreadyRouted ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(isAlreadyRouted ? AppColorTokens.statusAvailable : AppColorTokens.textMuted)

                                Text(dst.title)
                                    .font(AppTypography.caption)
                                    .foregroundColor(isAlreadyRouted ? AppColorTokens.textSecondary : AppColorTokens.textPrimary)

                                Spacer()

                                Text(dst.formatDescription)
                                    .font(AppTypography.numericReadoutSmall)
                                    .foregroundColor(AppColorTokens.textMuted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isAlreadyRouted ? Color.clear : AppColorTokens.surfaceGraphite)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isAlreadyRouted || !dst.isAvailable)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 260)
        .background(AppColorTokens.cardSurface)
        .cornerRadius(AppLayout.cornerRadius)
        .overlay(
            RoundedRectangle(cornerRadius: AppLayout.cornerRadius)
                .stroke(AppColorTokens.cardBorder, lineWidth: 1)
        )
    }
}
