import Foundation
import Combine
import CryptoKit

/// Manages user profiles, saving/loading them to UserDefaults.
@MainActor
public final class ProfileManager: ObservableObject {
    public static let shared = ProfileManager()

    private let profilesKey = "savedUserProfiles"
    private let activeProfileIDKey = "activeUserProfileID"
    private var currentScopeID = LocalDataScope.signedOutScope
    /// The account folder the profiles (and their reference documents) live in.
    var scopeID: String { currentScopeID }
    @Published public private(set) var editGeneration = UUID()

    @Published public private(set) var profiles: [UserProfile] = []
    @Published public private(set) var activeProfile: UserProfile

    /// Timer for debouncing profile saves during text editing
    private var saveDebounceTimer: Timer?

    /// Pending profile to save (used by debounced save)
    private var pendingProfile: UserProfile?

    /// Serial queue for profile writes.
    ///
    /// `UserProfile` carries `resumeText` and `jobDescription` — full documents,
    /// not short fields — and `persistProfiles` encodes *every* profile on each
    /// save. Editing a resume fires that through the 400 ms debounce, so the
    /// main actor was doing a JSON encode plus two file writes of tens of
    /// kilobytes several times a second while the user typed. Serial, so writes
    /// land in the order they were issued and a wipe cannot be overtaken by a
    /// save queued before it.
    private let persistQueue = DispatchQueue(
        label: "com.meetingflow.profilemanager.persistence",
        qos: .utility
    )
    
    private init() {
        let stored = Self.loadProfiles(scopeID: currentScopeID)
        let loadedProfiles = stored ?? [Self.defaultProfile(scopeID: currentScopeID)]
        self.profiles = loadedProfiles
        self.activeProfile = Self.loadActiveProfile(scopeID: currentScopeID, profiles: loadedProfiles) ?? loadedProfiles.first!
        if stored == nil { persistProfiles() }
    }

    /// The profile a scope starts with when it has none saved.
    ///
    /// Its identifier is derived from the scope rather than random. The server
    /// counts saved profiles by the identifier each request carries, and a
    /// default profile that nobody had edited was never written to disk — so
    /// every launch minted a new random ID, and on a one-profile plan the
    /// second launch was refused ("Saved profile limit reached") with credits
    /// to spare. Deriving it means a re-created default is the same profile.
    nonisolated static func defaultProfile(scopeID: String) -> UserProfile {
        UserProfile(id: defaultProfileID(scopeID: scopeID), profileName: "Default Profile")
    }

    /// A name-based (version 5 layout) UUID for the scope's default profile.
    nonisolated static func defaultProfileID(scopeID: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("meetingflow.default-profile:\(scopeID)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
    
    #if DEBUG
    private var debugStashedProfile: UserProfile?

    /// QA only (`meetingflow://debug/profile`): swaps the active profile in memory
    /// and never writes it, so a live check can run against an empty profile
    /// without touching the saved ones. `nil` restores the real one.
    public func debugOverrideActiveProfile(_ profile: UserProfile?) {
        if let profile {
            if debugStashedProfile == nil { debugStashedProfile = activeProfile }
            activeProfile = profile
        } else if let original = debugStashedProfile {
            activeProfile = original
            debugStashedProfile = nil
        }
    }
    #endif

    // MARK: - Actions
    
    public func setActiveProfile(id: UUID) {
        if let profile = profiles.first(where: { $0.id == id }) {
            if activeProfile.id != id { editGeneration = UUID() }
            activeProfile = profile
            UserDefaults.standard.set(id.uuidString, forKey: activeProfileIDKey)
            ConversationContextManager.shared.invalidateSystemPromptCache()
            invalidateResponseCache(for: profile)
        }
    }
    
    /// Called only after validating the authenticated sync scope and decoding every profile.
    func applySyncedProfiles(_ incoming: [UserProfile]) {
        guard !incoming.isEmpty, incoming != profiles else { return }
        editGeneration = UUID()
        profiles = incoming
        activeProfile = incoming.first(where: { $0.id == activeProfile.id }) ?? incoming[0]
        ConversationContextManager.shared.invalidateSystemPromptCache()
        invalidateResponseCache(for: activeProfile)
        persistProfiles()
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
            invalidateResponseCache(for: profile)
        }
        
        persistProfiles()
    }
    
    public func deleteProfile(id: UUID) {
        // Prevent deleting the last profile
        guard profiles.count > 1 else { return }

        profiles.removeAll { $0.id == id }
        ReferenceDocumentStore.deleteDocuments(scopeID: currentScopeID, profileID: id)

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
    /// Publish edits immediately so the next control reads the current profile.
    /// Only persistence waits 400ms after the last edit.
    public func debouncedSaveProfile(_ profile: UserProfile) {
        if activeProfile.id == profile.id {
            activeProfile = profile
            ConversationContextManager.shared.invalidateSystemPromptCache()
        }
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

    /// Flush any pending debounced save immediately (call on view disappear).
    ///
    /// Returns only once the write has actually landed. Callers use this as a
    /// barrier before re-reading or discarding profile files, and the writes it
    /// flushes are now asynchronous, so "flushed" has to mean on disk.
    public func flushPendingSave() {
        saveDebounceTimer?.invalidate()
        saveDebounceTimer = nil
        if let profile = pendingProfile {
            pendingProfile = nil
            saveProfile(profile)
        }
        drainPendingWrites()
    }

    public func reload(for userID: String?) {
        flushPendingSave()

        let scopeID = LocalDataScope.scopeID(for: userID)
        guard scopeID != currentScopeID else { return }

        if let userID {
            migrateLegacyProfilesIfNeeded(to: scopeID, userID: userID)
        }

        editGeneration = UUID()
        currentScopeID = scopeID
        let stored = Self.loadProfiles(scopeID: scopeID)
        let loadedProfiles = stored ?? [Self.defaultProfile(scopeID: scopeID)]
        profiles = loadedProfiles
        activeProfile = Self.loadActiveProfile(scopeID: scopeID, profiles: loadedProfiles) ?? loadedProfiles.first!
        if stored == nil { persistProfiles() }
        ConversationContextManager.shared.invalidateSystemPromptCache()
        invalidateResponseCache(for: activeProfile)
    }

    public func wipeAllData() {
        // Drains queued writes first, so none of them can recreate the files
        // this is about to remove.
        flushPendingSave()

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: LocalDataScope.accountsDirectory())
        UserDefaults.standard.removeObject(forKey: profilesKey)
        UserDefaults.standard.removeObject(forKey: activeProfileIDKey)

        editGeneration = UUID()
        currentScopeID = LocalDataScope.signedOutScope
        profiles = [Self.defaultProfile(scopeID: currentScopeID)]
        activeProfile = profiles.first!
        persistProfiles()
    }

    private func persistProfiles() {
        // Snapshot on the main actor, encode and write off it. The snapshot is
        // what makes this safe: `profiles` keeps mutating while the write runs.
        let snapshot = profiles
        let activeID = activeProfile.id.uuidString
        let scopeID = currentScopeID

        persistQueue.async {
            let directory = Self.profileDirectory(scopeID: scopeID)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            if let data = try? JSONEncoder().encode(snapshot) {
                try? LocalDataProtection.write(
                    data,
                    to: Self.profileFileURL(scopeID: scopeID),
                    context: Self.profileContext(scopeID: scopeID)
                )
            }
            try? activeID.write(
                to: Self.activeProfileFileURL(scopeID: scopeID),
                atomically: true,
                encoding: .utf8
            )
        }
    }

    private func invalidateResponseCache(for profile: UserProfile) {
        Task { await ResponseCache.shared.invalidateStaleProfileEntries(currentProfile: profile) }
    }

    /// Block until every queued profile write has reached disk.
    ///
    /// The read path (`loadProfiles`) reads the files directly rather than going
    /// through this queue, so anything that is about to re-read them — a scope
    /// change, a wipe — has to drain first or it races its own pending write.
    /// Also the durability backstop: an async write is lost if the process exits
    /// before it runs, and losing an edited resume is not an acceptable trade
    /// for the main-thread time saved.
    private func drainPendingWrites() {
        persistQueue.sync {}
    }

    nonisolated private static func profileDirectory(scopeID: String) -> URL {
        LocalDataScope.scopedDirectory(scopeID: scopeID).appendingPathComponent("profiles", isDirectory: true)
    }

    nonisolated private static func profileFileURL(scopeID: String) -> URL {
        profileDirectory(scopeID: scopeID).appendingPathComponent("profiles.json")
    }

    nonisolated private static func activeProfileFileURL(scopeID: String) -> URL {
        profileDirectory(scopeID: scopeID).appendingPathComponent("active_profile.txt")
    }

    private static func loadProfiles(scopeID: String) -> [UserProfile]? {
        let fileURL = profileFileURL(scopeID: scopeID)
        guard let payload = try? Data(contentsOf: fileURL),
              let opened = try? LocalDataProtection.open(
                payload,
                context: profileContext(scopeID: scopeID)
              ),
              let savedProfiles = try? JSONDecoder().decode([UserProfile].self, from: opened.data),
              !savedProfiles.isEmpty else {
            return nil
        }
        if opened.wasPlaintext {
            try? LocalDataProtection.write(
                opened.data,
                to: fileURL,
                context: profileContext(scopeID: scopeID)
            )
        }
        return savedProfiles.map(\.retiringAnswerSwitches)
    }

    private static func loadActiveProfile(scopeID: String, profiles: [UserProfile]) -> UserProfile? {
        guard let activeIDString = try? String(contentsOf: activeProfileFileURL(scopeID: scopeID), encoding: .utf8),
              let activeID = UUID(uuidString: activeIDString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return profiles.first(where: { $0.id == activeID })
    }

    private func migrateLegacyProfilesIfNeeded(to scopeID: String, userID: String) {
        guard scopeID == LocalDataScope.scopeID(for: userID) else { return }
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let savedProfiles = try? JSONDecoder().decode([UserProfile].self, from: data),
              !savedProfiles.isEmpty else {
            return
        }

        // A scoped file may already exist (or have just been upgraded from
        // plaintext). Remove the old UserDefaults copy only after proving the
        // authoritative scoped file is encrypted and decodes successfully.
        if Self.loadProfiles(scopeID: scopeID) != nil {
            guard Self.hasVerifiedProtectedProfiles(scopeID: scopeID) else { return }
            UserDefaults.standard.removeObject(forKey: profilesKey)
            UserDefaults.standard.removeObject(forKey: activeProfileIDKey)
            return
        }

        let directory = Self.profileDirectory(scopeID: scopeID)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let fileURL = Self.profileFileURL(scopeID: scopeID)
            let context = Self.profileContext(scopeID: scopeID)
            try LocalDataProtection.write(data, to: fileURL, context: context)
            let verified = try LocalDataProtection.open(
                Data(contentsOf: fileURL),
                context: context
            )
            _ = try JSONDecoder().decode([UserProfile].self, from: verified.data)
        } catch {
            AppLogger.app.error("Failed to protect legacy profiles: \(error.localizedDescription)")
            return
        }

        if let activeIDString = UserDefaults.standard.string(forKey: activeProfileIDKey) {
            try? activeIDString.write(to: Self.activeProfileFileURL(scopeID: scopeID), atomically: true, encoding: .utf8)
        }

        UserDefaults.standard.removeObject(forKey: profilesKey)
        UserDefaults.standard.removeObject(forKey: activeProfileIDKey)
    }

    private static func hasVerifiedProtectedProfiles(scopeID: String) -> Bool {
        do {
            let payload = try Data(contentsOf: profileFileURL(scopeID: scopeID))
            let opened = try LocalDataProtection.open(
                payload,
                context: profileContext(scopeID: scopeID)
            )
            guard !opened.wasPlaintext else { return false }
            let decoded = try JSONDecoder().decode([UserProfile].self, from: opened.data)
            return !decoded.isEmpty
        } catch {
            AppLogger.app.error("Failed to verify protected profiles: \(error.localizedDescription)")
            return false
        }
    }

    nonisolated private static func profileContext(scopeID: String) -> String {
        "profiles:\(scopeID)"
    }
}
