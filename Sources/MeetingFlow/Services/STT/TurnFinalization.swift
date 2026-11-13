import Foundation

enum TurnFinalState: Sendable {
    case idle
    case streaming
    case transcribingFinal
    case finalReady
    case committed
}


/// One lane's final jobs, in capture order. Owns their lifetime and the live
/// heads they temporarily replace. Reset retires tickets before cancelling work;
/// a decoder that ignores cancellation cannot apply to the next lane/session.
@MainActor
final class TurnFinalization {
    let source: AudioSource

    var confirmedText: String = ""
    var detectedLanguage: String = "en"
    var confidence: Float = 0
    var speakerOverride: SpeakerLabel?
    var speakerIdentityID: String?
    var segmentID: Int = 0
    var commitDeferredUntilFinalsComplete = false
    var startedAt: Date?
    /// The speaker lane's onset came from its own sound, begun after the lane's
    /// previous commit. That beats a provider's word clock (see `restrainStreamedOnset`).
    var startedFromLocalSound = false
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

    init(source: AudioSource = .microphone) {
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

    private func resetTurnState() {
        confirmedText = ""
        detectedLanguage = "en"
        confidence = 0
        speakerOverride = nil
        speakerIdentityID = nil
        segmentID = 0
        commitDeferredUntilFinalsComplete = false
        startedAt = nil
        startedFromLocalSound = false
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

    var attributionWaitStartedAt: Date?

    func drainConfirmedText() -> String {
        let text = confirmedText.trimmingCharacters(in: .whitespacesAndNewlines)
        confirmedText = ""
        return text
    }

    /// Provider turn-end can wait for batch recovery, but a lane reset retires
    /// that buffered end just as it retires an unfinished decode.
    func afterPending(_ tasks: [Task<Void, Never>], perform: @escaping @MainActor () -> Void) {
        let revision = epoch
        Task { @MainActor [weak self] in
            for task in tasks { await task.value }
            guard let self, self.epoch == revision else { return }
            perform()
        }
    }

    /// Attribution is lazy: pending jobs/speech and empty turns do not start the
    /// bounded wait. A hold retains confirmed text until the same gate permits it.
    func requestCommit(_ facts: TurnCommitFacts, now: Date,
                       attribution: (TimeInterval) -> STTService.CandidateAttributionDeferralContext?) -> TurnCommit.Decision {
        var facts = facts
        facts.hasConfirmedText = hasConfirmedText
        let decision = TurnCommitPolicy.decide(facts, attribution: {
            let elapsed = now.timeIntervalSince(attributionWaitStartedAt ?? now)
            guard let context = attribution(elapsed) else { return nil }
            if attributionWaitStartedAt == nil { attributionWaitStartedAt = now }
            return context
        })
        switch decision {
        case .waitForSpeechToSettle: commitDeferredUntilFinalsComplete = true
        case .holdForSpeakerWords: break
        case .discardEmptySegment, .commit:
            commitDeferredUntilFinalsComplete = false
            attributionWaitStartedAt = nil
        }
        return decision
    }

    struct Ticket: Equatable {
        let id: Int
        fileprivate let epoch: Int
    }

    private var epoch = 0
    private var jobs: [Int: Task<Void, Never>] = [:]
    private var heads: [Int: String] = [:]
    private var tail: Task<Void, Never>?

    var pendingCount: Int { jobs.count }
    var tasks: [Int: Task<Void, Never>] { jobs }
    var pendingHeads: [String] { heads.sorted { $0.key < $1.key }.map(\.value) }

    @discardableResult
    func submit(id: Int, head: String? = nil, operation: @escaping @MainActor (Ticket) async -> Void,
                completed: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        // A repeated queue notification must not start a second paid decode.
        if let existing = jobs[id] { return existing }
        let ticket = Ticket(id: id, epoch: epoch)
        let previous = tail
        if let head, !head.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { heads[id] = head }
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.isCurrent(ticket) else { return }
            if !Task.isCancelled { await operation(ticket) }
            guard self.isCurrent(ticket) else { return }
            self.jobs[id] = nil
            self.heads[id] = nil
            if self.jobs.isEmpty { self.tail = nil }
            completed()
        }
        jobs[id] = task
        tail = task
        return task
    }

    func isCurrent(_ ticket: Ticket) -> Bool { ticket.epoch == epoch && jobs[ticket.id] != nil }
    func retireHead(_ id: Int) { heads[id] = nil }
    func clearHeads() { heads.removeAll() }

    func reset() {
        resetJobs()
        resetTurnState()
        attributionWaitStartedAt = nil
    }

    func resetJobs() {
        epoch += 1
        let retired = jobs.values
        jobs.removeAll()
        heads.removeAll()
        tail = nil
        retired.forEach { $0.cancel() }
    }
}
