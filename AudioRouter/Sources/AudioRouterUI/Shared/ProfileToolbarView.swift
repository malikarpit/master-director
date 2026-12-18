import SwiftUI
import AudioRouterCore

/// Reusable toolbar dropdown menu for selecting, switching, and creating profiles.
public struct ProfileToolbarView: View {
    public let activeProfile: Profile?
    public let availableProfiles: [Profile]
    public let onSelectProfile: (ProfileID) -> Void
    public let onSaveAsNew: (String) -> Void
    public let onDeleteProfile: ((ProfileID) -> Void)?

    @State private var showingSaveAlert: Bool = false
    @State private var newProfileName: String = ""

    public init(
        activeProfile: Profile?,
        availableProfiles: [Profile],
        onSelectProfile: @escaping (ProfileID) -> Void,
        onSaveAsNew: @escaping (String) -> Void,
        onDeleteProfile: ((ProfileID) -> Void)? = nil
    ) {
        self.activeProfile = activeProfile
        self.availableProfiles = availableProfiles
        self.onSelectProfile = onSelectProfile
        self.onSaveAsNew = onSaveAsNew
        self.onDeleteProfile = onDeleteProfile
    }

    public var body: some View {
        Menu {
            Section("Active Profiles") {
                ForEach(availableProfiles) { profile in
                    Button {
                        onSelectProfile(profile.id)
                    } label: {
                        HStack {
                            Text(profile.name)
                            if profile.id == activeProfile?.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            Divider()

            Button {
                newProfileName = ""
                showingSaveAlert = true
            } label: {
                Label("Save Current as New Profile…", systemImage: "plus.rectangle.on.rectangle")
            }

            if let active = activeProfile, !active.isDefault, let onDelete = onDeleteProfile {
                Button(role: .destructive) {
                    onDelete(active.id)
                } label: {
                    Label("Delete \"\(active.name)\"", systemImage: "trash")
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.below.rectangle")
                    .foregroundColor(.accentColor)
                Text(activeProfile?.name ?? "Default")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
            )
        }
        .menuStyle(.borderlessButton)
        .alert("Save Profile", isPresented: $showingSaveAlert) {
            TextField("Profile Name", text: $newProfileName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    onSaveAsNew(trimmed)
                }
            }
        } message: {
            Text("Enter a descriptive name for the current routing configuration.")
        }
    }
}
