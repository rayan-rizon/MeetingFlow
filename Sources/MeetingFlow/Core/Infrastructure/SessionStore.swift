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
    
    private let fileURL: URL
    private let persistenceQueue = DispatchQueue(label: "com.meetingflow.sessionstore.persistence", qos: .utility)
    
    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let bundleID = AppConfig.bundleIdentifier
        let appDir = appSupport.appendingPathComponent(bundleID, isDirectory: true)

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
    
    public func loadSessions() {
        Task.detached(priority: .utility) { [weak self] in
            guard let self,
                  let data = try? Data(contentsOf: self.fileURL) else { return }
            do {
                let decoded = try JSONDecoder().decode([InterviewSession].self, from: data)
                // Sort by newest first
                let sorted = decoded.sorted { $0.date > $1.date }
                await MainActor.run {
                    self.sessions = sorted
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
}
