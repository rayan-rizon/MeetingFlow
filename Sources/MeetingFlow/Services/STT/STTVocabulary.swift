import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore
#endif

// MARK: - STTVocabulary

/// Words the live transcriber should expect in this meeting: the user's name,
/// the target company and distinctive terms from the job description and
/// résumé. Soniox lanes send the first ten to the provider (`context.terms`),
/// which costs about $0.0001 a stream and is absorbed by the lease's cost
/// buffer. Deepgram bills keyterms as a paid add-on, so instead every final
/// transcript, on any engine, is corrected against the full list on device for
/// free (`correct(_:)`): "postgres QL" becomes "PostgreSQL".
///
/// The list is built by the shared core (`stt_vocabulary.rs`) and read from the
/// socket-building code, which is not on the main actor, so it is held behind
/// a lock and refreshed whenever live lanes connect.
enum STTVocabulary {
    /// Terms sent to the provider: Soniox bills context per stream, and ten
    /// short terms keep that inside the lease's cost buffer. Must match
    /// `MAX_KEYTERMS` in flux-relay/keyterms.ts. Correction uses the full list.
    nonisolated static let maxProviderTerms = 10

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: [String] = []

    /// The terms every new or resumed lane is opened with.
    nonisolated static var current: [String] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    /// The signed-in user's name, as both the vocabulary and the live-turn
    /// router use it.
    @MainActor
    static var userFullName: String {
        #if DEBUG
        if let debugFullName { return debugFullName }
        #endif
        return SupabaseService.shared.currentUser?.fullName ?? ""
    }

    #if DEBUG
    /// `meetingflow://debug/profile?name=…` stands in for the account name.
    @MainActor static var debugFullName: String?
    #endif

    /// `text` with spellings of technical vocabulary terms fixed ("postgres
    /// QL" → "PostgreSQL"). Free and on device; names and ordinary words are
    /// never changed (`correct_transcript_vocabulary` in the shared core).
    nonisolated static func correct(_ text: String) -> String {
        let terms = current
        guard !terms.isEmpty, !text.isEmpty else { return text }
        #if canImport(MeetingFlowCore)
        return correctTranscriptVocabulary(text: text, terms: terms)
        #else
        return text
        #endif
    }

    @MainActor
    static func refresh() {
        let terms = build(
            fullName: userFullName,
            profile: ProfileManager.shared.activeProfile
        )
        lock.lock()
        stored = terms
        lock.unlock()
        AppLogger.stt.info("🔤 Live transcription vocabulary: \(terms.count, privacy: .public) terms")
    }

    nonisolated static func build(fullName: String, profile: UserProfile) -> [String] {
        #if canImport(MeetingFlowCore)
        return sttKeyterms(
            userFullName: fullName,
            companyName: profile.companyName,
            role: profile.role,
            jobDescription: profile.jobDescription,
            resumeText: profile.resumeText
        )
        #else
        let first = fullName.split(separator: " ").first.map(String.init) ?? ""
        return [first, profile.companyName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { (2...40).contains($0.count) }
        #endif
    }

    #if DEBUG
    /// Tests set the list directly.
    nonisolated static func setForTesting(_ terms: [String]) {
        lock.lock()
        stored = terms
        lock.unlock()
    }
    #endif
}
