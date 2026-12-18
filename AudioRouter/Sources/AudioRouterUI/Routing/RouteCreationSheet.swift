import SwiftUI
import AudioRouterCore

/// Modal route creation sheet for pre-configuring a route before dispatching.
public struct RouteCreationSheet: View {
    public let sources: [MixerChannel]
    public let destinations: [MixerDestination]
    public let initialSourceID: SourceID?
    public let onConfirm: (SourceID, DestinationID) -> Void
    public let onCancel: () -> Void

    @State private var selectedSourceID: SourceID
    @State private var selectedDestinationID: DestinationID?

    public init(
        sources: [MixerChannel],
        destinations: [MixerDestination],
        initialSourceID: SourceID? = nil,
        onConfirm: @escaping (SourceID, DestinationID) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.sources = sources
        self.destinations = destinations
        self.initialSourceID = initialSourceID
        self.onConfirm = onConfirm
        self.onCancel = onCancel

        let firstSrc = initialSourceID ?? sources.first?.id ?? SourceID()
        self._selectedSourceID = State(initialValue: firstSrc)
        self._selectedDestinationID = State(initialValue: destinations.first?.id)
    }

    public var body: some View {
        VStack(spacing: 16) {
            Text("Create Audio Route")
                .font(AppTypography.title)
                .foregroundColor(AppColorTokens.textPrimary)

            Divider()
                .background(AppColorTokens.cardBorder)

            // Source Picker
            VStack(alignment: .leading, spacing: 4) {
                Text("AUDIO SOURCE")
                    .font(AppTypography.badge)
                    .foregroundColor(AppColorTokens.textMuted)

                Picker("", selection: $selectedSourceID) {
                    ForEach(sources) { src in
                        Text(src.title).tag(src.id)
                    }
                }
                .labelsHidden()
            }

            // Destination Picker
            VStack(alignment: .leading, spacing: 4) {
                Text("DESTINATION OUTPUT")
                    .font(AppTypography.badge)
                    .foregroundColor(AppColorTokens.textMuted)

                if destinations.isEmpty {
                    Text("No destinations available")
                        .font(AppTypography.caption)
                        .foregroundColor(AppColorTokens.textMuted)
                } else {
                    Picker("", selection: $selectedDestinationID) {
                        ForEach(destinations) { dst in
                            Text(dst.title).tag(Optional(dst.id))
                        }
                    }
                    .labelsHidden()
                }
            }

            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Create Route") {
                    if let dst = selectedDestinationID {
                        onConfirm(selectedSourceID, dst)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedDestinationID == nil)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 320)
        .background(AppColorTokens.cardSurface)
    }
}
