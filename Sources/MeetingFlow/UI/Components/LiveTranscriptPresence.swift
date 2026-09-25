import Foundation
import SwiftUI

// MARK: - LiveTranscriptPresence

/// Keeps a live transcript bubble mounted for the length of a *turn* rather than
/// only while partial text happens to be non-empty.
///
/// STT engines clear the partial between chunks and again during the cloud-final
/// hand-off. Deriving visibility straight from `partialTranscript.isEmpty` meant
/// the row left and re-entered the timeline several times per sentence — the
/// "bubble appears, vanishes, appears again" flicker. This model shows the bubble
/// as soon as there is any activity, holds the last words through the gaps, and
/// only retires it once the turn is genuinely over.
@MainActor
final class LiveTranscriptPresence: ObservableObject {

    /// How long a lane stays on screen after activity stops. Long enough to
    /// bridge inter-chunk gaps and the cloud-final hand-off, short enough that a
    /// finished turn doesn't linger next to its committed bubble.
    private static let lingerSeconds: Double = 0.65

    struct Lane: Equatable {
        var isVisible: Bool = false
        /// Last non-empty partial. Retained through gaps so the bubble never
        /// flashes empty while it is still on screen.
        var text: String = ""
        /// Latest raw hypothesis, kept only for matching the final hand-off. It
        /// is never rendered because it may still be revised.
        var rawText: String = ""
        /// When the current turn first became visible — used to keep the bubble
        /// ordered correctly against committed turns in the timeline.
        var startedAt: Date = .distantPast
    }

    @Published private(set) var speaker = Lane()
    @Published private(set) var candidate = Lane()

    private var speakerHideTask: Task<Void, Never>?
    private var candidateHideTask: Task<Void, Never>?
    private var speakerDraft = TranscriptDraftStabilizer()
    private var candidateDraft = TranscriptDraftStabilizer()

    // MARK: - Input

    /// Feed the current state of a lane.
    ///
    /// A bubble only ever *opens* on real words — an empty processing placeholder
    /// is never rendered. Once open it *stays* open while the engine is still
    /// working on the turn (`hasActivity`), which is what removes the flicker:
    /// the partial emptying between chunks no longer tears the row out of the
    /// timeline, it just keeps showing the words it already had.
    func update(
        _ lane: SpeakerLane,
        hasActivity: Bool,
        text: String,
        turnStartedAt: Date?,
        usesStreamingHypothesis: Bool = false
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmed.isEmpty {
            // Deepgram already sends a continuously revised full hypothesis.
            // Requiring three identical hypotheses here hides the live words:
            // Nova normally changes the sentence on every Results frame.
            // Local/on-device recognizers still use the consensus stabilizer.
            let stableText = usesStreamingHypothesis
                ? trimmed
                : stabilize(trimmed, for: lane)
            cancelHide(lane)
            mutate(lane) { current in
                if !current.isVisible {
                    current.isVisible = true
                    current.startedAt = turnStartedAt ?? Date()
                }
                current.rawText = trimmed
                // Keep the raw recognizer free to revise internally, but only
                // expose its consensus prefix to the meeting transcript.
                if !stableText.isEmpty {
                    current.text = stableText
                }
            }
            return
        }

        guard self[lane].isVisible else {
            // Nothing on screen and no words yet — do not open on VAD or on a
            // transcription round-trip alone.
            return
        }

        if hasActivity {
            // Mid-turn gap: hold the row and the words it is already showing.
            cancelHide(lane)
        } else {
            scheduleHide(lane)
        }
    }

    /// Called when a turn lands in the persistent history. If the committed text
    /// is what the bubble is showing, the hand-off is complete and the live row
    /// can retire instantly — waiting for the linger would briefly show the same
    /// sentence twice.
    ///
    /// A non-matching commit is deliberately a no-op. Callers re-send the newest
    /// committed turn for *both* lanes whenever history changes, so a commit on
    /// one lane would otherwise start retiring the other lane's still-active
    /// bubble. Only `update` retires a lane that has not been handed off.
    func commit(_ lane: SpeakerLane, committedText: String) {
        let committed = committedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = self[lane]
        let candidates = [current.text, current.rawText].filter { !$0.isEmpty }
        guard !committed.isEmpty, !candidates.isEmpty else { return }

        if candidates.contains(where: { representsSameTurn(committed: committed, live: $0) }) {
            hideNow(lane)
        }
    }

    /// Whether a committed turn is the finalised form of the line `lane` is
    /// showing right now. The transcript uses this to swap the live row for its
    /// committed row in the same frame: waiting for `commit` (which runs after
    /// the render) showed the sentence twice for a frame and then collapsed it.
    /// The time check stops an earlier identical line ("Yes.") from hiding a
    /// new live one.
    func isShowing(_ lane: SpeakerLane, committedText: String, committedAt: Date) -> Bool {
        let current = self[lane]
        guard current.isVisible,
              committedAt >= current.startedAt.addingTimeInterval(-3) else { return false }
        let committed = committedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !committed.isEmpty else { return false }
        return [current.text, current.rawText]
            .filter { !$0.isEmpty }
            .contains { representsSameTurn(committed: committed, live: $0) }
    }

    /// A cloud final often corrects or completes the last few live words. Exact
    /// matching left the retained live row beside its history row until the
    /// linger timer expired, which is the visible duplicate in the overlay.
    /// Require a strong shared prefix as well as a meaningful token overlap so
    /// an unrelated next turn cannot retire the active lane.
    private func representsSameTurn(committed: String, live: String) -> Bool {
        let committedWords = normalizedWords(committed)
        let liveWords = normalizedWords(live)
        guard committedWords.count >= 3, liveWords.count >= 3 else {
            return committed == live || committed.hasPrefix(live) || committed.hasSuffix(live)
        }

        let sharedPrefix = zip(committedWords, liveWords).prefix { $0 == $1 }.count
        let overlap = Set(committedWords).intersection(Set(liveWords)).count
        let shorterCount = min(committedWords.count, liveWords.count)
        return sharedPrefix >= 3 && Double(overlap) / Double(shorterCount) >= 0.65
    }

    private func normalizedWords(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Clears both lanes — used when the session is reset or listening stops.
    func reset() {
        speakerHideTask?.cancel()
        candidateHideTask?.cancel()
        speakerHideTask = nil
        candidateHideTask = nil
        speakerDraft.reset()
        candidateDraft.reset()
        speaker = Lane()
        candidate = Lane()
    }

    // MARK: - Lane plumbing

    enum SpeakerLane {
        case speaker
        case candidate
    }

    subscript(lane: SpeakerLane) -> Lane {
        switch lane {
        case .speaker:   return speaker
        case .candidate: return candidate
        }
    }

    private func mutate(_ lane: SpeakerLane, _ body: (inout Lane) -> Void) {
        switch lane {
        case .speaker:   body(&speaker)
        case .candidate: body(&candidate)
        }
    }

    private func stabilize(_ text: String, for lane: SpeakerLane) -> String {
        switch lane {
        case .speaker:   return speakerDraft.ingest(text)
        case .candidate: return candidateDraft.ingest(text)
        }
    }

    private func cancelHide(_ lane: SpeakerLane) {
        switch lane {
        case .speaker:
            speakerHideTask?.cancel()
            speakerHideTask = nil
        case .candidate:
            candidateHideTask?.cancel()
            candidateHideTask = nil
        }
    }

    private func hideNow(_ lane: SpeakerLane) {
        cancelHide(lane)
        switch lane {
        case .speaker:   speakerDraft.reset()
        case .candidate: candidateDraft.reset()
        }
        mutate(lane) { $0 = Lane() }
    }

    private func scheduleHide(_ lane: SpeakerLane) {
        guard self[lane].isVisible else { return }
        // An in-flight hide already covers this; restarting it would extend the
        // linger indefinitely while the engine idles.
        switch lane {
        case .speaker where speakerHideTask != nil:     return
        case .candidate where candidateHideTask != nil: return
        default: break
        }

        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.lingerSeconds))
            guard !Task.isCancelled, let self else { return }
            self.hideNow(lane)
        }

        switch lane {
        case .speaker:   speakerHideTask = task
        case .candidate: candidateHideTask = task
        }
    }
}
