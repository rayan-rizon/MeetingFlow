import Foundation
import Combine

/// Manages user profiles, saving/loading them to UserDefaults.
@MainActor
public final class ProfileManager: ObservableObject {
    public static let shared = ProfileManager()

    private let profilesKey = "savedUserProfiles"
    private let activeProfileIDKey = "activeUserProfileID"

    @Published public private(set) var profiles: [UserProfile] = []
    @Published public private(set) var activeProfile: UserProfile

    /// Timer for debouncing profile saves during text editing
    private var saveDebounceTimer: Timer?

    /// Pending profile to save (used by debounced save)
    private var pendingProfile: UserProfile?
    
    private init() {
        var loadedProfiles: [UserProfile] = []
        
        // Load profiles from UserDefaults
        if let data = UserDefaults.standard.data(forKey: profilesKey),
           let savedProfiles = try? JSONDecoder().decode([UserProfile].self, from: data),
           !savedProfiles.isEmpty {
            loadedProfiles = savedProfiles
        } else {
            // Create a default profile if none exists
            let defaultProfile = UserProfile(profileName: "Default Profile")
            loadedProfiles = [defaultProfile]
        }
        
        self.profiles = loadedProfiles
        
        // Load active profile
        if let activeIDString = UserDefaults.standard.string(forKey: activeProfileIDKey),
           let activeID = UUID(uuidString: activeIDString),
           let foundProfile = loadedProfiles.first(where: { $0.id == activeID }) {
            self.activeProfile = foundProfile
        } else {
            self.activeProfile = loadedProfiles.first!
        }
    }
    
    // MARK: - Actions
    
    public func setActiveProfile(id: UUID) {
        if let profile = profiles.first(where: { $0.id == id }) {
            activeProfile = profile
            UserDefaults.standard.set(id.uuidString, forKey: activeProfileIDKey)
            
            // Notify ConversationContextManager
            ConversationContextManager.shared.setRole(profile.role)
        }
    }
    
    public func saveProfile(_ profile: UserProfile) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        
        if activeProfile.id == profile.id {
            activeProfile = profile // Update active profile if it was edited
            ConversationContextManager.shared.setRole(profile.role)
        }
        
        persistProfiles()
    }
    
    public func deleteProfile(id: UUID) {
        // Prevent deleting the last profile
        guard profiles.count > 1 else { return }

        profiles.removeAll { $0.id == id }

        if activeProfile.id == id {
            setActiveProfile(id: profiles.first!.id)
        }

        persistProfiles()
    }

    // MARK: - Debounced Save

    /// Debounced save for text field editing - prevents excessive saves during typing.
    /// Saves 400ms after the last call, avoiding UI freezes from rapid @Published updates.
    public func debouncedSaveProfile(_ profile: UserProfile) {
        pendingProfile = profile
        saveDebounceTimer?.invalidate()
        saveDebounceTimer = nil
        saveDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let profile = self.pendingProfile else { return }
                self.pendingProfile = nil
                self.saveDebounceTimer = nil
                self.saveProfile(profile)
            }
        }
    }

    /// Flush any pending debounced save immediately (call on view disappear)
    public func flushPendingSave() {
        saveDebounceTimer?.invalidate()
        saveDebounceTimer = nil
        if let profile = pendingProfile {
            pendingProfile = nil
            saveProfile(profile)
        }
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }
}
