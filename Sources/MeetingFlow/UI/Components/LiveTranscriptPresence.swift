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

    /// Longest a row is held by activity alone, with no new words. Covers the
    /// gaps between chunks and the cloud-final hand-off. Beyond it the engine
    /// is only busy (room noise keeps a voice detector and a transcriber
    /// running for good), and holding the last words then pinned an echo that
    /// had been taken back on the user's row for 90s (2026-11-10 log).
    var activityBridge: TimeInterval = 4.0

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

    @Published private(set) var speaker = Lane() {
        didSet { logChange(.speaker, from: oldValue, to: speaker) }
    }
    @Published private(set) var candidate = Lane() {
        didSet { logChange(.candidate, from: oldValue, to: candidate) }
    }

    /// What the live rows show, for `log stream` checks of the overlay
    /// (DEBUG only; the overlay cannot be screenshotted in stealth).
    private func logChange(_ lane: SpeakerLane, from old: Lane, to new: Lane) {
        #if DEBUG
        guard old.isVisible != new.isVisible || old.text != new.text else { return }
        let name = lane == .speaker ? "SPEAKER" : "YOU"
        if new.isVisible {
            AppLogger.ui.info("🪟 LIVE \(name, privacy: .public): \(new.text, privacy: .public)")
        } else {
            AppLogger.ui.info("🪟 LIVE \(name, privacy: .public) hidden")
        }
        #endif
    }

    private var speakerHideTask: Task<Void, Never>?
    private var candidateHideTask: Task<Void, Never>?
    private var speakerBridgeTask: Task<Void, Never>?
    private var candidateBridgeTask: Task<Void, Never>?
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
            cancelBridge(lane)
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
            // Mid-turn gap: hold the row and the words it is already showing,
            // for as long as words could still be on their way.
            cancelHide(lane)
            startBridge(lane)
        } else {
            cancelBridge(lane)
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
    func commit(_ lane: SpeakerLane, committedText: String, committedAt: Date? = nil) {
        let committed = committedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = self[lane]
        let candidates = [current.text, current.rawText].filter { !$0.isEmpty }
        guard !committed.isEmpty, !candidates.isEmpty else { return }

        if Self.startedTogether(current, committedAt: committedAt)
            || candidates.contains(where: { representsSameTurn(committed: committed, live: $0) }) {
            hideNow(lane)
        }
    }

    /// The committed turn began when the live row did: both carry the lane's
    /// turn start, so it is the same turn whatever words the final settled on.
    /// Matching words alone missed a final that rewrote the opening ("So
    /// basically I…" became "Basically, I…"), and the live row stayed beside
    /// its own committed bubble until the lane went quiet: two bubbles, then one.
    nonisolated static let sameStartTolerance: TimeInterval = 0.75

    private static func startedTogether(_ lane: Lane, committedAt: Date?) -> Bool {
        guard lane.isVisible, let committedAt else { return false }
        return abs(committedAt.timeIntervalSince(lane.startedAt)) <= sameStartTolerance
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
        if Self.startedTogether(current, committedAt: committedAt) { return true }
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

        let overlap = Set(committedWords).intersection(Set(liveWords)).count
        let shorterCount = min(committedWords.count, liveWords.count)
        return Self.liveOpening(liveWords, appearsIn: committedWords)
            && Double(overlap) / Double(shorterCount) >= 0.65
    }

    /// The live line's first three words, wherever they fall in the committed
    /// line. Not only at its start: a fragment that continues the previous
    /// turn ("And where are you from" after "What's your name?") is committed
    /// as the end of that turn, and the live row, waiting for a prefix match,
    /// stayed on the speaker side under LISTENING after the speech had ended.
    nonisolated static func liveOpening(_ live: [String], appearsIn committed: [String]) -> Bool {
        let opening = Array(live.prefix(3))
        guard opening.count == 3, committed.count >= 3 else { return false }
        return (0...(committed.count - 3)).contains { Array(committed[$0..<($0 + 3)]) == opening }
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
        cancelBridge(.speaker)
        cancelBridge(.candidate)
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
        cancelBridge(lane)
        switch lane {
        case .speaker:   speakerDraft.reset()
        case .candidate: candidateDraft.reset()
        }
        mutate(lane) { $0 = Lane() }
    }

    private func cancelBridge(_ lane: SpeakerLane) {
        switch lane {
        case .speaker:
            speakerBridgeTask?.cancel()
            speakerBridgeTask = nil
        case .candidate:
            candidateBridgeTask?.cancel()
            candidateBridgeTask = nil
        }
    }

    /// Starts the clock on a row that is held by activity alone. Words cancel
    /// it, and an in-flight clock is left running so a busy engine cannot keep
    /// extending it.
    private func startBridge(_ lane: SpeakerLane) {
        guard self[lane].isVisible else { return }
        switch lane {
        case .speaker where speakerBridgeTask != nil:     return
        case .candidate where candidateBridgeTask != nil: return
        default: break
        }
        let task = Task { [weak self] in
            guard let seconds = self?.activityBridge else { return }
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.hideNow(lane)
        }
        switch lane {
        case .speaker:   speakerBridgeTask = task
        case .candidate: candidateBridgeTask = task
        }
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
