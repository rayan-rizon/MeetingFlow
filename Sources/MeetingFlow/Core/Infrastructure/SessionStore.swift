import Foundation

/// Lightweight session metadata for the session list (no turn data).
public struct SessionSummary: Codable, Identifiable, Sendable, Hashable {
    public let id: UUID
    public let date: Date
    public let profileName: String
    public let turnCount: Int
    public let questionCount: Int
    public let durationSeconds: TimeInterval
}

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

    /// Create a lightweight summary (no turn data) for the session list.
    public var summary: SessionSummary {
        SessionSummary(
            id: id,
            date: date,
            profileName: profileName,
            turnCount: turns.count,
            questionCount: totalQuestions,
            durationSeconds: duration
        )
    }
}

/// Service to persist and retrieve completed interview sessions.
/// Uses per-session files with a lightweight index for fast startup.
@MainActor
public final class SessionStore: ObservableObject {
    public static let shared = SessionStore()

    /// Session summaries for the list UI (loaded at startup, no turn data).
    @Published public private(set) var summaries: [SessionSummary] = []

    /// Legacy: full sessions array for backwards compatibility.
    /// Only populated after `loadSessions()` for code that still reads `sessions`.
    @Published public private(set) var sessions: [InterviewSession] = []

    private var sessionsDir: URL
    private var indexURL: URL
    private var legacyFileURL: URL
    private var currentScopeID: String
    private let persistenceQueue = DispatchQueue(label: "com.meetingflow.sessionstore.persistence", qos: .utility)

    private init() {
        self.currentScopeID = LocalDataScope.signedOutScope
        let appDir = LocalDataScope.scopedDirectory(scopeID: currentScopeID)
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true, attributes: nil)
        self.sessionsDir = appDir.appendingPathComponent("sessions", isDirectory: true)
        self.indexURL = appDir.appendingPathComponent("session_index.json")
        self.legacyFileURL = appDir.appendingPathComponent("sessions.json")

        Task { @MainActor in
            self.loadIndex()
        }
    }

    // MARK: - Public API

    /// Save a completed interview session.
    public func saveSession(turns: [ConversationTurn], profileName: String) {
        guard !turns.isEmpty else { return }

        let session = InterviewSession(
            id: UUID(),
            date: turns.last?.timestamp ?? Date(),
            profileName: profileName,
            turns: turns
        )

        summaries.insert(session.summary, at: 0)
        sessions.insert(session, at: 0)
        persistSession(session)
        persistIndex()
    }

    /// Load the full session data on demand (for viewing a specific session).
    public func loadFullSession(id: UUID) -> InterviewSession? {
        // Check if already loaded
        if let existing = sessions.first(where: { $0.id == id }) {
            return existing
        }
        // Load from individual file
        let fileURL = sessionsDir.appendingPathComponent("\(id.uuidString).json")
        guard let data = try? Data(contentsOf: fileURL),
              let session = try? JSONDecoder().decode(InterviewSession.self, from: data) else {
            return nil
        }
        return session
    }

    public func deleteSession(id: UUID) {
        summaries.removeAll(where: { $0.id == id })
        sessions.removeAll(where: { $0.id == id })
        // Remove individual file
        let fileURL = sessionsDir.appendingPathComponent("\(id.uuidString).json")
        try? FileManager.default.removeItem(at: fileURL)
        persistIndex()
    }

    public func clearAll() {
        summaries.removeAll()
        sessions.removeAll()
        try? FileManager.default.removeItem(at: sessionsDir)
        try? FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        persistIndex()
    }

    public func reload(for userID: String?) {
        let scopeID = LocalDataScope.scopeID(for: userID)
        guard scopeID != currentScopeID else {
            loadIndex()
            return
        }

        currentScopeID = scopeID
        summaries = []
        sessions = []

        let appDir = LocalDataScope.scopedDirectory(scopeID: scopeID)
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true, attributes: nil)
        sessionsDir = appDir.appendingPathComponent("sessions", isDirectory: true)
        indexURL = appDir.appendingPathComponent("session_index.json")
        legacyFileURL = appDir.appendingPathComponent("sessions.json")

        migrateLegacyIfNeeded(userID: userID)
        loadIndex()
    }

    public func wipeAllData() {
        summaries = []
        sessions = []
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: LocalDataScope.accountsDirectory())
        try? fileManager.removeItem(at: LocalDataScope.legacySessionFileURL())
        let appDir = LocalDataScope.scopedDirectory(scopeID: LocalDataScope.signedOutScope)
        try? fileManager.createDirectory(at: appDir, withIntermediateDirectories: true)
        currentScopeID = LocalDataScope.signedOutScope
        sessionsDir = appDir.appendingPathComponent("sessions", isDirectory: true)
        indexURL = appDir.appendingPathComponent("session_index.json")
        legacyFileURL = appDir.appendingPathComponent("sessions.json")
    }

    /// Legacy compatibility: loads all sessions fully (used by existing code that reads `sessions`).
    public func loadSessions() {
        loadIndex()
    }

    // MARK: - Index-Based Loading

    private func loadIndex() {
        let targetIndexURL = indexURL
        let targetSessionsDir = sessionsDir
        let targetLegacyURL = legacyFileURL

        persistenceQueue.async {
            // Try loading index first
            if let data = try? Data(contentsOf: targetIndexURL),
               let decoded = try? JSONDecoder().decode([SessionSummary].self, from: data) {
                let sorted = decoded.sorted { $0.date > $1.date }
                DispatchQueue.main.async {
                    SessionStore.shared.summaries = sorted
                }
                return
            }

            // Fallback: try loading legacy monolithic file and migrate
            guard let data = try? Data(contentsOf: targetLegacyURL),
                  let decoded = try? JSONDecoder().decode([InterviewSession].self, from: data) else {
                return
            }

            let sorted = decoded.sorted { $0.date > $1.date }
            let sums = sorted.map(\.summary)

            // Migrate: write individual files + index
            try? FileManager.default.createDirectory(at: targetSessionsDir, withIntermediateDirectories: true)
            for session in sorted {
                let fileURL = targetSessionsDir.appendingPathComponent("\(session.id.uuidString).json")
                if let sessionData = try? JSONEncoder().encode(session) {
                    try? sessionData.write(to: fileURL, options: .atomic)
                }
            }
            if let indexData = try? JSONEncoder().encode(sums) {
                try? indexData.write(to: targetIndexURL, options: .atomic)
            }
            // Remove legacy file after successful migration
            try? FileManager.default.removeItem(at: targetLegacyURL)

            DispatchQueue.main.async {
                SessionStore.shared.summaries = sums
                SessionStore.shared.sessions = sorted
            }
        }
    }

    // MARK: - Persistence

    private func persistSession(_ session: InterviewSession) {
        let targetDir = sessionsDir
        let snapshot = session
        persistenceQueue.async {
            do {
                try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
                let fileURL = targetDir.appendingPathComponent("\(snapshot.id.uuidString).json")
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: fileURL, options: .atomic)
            } catch {
                AppLogger.app.error("Failed to persist session: \(error.localizedDescription)")
            }
        }
    }

    private func persistIndex() {
        let snapshot = summaries
        let targetURL = indexURL
        persistenceQueue.async {
            do {
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: targetURL, options: .atomic)
            } catch {
                AppLogger.app.error("Failed to persist session index: \(error.localizedDescription)")
            }
        }
    }

    private func migrateLegacyIfNeeded(userID: String?) {
        guard userID != nil else { return }

        let fileManager = FileManager.default
        let globalLegacy = LocalDataScope.legacySessionFileURL()
        guard fileManager.fileExists(atPath: globalLegacy.path),
              !fileManager.fileExists(atPath: indexURL.path) else {
            return
        }

        do {
            try fileManager.createDirectory(at: legacyFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: globalLegacy, to: legacyFileURL)
            try? fileManager.removeItem(at: globalLegacy)
        } catch {
            AppLogger.app.error("Failed to migrate legacy sessions: \(error.localizedDescription)")
        }
    }
}
