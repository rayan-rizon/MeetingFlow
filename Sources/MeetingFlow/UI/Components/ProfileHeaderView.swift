import SwiftUI

public struct ProfileHeaderView: View {
    @ObservedObject private var profileManager = ProfileManager.shared
    @State private var showingAddProfile = false
    @State private var newProfileName = ""
    @State private var isHoveringAdd = false
    @State private var isHoveringDelete = false
    
    public init() {}
    
    public var body: some View {
        HStack {
            profileInfoSection
            Spacer()
            profileActionsSection
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 12)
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
            Picker("", selection: Binding(
                get: { profileManager.activeProfile.id },
                set: { profileManager.setActiveProfile(id: $0) }
            )) {
                ForEach(profileManager.profiles) { profile in
                    Text(profile.profileName).tag(profile.id)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.large)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .frame(width: 180)
            
            if profileManager.profiles.count > 1 {
                Button(role: .destructive) {
                    profileManager.deleteProfile(id: profileManager.activeProfile.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.05))
                .clipShape(Circle())
                .help("Delete Active Profile")
            }

            Button {
                showingAddProfile = true
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.statusInfo)
            }
            .buttonStyle(.plain)
            .frame(width: 24, height: 24)
            .help("Add New Profile")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
    }

    private var addProfilePopover: some View {
        VStack(spacing: 16) {
            Text("New Profile Name")
                .font(.headline)
            
            TextField("e.g. Google SWE Meeting", text: $newProfileName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
            
            HStack {
                Button("Cancel") {
                    showingAddProfile = false
                    newProfileName = ""
                }
                
                Button("Create") {
                    let newProfile = UserProfile(profileName: newProfileName)
                    profileManager.saveProfile(newProfile)
                    profileManager.setActiveProfile(id: newProfile.id)
                    showingAddProfile = false
                    newProfileName = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding()
    }
}
