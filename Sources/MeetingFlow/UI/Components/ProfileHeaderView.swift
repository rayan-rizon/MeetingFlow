import SwiftUI

/// Profile actions requested from outside Settings (the control bar's profile
/// popover). A flag rather than a notification: Settings may not exist yet
/// when the request is made, and the header picks it up when it appears.
@MainActor
final class ProfileUIRequests: ObservableObject {
    static let shared = ProfileUIRequests()
    @Published var wantsNewProfile = false
}

public struct ProfileHeaderView: View {
    @ObservedObject private var profileManager = ProfileManager.shared
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingProfileMenu = false
    @State private var showingActionsMenu = false
    @State private var hoveredControl: HeaderControl?
    @State private var showingAddProfile = false
    @State private var newProfileName = ""
    @State private var profileError: String?
    @State private var isCreatingProfile = false
    @State private var isRenaming = false
    @State private var confirmingDelete = false
    @ObservedObject private var requests = ProfileUIRequests.shared
    
    public init() {}
    
    public var body: some View {
        HStack {
            profileInfoSection
            Spacer()
            profileActionsSection
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .confirmationDialog(
            "Delete “\(profileManager.activeProfile.profileName)”?",
            isPresented: $confirmingDelete
        ) {
            Button("Delete Profile", role: .destructive) {
                profileManager.deleteProfile(id: profileManager.activeProfile.id)
            }
        } message: {
            Text("Its job details, résumé and answer settings are removed. Meetings already saved stay in History.")
        }
        .onAppear(perform: consumeRequests)
        .onChange(of: requests.wantsNewProfile) { _, _ in consumeRequests() }
    }

    private func consumeRequests() {
        guard requests.wantsNewProfile else { return }
        requests.wantsNewProfile = false
        guard subscriptionCanAddProfile else { return }
        beginCreate()
    }

    private func beginCreate() {
        profileError = nil
        isRenaming = false
        newProfileName = ""
        showingAddProfile = true
    }

    private func beginRename() {
        profileError = nil
        isRenaming = true
        newProfileName = profileManager.activeProfile.profileName
        showingAddProfile = true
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
                .padding(.horizontal, PillChrome.horizontalPadding)
                .padding(.vertical, PillChrome.verticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                // The Spacer between name and chevron is not hit-testable in a
                // plain button, so clicks on the empty part of the pill did
                // nothing. The shape makes the whole capsule the target.
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .frame(width: 200)
            .background(profilePickerFill, in: Capsule())
            .overlay {
                Capsule()
                    .fill(hoverTint(for: .picker))
                    .allowsHitTesting(false)
            }
            .overlay {
                Capsule()
                    .stroke(profilePickerStroke, lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .onHover { hoveredControl = $0 ? .picker : (hoveredControl == .picker ? nil : hoveredControl) }
            .accessibilityLabel("Active Profile")
            .accessibilityValue(profileManager.activeProfile.profileName)
            .accessibilityHint("Opens the profile selector")
            .help(profileManager.activeProfile.profileName)
            // Anchored to the control it opens from. On the whole header the
            // arrow pointed at the middle of the row, nowhere near the picker.
            .popover(isPresented: $showingProfileMenu, arrowEdge: .bottom) {
                profileSelectionPopover
                    .followsStealthMode()
            }
            
            // Rename and delete live together behind one chip. A plain button
            // with a popover, because `Menu` drops the chip's background and
            // left only bare dots.
            Button {
                showingActionsMenu.toggle()
            } label: {
                iconChip("ellipsis", control: .actions)
            }
            .buttonStyle(.plain)
            .help("Rename or delete this profile")
            .accessibilityLabel("Profile actions")
            .popover(isPresented: $showingActionsMenu, arrowEdge: .bottom) {
                profileActionsPopover
                    .followsStealthMode()
            }

            Button(action: beginCreate) {
                iconChip("plus", control: .add)
            }
            .buttonStyle(.plain)
            .help("Add New Profile")
            .disabled(!subscriptionCanAddProfile)
            .opacity(subscriptionCanAddProfile ? 1 : 0.45)
        }
        .popover(isPresented: $showingAddProfile) {
            addProfilePopover
                .followsStealthMode()
        }
    }

    /// The picker's height and chrome, as a circle: the two icon controls and
    /// the picker read as one row of the same size.
    private func iconChip(_ symbol: String, control: HeaderControl) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: Self.chipSize, height: Self.chipSize)
            .background(profilePickerFill, in: Circle())
            .overlay { Circle().fill(hoverTint(for: control)) }
            .overlay { Circle().stroke(profilePickerStroke, lineWidth: 0.8) }
            .contentShape(Circle())
            .onHover { hoveredControl = $0 ? control : (hoveredControl == control ? nil : hoveredControl) }
    }

    private enum HeaderControl { case picker, actions, add }

    private func hoverTint(for control: HeaderControl) -> Color {
        guard hoveredControl == control else { return .clear }
        return Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)
    }

    private var profileActionsPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            actionRow("Rename", symbol: "pencil") {
                showingActionsMenu = false
                // Let this popover dismiss before the rename one anchors.
                DispatchQueue.main.async { beginRename() }
            }
            Divider().padding(.vertical, 2)
            actionRow(
                "Delete Profile",
                symbol: "trash",
                role: .destructive,
                enabled: profileManager.profiles.count > 1
            ) {
                showingActionsMenu = false
                DispatchQueue.main.async { confirmingDelete = true }
            }
        }
        .padding(6)
        .frame(width: 190)
    }

    private func actionRow(
        _ title: String,
        symbol: String,
        role: ButtonRole? = nil,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? Color.red : Color.primary)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    /// `PillChrome`'s 13pt label plus its 6pt vertical padding on each side.
    private static let chipSize: CGFloat = 28

    private var profileSelectionPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Active Profile")
                .font(.headline)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(profileManager.profiles) { profile in
                        Button {
                            profileManager.setActiveProfile(id: profile.id)
                            showingProfileMenu = false
                        } label: {
                            HStack(spacing: 8) {
                                Text(profile.profileName)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .help(profile.profileName)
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
            }
            .frame(maxHeight: 280)
        }
        .padding(8)
        .frame(width: 240)
    }

    // Shared with every other pill so they cannot drift apart.
    private var profilePickerFill: Color { PillChrome.fill(colorScheme) }

    private var profilePickerStroke: Color { PillChrome.stroke(colorScheme) }

    private var addProfilePopover: some View {
        VStack(spacing: 16) {
            Text(isRenaming ? "Rename Profile" : "New Profile Name")
                .font(.headline)
            
            TextField("e.g. Google SWE Meeting", text: $newProfileName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 250)
                .onChange(of: newProfileName) { _, newValue in
                    if newValue.count > 50 {
                        newProfileName = String(newValue.prefix(50))
                    }
                }

            if let profileError {
                Text(profileError)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 250, alignment: .leading)
            } else if !isRenaming {
                Text(profileLimitDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            
            HStack {
                Button("Cancel") {
                    showingAddProfile = false
                    newProfileName = ""
                }
                
                Button(isRenaming ? "Save" : "Create") {
                    isRenaming ? renameProfile() : createProfile()
                }
                .keyboardShortcut(.defaultAction)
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

    private func renameProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var profile = profileManager.activeProfile
        profile.profileName = name
        profileManager.saveProfile(profile)
        showingAddProfile = false
        newProfileName = ""
        isRenaming = false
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
