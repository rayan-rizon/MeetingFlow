import Foundation
import MeetingFlowCore

/// Converts noisy speech-recognition hypotheses into an append-only draft for
/// display. Recognizers are still free to revise their raw result internally;
/// the transcript only reveals words after several consecutive hypotheses agree.
///
/// The rules live in the shared core (`transcript_draft.rs`), which Windows
/// calls too. Each stabilizer owns one core ledger; it is not copied between
/// lanes.
struct TranscriptDraftStabilizer {
    private let ledger: TranscriptDraftLedger

    init(agreementCount: Int = 3, guardedTrailingWords: Int = 1) {
        ledger = TranscriptDraftLedger(
            agreementCount: UInt32(clamping: max(2, agreementCount)),
            guardedTrailingWords: UInt32(clamping: max(0, guardedTrailingWords))
        )
    }

    var text: String {
        ledger.text()
    }

    /// Accepts the newest full hypothesis and returns the append-only text that
    /// is safe to show. The last word remains guarded because it is the word most
    /// likely to be incomplete or reinterpreted when more audio arrives.
    mutating func ingest(_ hypothesis: String) -> String {
        ledger.ingest(hypothesis: hypothesis)
    }

    mutating func reset() {
        ledger.reset()
    }
}
