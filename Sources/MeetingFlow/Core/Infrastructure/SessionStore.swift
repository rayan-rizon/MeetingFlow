import Foundation

/// Represents a complete, saved interview session.
public struct InterviewSession: Codable, Identifiable, Sendable, Hashable {
    public let id: UUID
    public let date: Date
    public let profileName: String
    public let turns: [ConversationTurn]
    
    // Derived properties for UI display
    public var duration: TimeInterval {
        guard let first = turns.first?.timestamp, let last = turns.last?.timestamp else { return 0 }
        return last.timeIntervalSince(first)
    }
    
    public var totalQuestions: Int {
        turns.filter { $0.speaker == .interviewer }.count
    }
}

/// Service to persist and retrieve completed interview sessions.
@MainActor
public final class SessionStore: ObservableObject {
    public static let shared = SessionStore()
    
    @Published public private(set) var sessions: [InterviewSession] = []
    
    private var fileURL: URL
    private var currentScopeID: String
    private let persistenceQueue = DispatchQueue(label: "com.meetingflow.sessionstore.persistence", qos: .utility)
    
    private init() {
        self.currentScopeID = LocalDataScope.signedOutScope
        let appDir = LocalDataScope.scopedDirectory(scopeID: currentScopeID)
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true, attributes: nil)
        self.fileURL = appDir.appendingPathComponent("sessions.json")

        // Load sessions asynchronously to avoid blocking the main thread during initialization
        Task { @MainActor in
            self.loadSessions()
        }
    }
    
    /// Triggered when an interview is finished or the session is cleared.
    public func saveSession(turns: [ConversationTurn], profileName: String) {
        guard !turns.isEmpty else { return }
        
        let session = InterviewSession(
            id: UUID(),
            date: turns.last?.timestamp ?? Date(),
            profileName: profileName,
            turns: turns
        )
        
        sessions.insert(session, at: 0)
        persist()
    }
    
    public func deleteSession(id: UUID) {
        sessions.removeAll(where: { $0.id == id })
        persist()
    }
    
    public func clearAll() {
        sessions.removeAll()
        persist()
    }

    public func reload(for userID: String?) {
        let scopeID = LocalDataScope.scopeID(for: userID)
        guard scopeID != currentScopeID else {
            loadSessions()
            return
        }

        currentScopeID = scopeID
        sessions = []

        let appDir = LocalDataScope.scopedDirectory(scopeID: scopeID)
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true, attributes: nil)
        let scopedFileURL = appDir.appendingPathComponent("sessions.json")

        migrateLegacySessionsIfNeeded(to: scopedFileURL, userID: userID)

        fileURL = scopedFileURL
        loadSessions()
    }

    public func wipeAllData() {
        sessions = []
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: LocalDataScope.accountsDirectory())
        try? fileManager.removeItem(at: LocalDataScope.legacySessionFileURL())
        let appDir = LocalDataScope.scopedDirectory(scopeID: LocalDataScope.signedOutScope)
        try? fileManager.createDirectory(at: appDir, withIntermediateDirectories: true)
        currentScopeID = LocalDataScope.signedOutScope
        fileURL = appDir.appendingPathComponent("sessions.json")
    }
    
    public func loadSessions() {
        let targetURL = fileURL
        persistenceQueue.async {
            guard let data = try? Data(contentsOf: targetURL) else { return }
            do {
                let decoded = try JSONDecoder().decode([InterviewSession].self, from: data)
                // Sort by newest first
                let sorted = decoded.sorted { $0.date > $1.date }
                DispatchQueue.main.async {
                    SessionStore.shared.sessions = sorted
                }
            } catch {
                AppLogger.app.error("Failed to decode sessions: \(error.localizedDescription)")
            }
        }
    }
    
    private func persist() {
        let snapshot = sessions
        let targetURL = fileURL

        persistenceQueue.async {
            do {
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: targetURL, options: .atomic)
            } catch {
                AppLogger.app.error("Failed to encode sessions: \(error.localizedDescription)")
            }
        }
    }

    private func migrateLegacySessionsIfNeeded(to scopedFileURL: URL, userID: String?) {
        guard userID != nil else { return }

        let fileManager = FileManager.default
        let legacyFileURL = LocalDataScope.legacySessionFileURL()
        guard fileManager.fileExists(atPath: legacyFileURL.path),
              !fileManager.fileExists(atPath: scopedFileURL.path) else {
            return
        }

        do {
            try fileManager.createDirectory(at: scopedFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: legacyFileURL, to: scopedFileURL)
            try? fileManager.removeItem(at: legacyFileURL)
        } catch {
            AppLogger.app.error("Failed to migrate legacy sessions: \(error.localizedDescription)")
        }
    }
}
