import SwiftUI

/// Top control toolbar for canvas zooming, framing, and graph actions.
public struct GraphToolbar: View {
    @ObservedObject public var viewModel: GraphViewModel
    public let onFitGraph: () -> Void

    public init(viewModel: GraphViewModel, onFitGraph: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onFitGraph = onFitGraph
    }

    public var body: some View {
        HStack(spacing: 12) {
            // Auto-Fit
            Button(action: onFitGraph) {
                Label("Fit Graph", systemImage: "viewfinder")
                    .font(AppTypography.caption)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(AppColorTokens.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(AppColorTokens.cardBorder, lineWidth: 1)
            )

            Divider()
                .frame(height: 16)
                .background(AppColorTokens.cardBorder)

            // Zoom Controls
            HStack(spacing: 4) {
                Button(action: { viewModel.viewport.zoomOut() }) {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(AppColorTokens.textSecondary)
                }
                .buttonStyle(.plain)
                .frame(width: 24, height: 24)

                Button(action: { viewModel.viewport.resetZoom() }) {
                    Text("\(Int(viewModel.viewport.scale * 100))%")
                        .font(AppTypography.numericReadoutSmall)
                        .foregroundColor(AppColorTokens.textPrimary)
                        .frame(width: 44)
                }
                .buttonStyle(.plain)

                Button(action: { viewModel.viewport.zoomIn() }) {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(AppColorTokens.textSecondary)
                }
                .buttonStyle(.plain)
                .frame(width: 24, height: 24)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(AppColorTokens.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(AppColorTokens.cardBorder, lineWidth: 1)
            )

            Divider()
                .frame(height: 16)
                .background(AppColorTokens.cardBorder)

            ProfileToolbarView(
                activeProfile: viewModel.activeProfile,
                availableProfiles: viewModel.availableProfiles,
                onSelectProfile: { id in
                    Task { await viewModel.activateProfile(id) }
                },
                onSaveAsNew: { name in
                    Task { await viewModel.saveCurrentAsProfile(name: name) }
                },
                onDeleteProfile: { id in
                    Task { await viewModel.deleteProfile(id) }
                }
            )

            Spacer()

            // Route & Node Summary Badges
            HStack(spacing: 8) {
                summaryBadge(title: "NODES", count: viewModel.nodes.count)
                summaryBadge(title: "ROUTES", count: viewModel.connections.count)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(AppColorTokens.surfaceGraphite.opacity(0.95))
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(AppColorTokens.cardBorder),
            alignment: .bottom
        )
    }

    private func summaryBadge(title: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(AppTypography.caption)
                .foregroundColor(AppColorTokens.textMuted)
            Text("\(count)")
                .font(AppTypography.numericReadoutSmall)
                .foregroundColor(AppColorTokens.accentCyan)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(AppColorTokens.cardSurface)
        .clipShape(Capsule())
    }
}
