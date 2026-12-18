import SwiftUI
import AudioRouterCore

/// General execution state badge (Active, Degraded, Inactive).
public struct StatusBadge: View {
    public let state: ExecutionState

    public init(state: ExecutionState) {
        self.state = state
    }

    public var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(indicatorColor)
                .frame(width: 7, height: 7)
                .shadow(color: indicatorColor.opacity(0.8), radius: 3)

            Text(titleText)
                .font(AppTypography.badge)
                .foregroundColor(AppColorTokens.textPrimary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(AppColorTokens.surfaceGraphite)
                .overlay(
                    Capsule()
                        .stroke(AppColorTokens.cardBorder, lineWidth: 1)
                )
        )
    }

    private var indicatorColor: Color {
        switch state {
        case .active:
            return AppColorTokens.statusAvailable
        case .degraded:
            return AppColorTokens.statusDegraded
        case .failed:
            return AppColorTokens.statusDisconnected
        case .inactive:
            return AppColorTokens.statusDormant
        }
    }

    private var titleText: String {
        switch state {
        case .active:
            return "ENGINE ACTIVE"
        case .degraded(let reason):
            return "DEGRADED: \(reason.uppercased())"
        case .failed(let reason):
            return "FAILED: \(reason.uppercased())"
        case .inactive:
            return "IDLE"
        }
    }
}
