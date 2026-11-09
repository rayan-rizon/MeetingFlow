import Foundation

/// Lightweight session metadata for the session list (no turn data).
public struct SessionSummary: Codable, Identifiable, Sendable, Hashable {
    public let id: UUID
    public let date: Date
    public let profileName: String
    public let turnCount: Int
    public let questionCount: Int
    public let durationSeconds: TimeInterval
    public let hasReport: Bool
    /// The notes' title when notes exist, else the meeting's first question,
    /// shortened — something to tell sessions apart by. Nil for sessions saved
    /// before titles existed.
    public let title: String?
    /// Nil for sessions saved before the type was recorded; those were
    /// interviews, the only mode at the time.
    public let meetingType: MeetingType?
    public let hasNotes: Bool
    /// The company the meeting was with (the interview's target, or the other party's),
    /// so an untitled meeting can still say who it was with. Nil for older sessions.
    public let company: String?

    public init(id: UUID, date: Date, profileName: String, turnCount: Int, questionCount: Int, durationSeconds: TimeInterval, hasReport: Bool = false, title: String? = nil, meetingType: MeetingType? = nil, hasNotes: Bool = false, company: String? = nil) {
        self.id = id
        self.date = date
        self.profileName = profileName
        self.turnCount = turnCount
        self.questionCount = questionCount
        self.durationSeconds = durationSeconds
        self.hasReport = hasReport
        self.title = title
        self.meetingType = meetingType
        self.hasNotes = hasNotes
        self.company = company
    }

    public var isInterview: Bool { meetingType == nil || meetingType == .interview }

    /// The notes' title, when notes exist. A title saved before notes were required (the
    /// meeting's first sentence) is not a topic and is not shown.
    public var hasTopicTitle: Bool { hasNotes && !(title ?? "").isEmpty }

    /// "Client call · Acme": the kind of meeting and who it was with.
    public var contextLine: String { MeetingTitle.context(type: meetingType, company: company) }

    /// What the session list shows: what the meeting was about once there are notes,
    /// else its kind and company. Never the first thing said: "Hello, can you hear me?"
    /// named too many meetings.
    public var displayTitle: String {
        if hasTopicTitle, let title { return title }
        return contextLine
    }

    // Backward-compatible decoding (existing index files lack hasReport)
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        profileName = try container.decode(String.self, forKey: .profileName)
        turnCount = try container.decode(Int.self, forKey: .turnCount)
        questionCount = try container.decode(Int.self, forKey: .questionCount)
        durationSeconds = try container.decode(TimeInterval.self, forKey: .durationSeconds)
        hasReport = (try? container.decode(Bool.self, forKey: .hasReport)) ?? false
        title = try? container.decode(String.self, forKey: .title)
        meetingType = try? container.decode(MeetingType.self, forKey: .meetingType)
        hasNotes = (try? container.decode(Bool.self, forKey: .hasNotes)) ?? false
        company = try? container.decode(String.self, forKey: .company)
    }
}

/// A meeting the user deleted, kept for `SessionStore.recentlyDeletedDays`
/// so a slip of the Delete key is never permanent.
public struct DeletedSession: Codable, Identifiable, Sendable, Hashable {
    public let summary: SessionSummary
    public let deletedAt: Date
    public var id: UUID { summary.id }

    public init(summary: SessionSummary, deletedAt: Date) {
        self.summary = summary
        self.deletedAt = deletedAt
    }

    /// Whole days left before it is erased; 0 on its last day.
    public func daysLeft(now: Date = Date()) -> Int {
        let expiry = deletedAt.addingTimeInterval(TimeInterval(SessionStore.recentlyDeletedDays) * 86_400)
        return max(0, Int(expiry.timeIntervalSince(now) / 86_400))
    }

    public func isExpired(now: Date = Date()) -> Bool {
        now.timeIntervalSince(deletedAt) >= TimeInterval(SessionStore.recentlyDeletedDays) * 86_400
    }
}

/// Represents a complete, saved interview session.
public struct InterviewSession: Codable, Identifiable, Sendable, Hashable {
    public let id: UUID
    public let date: Date
    public let profileName: String
    public let turns: [ConversationTurn]
    public let report: MeetingReport?
    /// Who the meeting was with; see `SessionSummary.company`.
    public let company: String?

    public init(id: UUID = UUID(), date: Date = Date(), profileName: String, turns: [ConversationTurn], report: MeetingReport? = nil, company: String? = nil) {
        self.id = id
        self.date = date
        self.profileName = profileName
        self.turns = turns
        self.report = report
        self.company = company
    }

    // Backward-compatible decoding (existing session files lack report)
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        profileName = try container.decode(String.self, forKey: .profileName)
        turns = try container.decode([ConversationTurn].self, forKey: .turns)
        report = try? container.decode(MeetingReport.self, forKey: .report)
        company = try? container.decode(String.self, forKey: .company)
    }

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
            durationSeconds: duration,
            hasReport: report != nil,
            title: report?.recap?.title,
            meetingType: report?.meetingType,
            hasNotes: report?.recap?.hasContent == true,
            company: company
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

    @Published public private(set) var persistenceError: String?
    /// Deleted meetings, newest deletion first. Their files stay on disk,
    /// sealed as before, until they expire or are erased.
    @Published public private(set) var recentlyDeleted: [DeletedSession] = []
    public nonisolated static let recentlyDeletedDays = 30
    private var failedWrites: [UUID: InterviewSession] = [:]
    private var indexWriteFailed = false

    public func retryFailedWrites() {
        for session in failedWrites.values { persistSession(session) }
        persistIndex()
    }

    private let writeProtectedData: @Sendable (Data, URL, String) throws -> Void
    private var sessionsDir: URL
    private var indexURL: URL
    private var deletedIndexURL: URL { indexURL.deletingLastPathComponent().appendingPathComponent("deleted_index.json") }
    private var legacyFileURL: URL
    private var currentScopeID: String
    private let persistenceQueue = DispatchQueue(label: "com.meetingflow.sessionstore.persistence", qos: .utility)

    /// Injectable disk boundary for deterministic recovery tests; production always seals data.
    init(storageDirectory: URL, writer: @escaping @Sendable (Data, URL, String) throws -> Void) {
        self.currentScopeID = LocalDataScope.signedOutScope
        self.sessionsDir = storageDirectory.appendingPathComponent("sessions", isDirectory: true)
        self.indexURL = storageDirectory.appendingPathComponent("session_index.json")
        self.legacyFileURL = storageDirectory.appendingPathComponent("sessions.json")
        self.writeProtectedData = writer
    }

    private init() {
        self.writeProtectedData = { data, url, context in try LocalDataProtection.write(data, to: url, context: context) }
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

    /// Save a completed interview session, optionally including the post-meeting report.
    ///
    /// A resumed meeting passes the id it continues: the saved copy replaces that meeting,
    /// so history shows one meeting with the whole transcript, not two.
    public func saveSession(turns: [ConversationTurn], profileName: String, report: MeetingReport? = nil, company: String? = nil, replacing id: UUID? = nil) {
        guard !turns.isEmpty else { return }
        if let id {
            summaries.removeAll { $0.id == id }
            sessions.removeAll { $0.id == id }
        }

        let session = InterviewSession(
            id: id ?? UUID(),
            date: turns.last?.timestamp ?? Date(),
            profileName: profileName,
            turns: turns,
            report: report,
            company: company
        )

        summaries.insert(session.summary, at: 0)
        sessions.insert(session, at: 0)
        persistSession(session)
        persistIndex()
    }

    /// Patch only an existing report. Never resurrect a deleted or signed-out session.
    public func updateReport(_ report: MeetingReport) {
        guard let index = sessions.firstIndex(where: { $0.report?.id == report.id }) else { return }
        let old = sessions[index]
        let updated = InterviewSession(id: old.id, date: old.date, profileName: old.profileName, turns: old.turns, report: report, company: old.company)
        sessions[index] = updated
        persistSession(updated)
        // New notes bring a title and the notes badge; keep the list in step.
        if let row = summaries.firstIndex(where: { $0.id == updated.id }), summaries[row] != updated.summary {
            summaries[row] = updated.summary
            persistIndex()
        }
    }

    /// User corrections patch existing account-scoped history only.
    @discardableResult
    public func nameSpeaker(sessionID: UUID, turnID: UUID, name: String, allMatchingVoice: Bool) -> [ConversationTurn]? {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let selected = sessions[index].turns.first(where: { $0.id == turnID }), selected.speaker != .ai else { return nil }
        let old = sessions[index]
        var turns = old.turns
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        for i in turns.indices where turns[i].id == turnID || (allMatchingVoice && selected.speakerIdentityID != nil && turns[i].speakerIdentityID == selected.speakerIdentityID) {
            turns[i].speakerName = clean.isEmpty ? nil : clean
            turns[i].speakerNameAppliesToVoice = allMatchingVoice
        }
        let updated = InterviewSession(id: old.id, date: old.date, profileName: old.profileName, turns: turns, report: old.report, company: old.company)
        sessions[index] = updated
        persistSession(updated)
        return turns
    }

    /// Block until every queued session write has reached disk.
    ///
    /// `saveSession` returns as soon as the encode is queued, so a meeting that
    /// ends with the user immediately quitting could be lost: the process exits
    /// while the write is still sitting on `persistenceQueue`. Called from
    /// `applicationWillTerminate`.
    public func flushPendingWrites() {
        persistenceQueue.sync {}
    }

    /// Load the full session data on demand (for viewing a specific session).
    ///
    /// The read and JSON decode run on `persistenceQueue`, not the main actor.
    /// A session holds every turn of a meeting, so decoding a long one is tens
    /// of milliseconds of work that used to land on whichever run loop tick the
    /// user clicked in — a visible stall in the history list, and on the same
    /// queue as the writes, so it also cannot race a pending save.
    public func loadFullSession(id: UUID) async -> InterviewSession? {
        // Already in memory: no I/O needed.
        if let existing = sessions.first(where: { $0.id == id }) {
            return existing
        }

        let fileURL = sessionsDir.appendingPathComponent("\(id.uuidString).json")
        let expectedScopeID = currentScopeID
        let context = Self.sessionContext(scopeID: expectedScopeID, id: id)
        let loaded: InterviewSession? = await withCheckedContinuation { continuation in
            persistenceQueue.async {
                guard let payload = try? Data(contentsOf: fileURL),
                      let opened = try? LocalDataProtection.open(payload, context: context),
                      let session = try? JSONDecoder().decode(InterviewSession.self, from: opened.data) else {
                    continuation.resume(returning: nil)
                    return
                }
                if opened.wasPlaintext {
                    try? LocalDataProtection.write(opened.data, to: fileURL, context: context)
                }
                continuation.resume(returning: session)
            }
        }
        // Disk reads resume after account switches or deletion. Never attach stale
        // data to the new account or resurrect a deleted meeting.
        guard currentScopeID == expectedScopeID, summaries.contains(where: { $0.id == id }),
              let loaded else { return nil }
        if let current = sessions.first(where: { $0.id == id }) { return current }
        // Saved-report edits use this cache as their existence and ownership guard.
        sessions.append(loaded)
        // Index rows written by older builds lack the type, notes badge and
        // notes title. Opening a meeting brings its row up to date.
        if let row = summaries.firstIndex(where: { $0.id == id }), summaries[row] != loaded.summary {
            summaries[row] = loaded.summary
            persistIndex()
        }
        return loaded
    }

    /// Reads a meeting for the search index without keeping it in memory:
    /// `loadFullSession` caches every meeting it opens, and indexing reads
    /// them all.
    public func readSessionForIndexing(id: UUID) async -> InterviewSession? {
        if let existing = sessions.first(where: { $0.id == id }) { return existing }
        let fileURL = sessionsDir.appendingPathComponent("\(id.uuidString).json")
        let expectedScopeID = currentScopeID
        let context = Self.sessionContext(scopeID: expectedScopeID, id: id)
        let loaded: InterviewSession? = await withCheckedContinuation { continuation in
            persistenceQueue.async {
                guard let payload = try? Data(contentsOf: fileURL),
                      let opened = try? LocalDataProtection.open(payload, context: context),
                      let session = try? JSONDecoder().decode(InterviewSession.self, from: opened.data) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: session)
            }
        }
        guard currentScopeID == expectedScopeID, summaries.contains(where: { $0.id == id }) else { return nil }
        return loaded
    }

    public func deleteSession(id: UUID) {
        failedWrites.removeValue(forKey: id)
        summaries.removeAll(where: { $0.id == id })
        sessions.removeAll(where: { $0.id == id })
        // Deleted on `persistenceQueue`, not inline. Writes go through that
        // queue, so deleting on the main actor raced them: a `saveSession` still
        // queued would recreate the file *after* the delete removed it, and the
        // session came back on next launch. Sharing the queue makes the two
        // strictly ordered, and takes the file I/O off the main thread as well.
        let fileURL = sessionsDir.appendingPathComponent("\(id.uuidString).json")
        persistenceQueue.async {
            try? FileManager.default.removeItem(at: fileURL)
        }
        persistIndex()
    }

    /// What the Delete key and "Delete Meeting" do: the meeting leaves the
    /// list but can be restored for `recentlyDeletedDays`.
    public func moveToRecentlyDeleted(id: UUID, now: Date = Date()) {
        guard let summary = summaries.first(where: { $0.id == id }) else { return }
        failedWrites.removeValue(forKey: id)
        summaries.removeAll(where: { $0.id == id })
        sessions.removeAll(where: { $0.id == id })
        recentlyDeleted.removeAll(where: { $0.id == id })
        recentlyDeleted.insert(DeletedSession(summary: summary, deletedAt: now), at: 0)
        persistIndex()
        persistDeletedIndex()
    }

    public func restoreDeleted(id: UUID) {
        guard let entry = recentlyDeleted.first(where: { $0.id == id }) else { return }
        recentlyDeleted.removeAll(where: { $0.id == id })
        summaries.append(entry.summary)
        summaries.sort { $0.date > $1.date }
        persistIndex()
        persistDeletedIndex()
    }

    /// Erase one deleted meeting now. Its transcript file is removed.
    public func eraseDeleted(id: UUID) {
        guard recentlyDeleted.contains(where: { $0.id == id }) else { return }
        recentlyDeleted.removeAll(where: { $0.id == id })
        removeSessionFile(id: id)
        persistDeletedIndex()
    }

    public func emptyRecentlyDeleted() {
        let ids = recentlyDeleted.map(\.id)
        recentlyDeleted.removeAll()
        ids.forEach(removeSessionFile(id:))
        persistDeletedIndex()
    }

    private func removeSessionFile(id: UUID) {
        let fileURL = sessionsDir.appendingPathComponent("\(id.uuidString).json")
        persistenceQueue.async { try? FileManager.default.removeItem(at: fileURL) }
    }

    public func clearAll() {
        failedWrites.removeAll()
        summaries.removeAll()
        sessions.removeAll()
        recentlyDeleted.removeAll()
        persistDeletedIndex()
        // Same ordering requirement as `deleteSession`, and more acute: this
        // removes the whole directory, which an in-flight `persistSession`
        // would otherwise recreate underneath it.
        let targetDir = sessionsDir
        persistenceQueue.async {
            try? FileManager.default.removeItem(at: targetDir)
            try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }
        persistIndex()
    }

    public func reload(for userID: String?) {
        let scopeID = LocalDataScope.scopeID(for: userID)
        guard scopeID != currentScopeID else {
            loadIndex()
            return
        }

        failedWrites.removeAll()
        persistenceError = nil
        indexWriteFailed = false
        currentScopeID = scopeID
        summaries = []
        sessions = []
        recentlyDeleted = []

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
        recentlyDeleted = []
        let appDir = LocalDataScope.scopedDirectory(scopeID: LocalDataScope.signedOutScope)
        // Persisted writes and destructive removal share one FIFO queue. A save
        // queued before this call therefore cannot recreate wiped session data.
        persistenceQueue.async {
            let fileManager = FileManager.default
            try? fileManager.removeItem(at: LocalDataScope.accountsDirectory())
            try? fileManager.removeItem(at: LocalDataScope.legacySessionFileURL())
            try? fileManager.createDirectory(at: appDir, withIntermediateDirectories: true)
        }
        failedWrites.removeAll()
        persistenceError = nil
        indexWriteFailed = false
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
        loadDeletedIndex()
        let targetIndexURL = indexURL
        let targetSessionsDir = sessionsDir
        let targetLegacyURL = legacyFileURL
        let expectedScopeID = currentScopeID

        persistenceQueue.async {
            Self.protectSessionFiles(
                in: targetSessionsDir,
                scopeID: expectedScopeID
            )

            // Try loading index first. If a legacy monolith is still present,
            // continue into the verified merge path instead of returning and
            // leaving its plaintext transcript copy behind forever.
            let indexContext = Self.indexContext(scopeID: expectedScopeID)
            var existingSummaries: [SessionSummary]?
            if let payload = try? Data(contentsOf: targetIndexURL),
               let opened = try? LocalDataProtection.open(payload, context: indexContext),
               let decoded = try? JSONDecoder().decode([SessionSummary].self, from: opened.data) {
                if opened.wasPlaintext {
                    try? LocalDataProtection.write(opened.data, to: targetIndexURL, context: indexContext)
                }
                let sorted = decoded.sorted { $0.date > $1.date }
                existingSummaries = sorted
                if !FileManager.default.fileExists(atPath: targetLegacyURL.path) {
                    DispatchQueue.main.async {
                        guard SessionStore.shared.currentScopeID == expectedScopeID else { return }
                        SessionStore.shared.summaries = sorted
                    }
                    return
                }
            }

            // Fallback: try loading legacy monolithic file and migrate
            guard let payload = try? Data(contentsOf: targetLegacyURL),
                  let opened = try? LocalDataProtection.open(
                      payload,
                      context: Self.legacyContext(scopeID: expectedScopeID)
                  ),
                  let decoded = try? JSONDecoder().decode([InterviewSession].self, from: opened.data) else {
                if let existingSummaries {
                    DispatchQueue.main.async {
                        guard SessionStore.shared.currentScopeID == expectedScopeID else { return }
                        SessionStore.shared.summaries = existingSummaries
                    }
                }
                return
            }

            let sorted = decoded.sorted { $0.date > $1.date }
            var summariesByID: [UUID: SessionSummary] = [:]
            for summary in existingSummaries ?? [] {
                summariesByID[summary.id] = summary
            }
            for summary in sorted.map(\.summary) where summariesByID[summary.id] == nil {
                summariesByID[summary.id] = summary
            }
            let sums = summariesByID.values.sorted { $0.date > $1.date }

            // Migrate only when every protected destination can be written and
            // read back. The plaintext legacy file remains the recovery copy
            // if any step fails.
            do {
                try FileManager.default.createDirectory(at: targetSessionsDir, withIntermediateDirectories: true)
                for session in sorted {
                    let fileURL = targetSessionsDir.appendingPathComponent("\(session.id.uuidString).json")
                    let context = Self.sessionContext(scopeID: expectedScopeID, id: session.id)
                    if let existing = try? Data(contentsOf: fileURL),
                       let openedExisting = try? LocalDataProtection.open(existing, context: context),
                       !openedExisting.wasPlaintext,
                       (try? JSONDecoder().decode(InterviewSession.self, from: openedExisting.data)) != nil {
                        continue
                    }
                    let sessionData = try JSONEncoder().encode(session)
                    try LocalDataProtection.write(
                        sessionData,
                        to: fileURL,
                        context: context
                    )
                    let verified = try LocalDataProtection.open(
                        Data(contentsOf: fileURL),
                        context: context
                    )
                    _ = try JSONDecoder().decode(InterviewSession.self, from: verified.data)
                }
                let indexData = try JSONEncoder().encode(sums)
                try LocalDataProtection.write(indexData, to: targetIndexURL, context: indexContext)
                let verifiedIndex = try LocalDataProtection.open(
                    Data(contentsOf: targetIndexURL),
                    context: indexContext
                )
                _ = try JSONDecoder().decode([SessionSummary].self, from: verifiedIndex.data)
                try FileManager.default.removeItem(at: targetLegacyURL)
            } catch {
                AppLogger.app.error("Failed to protect legacy sessions: \(error.localizedDescription)")
                return
            }

            DispatchQueue.main.async {
                guard SessionStore.shared.currentScopeID == expectedScopeID else { return }
                SessionStore.shared.summaries = sums
                SessionStore.shared.sessions = sorted
            }
        }
    }

    // MARK: - Persistence

    private func persistSession(_ session: InterviewSession) {
        let targetDir = sessionsDir
        let snapshot = session
        let write = writeProtectedData
        let scopeID = currentScopeID
        persistenceQueue.async {
            do {
                try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
                let fileURL = targetDir.appendingPathComponent("\(snapshot.id.uuidString).json")
                let data = try JSONEncoder().encode(snapshot)
                try write(data, fileURL, Self.sessionContext(scopeID: scopeID, id: snapshot.id))
                Task { @MainActor in
                    guard self.currentScopeID == scopeID else { return }
                    self.failedWrites.removeValue(forKey: snapshot.id)
                    if self.failedWrites.isEmpty && !self.indexWriteFailed { self.persistenceError = nil }
                }
            } catch {
                AppLogger.app.error("Failed to persist session: \(error.localizedDescription)")
                let message = "Couldn’t save meeting history. " + ErrorPresentation.message(for: error, fallback: "Check storage space and folder permissions, then retry saving.")
                Task { @MainActor in
                    guard self.currentScopeID == scopeID, self.summaries.contains(where: { $0.id == snapshot.id }) else { return }
                    self.failedWrites[snapshot.id] = snapshot
                    self.persistenceError = message
                    STTService.shared.warningMessage = message
                }
            }
        }
    }

    private func loadDeletedIndex() {
        let targetURL = deletedIndexURL
        let targetSessionsDir = sessionsDir
        let scopeID = currentScopeID
        persistenceQueue.async {
            guard let payload = try? Data(contentsOf: targetURL),
                  let opened = try? LocalDataProtection.open(payload, context: Self.deletedIndexContext(scopeID: scopeID)),
                  let decoded = try? JSONDecoder().decode([DeletedSession].self, from: opened.data) else { return }
            let now = Date()
            let expired = decoded.filter { $0.isExpired(now: now) }
            for entry in expired {
                try? FileManager.default.removeItem(at: targetSessionsDir.appendingPathComponent("\(entry.id.uuidString).json"))
            }
            let kept = decoded.filter { !$0.isExpired(now: now) }.sorted { $0.deletedAt > $1.deletedAt }
            Task { @MainActor in
                guard self.currentScopeID == scopeID else { return }
                self.recentlyDeleted = kept
                if !expired.isEmpty { self.persistDeletedIndex() }
            }
        }
    }

    private func persistDeletedIndex() {
        let snapshot = recentlyDeleted
        let write = writeProtectedData
        let targetURL = deletedIndexURL
        let scopeID = currentScopeID
        persistenceQueue.async {
            do {
                if snapshot.isEmpty {
                    try? FileManager.default.removeItem(at: targetURL)
                    return
                }
                let data = try JSONEncoder().encode(snapshot)
                try write(data, targetURL, Self.deletedIndexContext(scopeID: scopeID))
            } catch {
                AppLogger.app.error("Failed to persist recently deleted meetings: \(error.localizedDescription)")
            }
        }
    }

    private func persistIndex() {
        let snapshot = summaries
        let write = writeProtectedData
        let targetURL = indexURL
        let scopeID = currentScopeID
        persistenceQueue.async {
            do {
                let data = try JSONEncoder().encode(snapshot)
                try write(data, targetURL, Self.indexContext(scopeID: scopeID))
                Task { @MainActor in
                    guard self.currentScopeID == scopeID else { return }
                    self.indexWriteFailed = false
                    if self.failedWrites.isEmpty { self.persistenceError = nil }
                }
            } catch {
                AppLogger.app.error("Failed to persist session index: \(error.localizedDescription)")
                let message = "Couldn’t save meeting history. " + ErrorPresentation.message(for: error, fallback: "Check storage space and folder permissions, then retry saving.")
                Task { @MainActor in
                    guard self.currentScopeID == scopeID else { return }
                    self.indexWriteFailed = true
                    self.persistenceError = message
                    STTService.shared.warningMessage = message
                }
            }
        }
    }

    private func migrateLegacyIfNeeded(userID: String?) {
        guard userID != nil else { return }

        let fileManager = FileManager.default
        let globalLegacy = LocalDataScope.legacySessionFileURL()
        guard fileManager.fileExists(atPath: globalLegacy.path) else { return }

        if fileManager.fileExists(atPath: legacyFileURL.path) {
            // Remove a duplicate global copy only when byte-for-byte identity
            // proves the scoped recovery copy already contains the same data.
            if let globalData = try? Data(contentsOf: globalLegacy),
               let scopedData = try? Data(contentsOf: legacyFileURL),
               globalData == scopedData {
                try? fileManager.removeItem(at: globalLegacy)
            }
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

    nonisolated private static func sessionContext(scopeID: String, id: UUID) -> String {
        "session:\(scopeID):\(id.uuidString.lowercased())"
    }

    nonisolated private static func deletedIndexContext(scopeID: String) -> String {
        "session-deleted-index:\(scopeID)"
    }

    nonisolated private static func indexContext(scopeID: String) -> String {
        "session-index:\(scopeID)"
    }

    nonisolated private static func legacyContext(scopeID: String) -> String {
        "session-legacy:\(scopeID)"
    }

    nonisolated private static func protectSessionFiles(in directory: URL, scopeID: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }

        for fileURL in files where fileURL.pathExtension == "json" {
            guard let id = UUID(uuidString: fileURL.deletingPathExtension().lastPathComponent) else {
                continue
            }
            let context = sessionContext(scopeID: scopeID, id: id)
            do {
                let payload = try Data(contentsOf: fileURL)
                let opened = try LocalDataProtection.open(payload, context: context)
                guard opened.wasPlaintext else { continue }
                _ = try JSONDecoder().decode(InterviewSession.self, from: opened.data)
                try LocalDataProtection.write(opened.data, to: fileURL, context: context)
            } catch {
                AppLogger.app.error("Failed to protect a legacy session: \(error.localizedDescription)")
            }
        }
    }
}
