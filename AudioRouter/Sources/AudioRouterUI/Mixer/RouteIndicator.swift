import SwiftUI

/// Compact pill button showing outgoing route count and toggling route drawer.
public struct RouteIndicator: View {
    public let routeCount: Int
    public let isExpanded: Bool
    public let onToggle: () -> Void

    public init(routeCount: Int, isExpanded: Bool, onToggle: @escaping () -> Void) {
        self.routeCount = routeCount
        self.isExpanded = isExpanded
        self.onToggle = onToggle
    }

    public var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 4) {
                Text(routeCount == 1 ? "1 ROUTE" : "\(routeCount) ROUTES")
                    .font(AppTypography.badge)
                    .foregroundColor(routeCount > 0 ? AppColorTokens.accentCyan : AppColorTokens.textMuted)

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(routeCount > 0 ? AppColorTokens.accentCyan : AppColorTokens.textMuted)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(AppColorTokens.cardSurface)
                    .overlay(
                        Capsule()
                            .stroke(routeCount > 0 ? AppColorTokens.accentCyan.opacity(0.4) : AppColorTokens.cardBorderSubtle, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}
