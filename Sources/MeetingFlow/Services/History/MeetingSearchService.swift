import Foundation
import MeetingFlowCore

/// Full-text search across every saved meeting: titles, notes and what was said.
///
/// Ranking lives in the shared core (`MeetingSearchIndex`, BM25 over passages).
/// This side only feeds it: meetings are decrypted one at a time on first
/// search and re-read when their summary row changes (renamed, notes added),
/// so the index never holds more than the text itself and nothing is written.
@MainActor
final class MeetingSearchService: ObservableObject {
    static let shared = MeetingSearchService()

    @Published private(set) var isIndexing = false

    private let index = MeetingSearchIndex()
    /// The summary each meeting was indexed from; a changed row is re-read.
    private var indexed: [UUID: SessionSummary] = [:]
    private var indexingTask: Task<Void, Never>?

    /// Index whatever is new or changed, and forget what was deleted.
    func refresh(_ summaries: [SessionSummary], read: @escaping (UUID) async -> InterviewSession? = {
        await SessionStore.shared.readSessionForIndexing(id: $0)
    }) async {
        if let running = indexingTask { await running.value }
        let live = Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in indexed.keys where live[id] == nil {
            index.remove(meetingId: id.uuidString)
            indexed[id] = nil
        }
        let stale = summaries.filter { indexed[$0.id] != $0 }
        guard !stale.isEmpty else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            isIndexing = true
            defer { isIndexing = false }
            for summary in stale {
                guard !Task.isCancelled else { return }
                guard let session = await read(summary.id) else { continue }
                index.upsert(document: Self.document(for: session, summary: summary))
                indexed[summary.id] = summary
            }
        }
        indexingTask = task
        await task.value
        indexingTask = nil
    }

    /// Meeting id → best hit, best first.
    func search(_ query: String, limit: Int = 200) -> [MeetingSearchHit] {
        index.search(query: query, limit: UInt32(limit))
    }

    func reset() {
        indexingTask?.cancel()
        index.clear()
        indexed.removeAll()
    }

    nonisolated static func document(for session: InterviewSession, summary: SessionSummary) -> MeetingSearchDocument {
        var passages = [MeetingSearchPassage(field: .title, text: summary.displayTitle, speaker: nil, offsetSeconds: nil)]
        if !summary.profileName.isEmpty {
            passages.append(MeetingSearchPassage(field: .title, text: summary.profileName, speaker: nil, offsetSeconds: nil))
        }
        if let recap = session.report?.recap {
            for (_, items) in recap.sections {
                for item in items {
                    passages.append(MeetingSearchPassage(field: .notes, text: item.reviewedText, speaker: nil, offsetSeconds: item.seconds))
                }
            }
            if let draft = recap.followUpDraft {
                passages.append(MeetingSearchPassage(field: .notes, text: draft, speaker: nil, offsetSeconds: nil))
            }
        }
        let start = session.turns.first?.timestamp ?? session.date
        for turn in session.turns where turn.speaker != .ai {
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            passages.append(MeetingSearchPassage(
                field: .transcript,
                text: text,
                speaker: turn.displaySpeaker,
                offsetSeconds: max(0, turn.timestamp.timeIntervalSince(start))
            ))
        }
        return MeetingSearchDocument(meetingId: session.id.uuidString, passages: passages)
    }
}
