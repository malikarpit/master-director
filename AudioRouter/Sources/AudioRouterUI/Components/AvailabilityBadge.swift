import SwiftUI
import AudioRouterCore

/// Visual badge indicating an endpoint's availability state (Available, Disconnected, Dormant, Degraded).
public struct AvailabilityBadge: View {
    public let availability: Availability

    public init(availability: Availability) {
        self.availability = availability
    }

    public var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
                .shadow(color: statusColor.opacity(0.6), radius: 2)

            Text(statusTitle)
                .font(AppTypography.badge)
                .foregroundColor(AppColorTokens.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(AppColorTokens.cardSurface)
                .overlay(
                    Capsule()
                        .stroke(AppColorTokens.cardBorderSubtle, lineWidth: 1)
                )
        )
    }

    private var statusColor: Color {
        switch availability {
        case .available:
            return AppColorTokens.statusAvailable
        case .unavailable(let reason):
            switch reason {
            case .processTerminated, .hardwareInactive:
                return AppColorTokens.statusDormant
            case .deviceDisconnected, .permissionDenied, .unknown:
                return AppColorTokens.statusDisconnected
            }
        case .degraded:
            return AppColorTokens.statusDegraded
        }
    }

    private var statusTitle: String {
        switch availability {
        case .available:
            return "READY"
        case .unavailable(let reason):
            switch reason {
            case .processTerminated:
                return "OFFLINE"
            case .hardwareInactive:
                return "DORMANT"
            case .deviceDisconnected:
                return "UNPLUGGED"
            case .permissionDenied:
                return "NO ACCESS"
            case .unknown:
                return "UNAVAILABLE"
            }
        case .degraded:
            return "DEGRADED"
        }
    }
}
