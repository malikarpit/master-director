import SwiftUI
import AudioRouterCore

/// Detailed inspector panel for a selected node.
public struct NodeInspector: View {
    public let node: GraphNodeModel
    public let connectedRoutesCount: Int
    public let onClose: () -> Void

    public init(
        node: GraphNodeModel,
        connectedRoutesCount: Int = 0,
        onClose: @escaping () -> Void = {}
    ) {
        self.node = node
        self.connectedRoutesCount = connectedRoutesCount
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NODE INSPECTOR")
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.accentCyan)
                        .tracking(1.0)

                    Text(node.title)
                        .font(AppTypography.title)
                        .foregroundColor(AppColorTokens.textPrimary)
                }

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(AppColorTokens.textMuted)
                }
                .buttonStyle(.plain)
            }

            Divider()
                .background(AppColorTokens.cardBorder)

            // Metadata rows
            VStack(spacing: 12) {
                metadataRow(label: "Type", value: node.kind.rawValue.capitalized)

                if let sub = node.subtitle {
                    metadataRow(label: "Identifier", value: sub)
                }

                HStack {
                    Text("Availability")
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.textMuted)
                    Spacer()
                    AvailabilityBadge(availability: node.availability)
                }

                metadataRow(label: "Connected Routes", value: "\(connectedRoutesCount)")

                metadataRow(
                    label: "Canvas Position",
                    value: "(\(Int(node.position.x)), \(Int(node.position.y)))"
                )
            }

            Spacer()
        }
        .padding(16)
        .frame(width: 260)
        .background(AppColorTokens.surfaceGraphite)
    }

    private func metadataRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(AppTypography.caption)
                .foregroundColor(AppColorTokens.textMuted)
            Spacer()
            Text(value)
                .font(AppTypography.caption)
                .foregroundColor(AppColorTokens.textPrimary)
                .lineLimit(1)
        }
    }
}
