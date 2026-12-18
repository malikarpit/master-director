import SwiftUI

/// Smooth collapsible accordion disclosure chevron and label.
public struct DisclosureControl: View {
    public let title: String
    @Binding public var isExpanded: Bool

    public init(title: String, isExpanded: Binding<Bool>) {
        self.title = title
        self._isExpanded = isExpanded
    }

    public var body: some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) {
                isExpanded.toggle()
            }
        }) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(AppColorTokens.textMuted)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))

                Text(title)
                    .font(AppTypography.caption)
                    .foregroundColor(AppColorTokens.textSecondary)

                Spacer()
            }
        }
        .buttonStyle(.plain)
    }
}
