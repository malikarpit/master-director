import SwiftUI
import AudioRouterCore

/// Visual presentation card for an application or system audio input source node.
public struct SourceNodeView: View {
    public let node: GraphNodeModel
    public let isSelected: Bool
    public let isPortHighlighted: Bool
    public let onPortDragStart: ((CGPoint) -> Void)?
    public let onPortDragChanged: ((CGPoint) -> Void)?
    public let onPortDragEnded: (() -> Void)?

    public init(
        node: GraphNodeModel,
        isSelected: Bool = false,
        isPortHighlighted: Bool = false,
        onPortDragStart: ((CGPoint) -> Void)? = nil,
        onPortDragChanged: ((CGPoint) -> Void)? = nil,
        onPortDragEnded: (() -> Void)? = nil
    ) {
        self.node = node
        self.isSelected = isSelected
        self.isPortHighlighted = isPortHighlighted
        self.onPortDragStart = onPortDragStart
        self.onPortDragChanged = onPortDragChanged
        self.onPortDragEnded = onPortDragEnded
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header: Icon, Name, Availability
            HStack(spacing: 8) {
                Image(systemName: "music.note.square.fill")
                    .font(.system(size: 18))
                    .foregroundColor(AppColorTokens.accentCyan)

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

            // Child Browser Tabs (M14)
            if !node.childTabs.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(node.childTabs) { tab in
                        GraphTabRowView(tab: tab)
                    }
                }
                .padding(.vertical, 2)

                Divider()
                    .background(AppColorTokens.cardBorderSubtle)
            }

            // Output Port Anchor
            HStack {
                Spacer()
                if let outPort = node.outputPorts.first {
                    NodePortView(
                        port: outPort,
                        isHighlighted: isPortHighlighted,
                        onDragStart: onPortDragStart,
                        onDragChanged: onPortDragChanged,
                        onDragEnded: onPortDragEnded
                    )
                } else {
                    HStack(spacing: 4) {
                        Text("◌")
                            .font(.system(size: 11))
                            .foregroundColor(AppColorTokens.textMuted)
                        Text("ROUTING INACTIVE")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(AppColorTokens.textMuted)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.04))
                    )
                }
            }
        }
        .padding(12)
        .frame(width: 220)
        .background(AppColorTokens.surfaceGraphite)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    isSelected ? AppColorTokens.accentCyan : AppColorTokens.cardBorder,
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .shadow(
            color: isSelected ? AppColorTokens.accentCyanGlow : Color.black.opacity(0.3),
            radius: isSelected ? 6 : 4,
            y: 2
        )
    }
}

private struct GraphTabRowView: View {
    let tab: MixerTabItem

    var body: some View {
        HStack(spacing: 5) {
            Text("◌")
                .font(.system(size: 9))
                .foregroundColor(tab.isAudible ? AppColorTokens.accentCyan : AppColorTokens.textMuted)
            Text(tab.title)
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(AppColorTokens.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 2)
            if tab.isAudible {
                Circle()
                    .fill(AppColorTokens.accentCyan)
                    .frame(width: 4, height: 4)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.white.opacity(0.03))
        )
    }
}
