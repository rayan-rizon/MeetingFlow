import Foundation
import Combine

/// Manages user profiles, saving/loading them to UserDefaults.
@MainActor
public final class ProfileManager: ObservableObject {
    public static let shared = ProfileManager()

    private let profilesKey = "savedUserProfiles"
    private let activeProfileIDKey = "activeUserProfileID"
    private var currentScopeID = LocalDataScope.signedOutScope

    @Published public private(set) var profiles: [UserProfile] = []
    @Published public private(set) var activeProfile: UserProfile

    /// Timer for debouncing profile saves during text editing
    private var saveDebounceTimer: Timer?

    /// Pending profile to save (used by debounced save)
    private var pendingProfile: UserProfile?
    
    private init() {
        let loadedProfiles = Self.loadProfiles(scopeID: currentScopeID) ?? [UserProfile(profileName: "Default Profile")]
        self.profiles = loadedProfiles
        self.activeProfile = Self.loadActiveProfile(scopeID: currentScopeID, profiles: loadedProfiles) ?? loadedProfiles.first!
    }
    
    // MARK: - Actions
    
    public func setActiveProfile(id: UUID) {
        if let profile = profiles.first(where: { $0.id == id }) {
            activeProfile = profile
            UserDefaults.standard.set(id.uuidString, forKey: activeProfileIDKey)
            ConversationContextManager.shared.invalidateSystemPromptCache()
        }
    }
    
    public func saveProfile(_ profile: UserProfile) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        
        if activeProfile.id == profile.id {
            activeProfile = profile
            ConversationContextManager.shared.invalidateSystemPromptCache()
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
        Task { await SupabaseService.shared.releaseSavedProfileSlot(profileID: id) }
    }

    /// Creates a new local profile only after the server has atomically claimed
    /// a slot for the authenticated account.
    public func createProfile(named name: String) async throws -> UserProfile {
        guard SubscriptionService.shared.canCreateProfile else {
            throw SavedProfileSlotError.limitReached
        }
        let profile = UserProfile(profileName: name)
        try await SupabaseService.shared.claimSavedProfileSlot(profileID: profile.id)
        saveProfile(profile)
        setActiveProfile(id: profile.id)
        return profile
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

    public func reload(for userID: String?) {
        flushPendingSave()

        let scopeID = LocalDataScope.scopeID(for: userID)
        guard scopeID != currentScopeID else { return }

        if let userID {
            migrateLegacyProfilesIfNeeded(to: scopeID, userID: userID)
        }

        currentScopeID = scopeID
        let loadedProfiles = Self.loadProfiles(scopeID: scopeID) ?? [UserProfile(profileName: "Default Profile")]
        profiles = loadedProfiles
        activeProfile = Self.loadActiveProfile(scopeID: scopeID, profiles: loadedProfiles) ?? loadedProfiles.first!
        ConversationContextManager.shared.invalidateSystemPromptCache()
    }

    public func wipeAllData() {
        flushPendingSave()

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: LocalDataScope.accountsDirectory())
        UserDefaults.standard.removeObject(forKey: profilesKey)
        UserDefaults.standard.removeObject(forKey: activeProfileIDKey)

        currentScopeID = LocalDataScope.signedOutScope
        profiles = [UserProfile(profileName: "Default Profile")]
        activeProfile = profiles.first!
        persistProfiles()
    }

    private func persistProfiles() {
        let directory = Self.profileDirectory(scopeID: currentScopeID)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: Self.profileFileURL(scopeID: currentScopeID), options: .atomic)
        }
        try? activeProfile.id.uuidString.write(to: Self.activeProfileFileURL(scopeID: currentScopeID), atomically: true, encoding: .utf8)
    }

    private static func profileDirectory(scopeID: String) -> URL {
        LocalDataScope.scopedDirectory(scopeID: scopeID).appendingPathComponent("profiles", isDirectory: true)
    }

    private static func profileFileURL(scopeID: String) -> URL {
        profileDirectory(scopeID: scopeID).appendingPathComponent("profiles.json")
    }

    private static func activeProfileFileURL(scopeID: String) -> URL {
        profileDirectory(scopeID: scopeID).appendingPathComponent("active_profile.txt")
    }

    private static func loadProfiles(scopeID: String) -> [UserProfile]? {
        let fileURL = profileFileURL(scopeID: scopeID)
        guard let data = try? Data(contentsOf: fileURL),
              let savedProfiles = try? JSONDecoder().decode([UserProfile].self, from: data),
              !savedProfiles.isEmpty else {
            return nil
        }
        return savedProfiles
    }

    private static func loadActiveProfile(scopeID: String, profiles: [UserProfile]) -> UserProfile? {
        guard let activeIDString = try? String(contentsOf: activeProfileFileURL(scopeID: scopeID), encoding: .utf8),
              let activeID = UUID(uuidString: activeIDString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return profiles.first(where: { $0.id == activeID })
    }

    private func migrateLegacyProfilesIfNeeded(to scopeID: String, userID: String) {
        guard scopeID == LocalDataScope.scopeID(for: userID),
              Self.loadProfiles(scopeID: scopeID) == nil else {
            return
        }

        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let savedProfiles = try? JSONDecoder().decode([UserProfile].self, from: data),
              !savedProfiles.isEmpty else {
            return
        }

        let directory = Self.profileDirectory(scopeID: scopeID)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: Self.profileFileURL(scopeID: scopeID), options: .atomic)

        if let activeIDString = UserDefaults.standard.string(forKey: activeProfileIDKey) {
            try? activeIDString.write(to: Self.activeProfileFileURL(scopeID: scopeID), atomically: true, encoding: .utf8)
        }

        UserDefaults.standard.removeObject(forKey: profilesKey)
        UserDefaults.standard.removeObject(forKey: activeProfileIDKey)
    }
}
