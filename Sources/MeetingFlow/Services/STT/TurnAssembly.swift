import Foundation

// MARK: - TurnFinalState

enum TurnFinalState: Sendable {
    case idle
    case streaming
    case transcribingFinal
    case finalReady
    case committed
}

// MARK: - TurnAssembly

/// Per-source turn state used by STTService to assemble partials/finals safely.
final class TurnAssembly {
    let source: AudioSource

    var confirmedText: String = ""
    var detectedLanguage: String = "en"
    var confidence: Float = 0
    var speakerOverride: SpeakerLabel?
    var speakerIdentityID: String?
    var segmentID: Int = 0
    var commitDeferredUntilFinalsComplete = false
    var startedAt: Date?
    var startedDuringSystemAudioActivity = false
    /// A segment of this turn was heard while the speaker's lane was quiet, so
    /// the turn is the user's whatever words it shares with the speaker.
    var holdsSpeechClearOfSpeaker = false
    /// A segment of this turn ran over the speaker's sound, so its words may
    /// still prove to be theirs when their lane catches up.
    var holdsPossibleEcho = false
    /// When the audio of this turn's last batch segment ended.
    var lastSegmentAudioEnd: Date?
    var finalState: TurnFinalState = .idle
    /// A provider boundary is final even if local VAD still hears noise/remote echo.
    var providerFinalReady = false
    var cloudInFlightCount: Int = 0
    var lastSegmentRMS: Float = 0
    /// Silence before this turn on the provider's audio clock, when known.
    var providerPauseBefore: TimeInterval?
    /// When this lane's previous turn ended: nothing of this one came before.
    var previousTurnEndedAt: Date?
    /// Where this turn's audio evidence begins. `startedAt` moves when the
    /// speaker's echo is cut from the front of the line; what the mic heard
    /// during that echo (the user, over it) still belongs to this turn.
    var evidenceStartedAt: Date?
    /// Where the provider says this turn's words lay, on the wall clock, once it
    /// has ended. A live lane can report a turn seconds after it was spoken, so
    /// the audio the turn is about is not the audio playing when it arrives.
    var providerAudioSpan: ClosedRange<Date>?

    init(source: AudioSource) {
        self.source = source
    }

    var hasConfirmedText: Bool {
        !confirmedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether this lane is mid-utterance.
    ///
    /// Idle-lane suspension reads this before closing a socket: a turn that has
    /// started but not committed means the speaker is still going, and dropping
    /// the connection there would lose the tail of what they said. Cloud finals
    /// still in flight count as open for the same reason.
    var isTurnOpen: Bool {
        startedAt != nil || hasConfirmedText || cloudInFlightCount > 0
    }

    func reset() {
        confirmedText = ""
        detectedLanguage = "en"
        confidence = 0
        speakerOverride = nil
        speakerIdentityID = nil
        segmentID = 0
        commitDeferredUntilFinalsComplete = false
        startedAt = nil
        startedDuringSystemAudioActivity = false
        holdsSpeechClearOfSpeaker = false
        holdsPossibleEcho = false
        lastSegmentAudioEnd = nil
        finalState = .idle
        providerFinalReady = false
        cloudInFlightCount = 0
        lastSegmentRMS = 0
        providerPauseBefore = nil
        previousTurnEndedAt = nil
        evidenceStartedAt = nil
        providerAudioSpan = nil
    }

    func appendConfirmedText(_ text: String) {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }

        if confirmedText.isEmpty {
            confirmedText = normalized
        } else {
            confirmedText += " " + normalized
        }
    }

    /// Takes `text` back out of the open turn. False when it is no longer
    /// there: the turn it belonged to has already been committed.
    @discardableResult
    func removeTrailingSegment(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }

        if confirmedText == normalized {
            confirmedText = ""
            return true
        }

        let suffix = " " + normalized
        if confirmedText.hasSuffix(suffix) {
            confirmedText.removeLast(suffix.count)
            confirmedText = confirmedText.trimmingCharacters(in: .whitespacesAndNewlines)
            return true
        }

        guard confirmedText.contains(normalized) else { return false }
        confirmedText = confirmedText
            .replacingOccurrences(of: normalized, with: "")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return true
    }
}
