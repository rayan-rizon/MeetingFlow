import SwiftUI

public struct ProfileHeaderView: View {
    @ObservedObject private var profileManager = ProfileManager.shared
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingProfileMenu = false
    @State private var showingAddProfile = false
    @State private var newProfileName = ""
    @State private var profileError: String?
    @State private var isCreatingProfile = false
    
    public init() {}
    
    public var body: some View {
        HStack {
            profileInfoSection
            Spacer()
            profileActionsSection
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .popover(isPresented: $showingProfileMenu, arrowEdge: .bottom) {
            profileSelectionPopover
        }
        .popover(isPresented: $showingAddProfile) {
            addProfilePopover
        }
    }

    private var profileInfoSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Active Profile")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary.opacity(0.9))
            Text("Choose or create a profile to customize settings")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var profileActionsSection: some View {
        HStack(spacing: 8) {
            Button {
                showingProfileMenu.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text(profileManager.activeProfile.profileName)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .frame(width: 200)
            .background(profilePickerFill, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(profilePickerStroke, lineWidth: 0.8)
            }
            .accessibilityLabel("Active Profile")
            .accessibilityValue(profileManager.activeProfile.profileName)
            .accessibilityHint("Opens the profile selector")
            
            if profileManager.profiles.count > 1 {
                Button(role: .destructive) {
                    profileManager.deleteProfile(id: profileManager.activeProfile.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("Delete Active Profile")
            }

            Button {
                profileError = nil
                showingAddProfile = true
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 14))
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .help("Add New Profile")
            .disabled(!subscriptionCanAddProfile)
        }
    }

    private var profileSelectionPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Active Profile")
                .font(.headline)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

            ForEach(profileManager.profiles) { profile in
                Button {
                    profileManager.setActiveProfile(id: profile.id)
                    showingProfileMenu = false
                } label: {
                    HStack(spacing: 8) {
                        Text(profile.profileName)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        if profile.id == profileManager.activeProfile.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .frame(width: 240)
    }

    private var profilePickerFill: Color {
        colorScheme == .dark ? .white.opacity(0.12) : .black.opacity(0.07)
    }

    private var profilePickerStroke: Color {
        colorScheme == .dark ? .white.opacity(0.14) : .black.opacity(0.12)
    }

    private var addProfilePopover: some View {
        VStack(spacing: 16) {
            Text("New Profile Name")
                .font(.headline)
            
            TextField("e.g. Google SWE Meeting", text: $newProfileName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)

            if let profileError {
                Text(profileError)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 250, alignment: .leading)
            } else {
                Text(profileLimitDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            
            HStack {
                Button("Cancel") {
                    showingAddProfile = false
                    newProfileName = ""
                }
                
                Button("Create") {
                    createProfile()
                }
                .buttonStyle(.borderedProminent)
                .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty || isCreatingProfile)
            }
        }
        .padding()
    }

    private var subscriptionCanAddProfile: Bool {
        subscriptionService.canCreateProfile
    }

    private var profileLimitDescription: String {
        let limit = subscriptionService.maxProfiles
        return limit < 0
            ? "Unlimited saved profiles on Premium"
            : "\(profileManager.profiles.count) of \(limit) saved profiles used"
    }

    private func createProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isCreatingProfile = true
        profileError = nil
        Task {
            do {
                _ = try await profileManager.createProfile(named: name)
                showingAddProfile = false
                newProfileName = ""
            } catch {
                profileError = ErrorPresentation.message(for: error, fallback: "Couldn't update your profile. Try again.")
            }
            isCreatingProfile = false
        }
    }
}
