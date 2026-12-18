import SwiftUI
import AudioRouterCore

/// Visual presentation card for a physical or virtual output destination node.
public struct DestinationNodeView: View {
    public let node: GraphNodeModel
    public let isSelected: Bool
    public let isValidTarget: Bool

    public init(
        node: GraphNodeModel,
        isSelected: Bool = false,
        isValidTarget: Bool = false
    ) {
        self.node = node
        self.isSelected = isSelected
        self.isValidTarget = isValidTarget
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header: Icon, Name, Availability
            HStack(spacing: 8) {
                Image(systemName: destinationIcon)
                    .font(.system(size: 18))
                    .foregroundColor(AppColorTokens.accentBlue)

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.title)
                        .font(AppTypography.title)
                        .foregroundColor(AppColorTokens.textPrimary)
                        .lineLimit(1)

                    if let sub = node.subtitle {
                        Text(sub)
                            .font(AppTypography.caption)
                            .foregroundColor(AppColorTokens.textMuted)
                            .lineLimit(1)
                    }
                }

                Spacer()

                AvailabilityBadge(availability: node.availability)
            }

            Divider()
                .background(AppColorTokens.cardBorderSubtle)

            // Input Port Anchor
            HStack {
                if let inPort = node.inputPorts.first {
                    NodePortView(
                        port: inPort,
                        isHighlighted: isValidTarget,
                        isValidCandidate: isValidTarget
                    )
                }
                Spacer()
            }
        }
        .padding(12)
        .frame(width: 220)
        .background(AppColorTokens.surfaceGraphite)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    cardBorderColor,
                    lineWidth: isSelected || isValidTarget ? 2 : 1
                )
        )
        .shadow(
            color: isSelected ? AppColorTokens.accentCyanGlow : (isValidTarget ? AppColorTokens.meterGreen.opacity(0.3) : Color.black.opacity(0.3)),
            radius: isSelected || isValidTarget ? 6 : 4,
            y: 2
        )
    }

    private var destinationIcon: String {
        let titleLower = node.title.lowercased()
        if titleLower.contains("airpod") || titleLower.contains("headphone") {
            return "airpodspro"
        }
        return "speaker.wave.2.fill"
    }

    private var cardBorderColor: Color {
        if isValidTarget {
            return AppColorTokens.statusAvailable
        }
        if isSelected {
            return AppColorTokens.accentCyan
        }
        return AppColorTokens.cardBorder
    }
}
