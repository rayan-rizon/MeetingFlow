import Foundation

/// Whose voice a microphone line is: the user's own, or the other side's sound
/// coming back through the room (speaker bleed or loudspeaker echo).
///
/// It keeps what both lanes leave behind over time — when the speaker's lane
/// last sounded and spoke, the bursts of speech on each lane, mic speech heard
/// while the speaker talked — and the recent final lines of each lane, which
/// is what a duplicate is recognised against. Every time is passed in, so a
/// meeting's timeline can be replayed in a test without audio, sockets or a
/// clock.
///
/// `STTService` owns the audio, the turns and the timers; it reports events
/// here and asks the questions below.
struct AttributionArbiter {
    /// Whether the speaker's lane is being captured at all. Every "is the
    /// speaker sounding" question is false without it.
    var isCapturingSpeaker = false

    // MARK: - Timeline

    /// When the speaker's lane last had a chunk with non-trivial energy. Set on
    /// every chunk, with no voice-detector delay: the earliest "they are
    /// talking" signal.
    private(set) var lastSpeakerSoundAt: Date?
    /// When the speaker's voice detector last heard speech.
    private(set) var lastSpeakerSpeechAt: Date?
    /// When the speaker's current burst of speech began, and when the mic last
    /// heard the user. Together they say whether the two overlapped.
    private(set) var speakerBurstStartedAt: Date?
    /// Bursts of the speaker's speech no streamed turn has been stamped with
    /// yet, oldest first. A lane running behind delivers them one by one.
    private var unclaimedSpeakerBursts: [Date] = []
    private(set) var lastMicSpeechAt: Date?
    private(set) var micBurstStartedAt: Date?
    /// Mic speech heard while the speaker lane was speaking, in consecutive
    /// capture chunks, and when that last ran long enough to be their sound
    /// coming back through the room.
    private var micOverlapRun = 0
    private(set) var micSpeakerOverlapAt: Date?
    /// The stretches of sound on the speaker's lane, oldest first. Whether a
    /// mic segment can be their echo depends on when that segment's audio ran,
    /// and a slow local transcriber delivers it long after.
    private var speakerSoundSpans: [(start: Date, end: Date)] = []
    /// When the speaker's lane last produced words, live or final.
    private(set) var lastSpeakerTextAt: Date?

    // MARK: - Recent finals

    private(set) var lastSpeakerFinal: (text: String, time: Date)?
    private(set) var lastMicFinal: (text: String, time: Date, couldBeBleed: Bool, isBleedResidual: Bool)?
    /// The speaker's recent finals. Live lanes end a turn at each sentence while
    /// the mic's copy arrives as one, and a slow local transcriber can deliver
    /// that copy several sentences later.
    private(set) var recentSpeakerFinals: [(text: String, time: Date)] = []

    // MARK: - Policy

    /// The speaker still counts as talking this long after their last sound
    /// (covers natural word pauses).
    static let speakerActiveWindow: TimeInterval = 2.0
    /// Narrower window for deciding whether mic text is bleed-through.
    static let attributionWindow: TimeInterval = 0.45
    /// Speech "flow" on the speaker's lane outlasts its last speech this long.
    static let speakerFlowTimeout: TimeInterval = 10.0
    /// A mic final and a speaker final this close together can be one utterance.
    static let deduplicationWindow: TimeInterval = 8.0
    /// Word overlap at which a mic final is the speaker's line again.
    static let duplicateSimilarity = 0.50
    /// Chunks of mic speech, in a row, that must coincide with the speaker's
    /// before the mic counts as hearing them.
    static let micSpeakerOverlapChunks = 2
    static let recentSpeakerFinalLimit = 12
    /// How long a speaker final stays available to be compared with mic audio
    /// from around its time. Whisper queues finals for 10s or more.
    static let speakerFinalRetention: TimeInterval = 30.0
    /// Sound on the speaker's lane this far apart is one stretch: a word pause.
    static let speakerSoundGap: TimeInterval = 0.6
    /// Mic audio must run alongside the speaker's sound this long, or for half
    /// its length if shorter, to be their echo. A reply's first chunk can catch
    /// the end of the speaker's last word.
    static let micEchoOverlap: TimeInterval = 0.6
    static let speakerSoundSpanLimit = 64
    /// A lane behind by more than this has lost its place; a burst this old
    /// was noise no turn came from.
    static let speakerBurstClaimWindow: TimeInterval = 25.0
    static let unclaimedSpeakerBurstLimit = 16

    // MARK: - Events

    /// A chunk from the speaker's lane at this energy. True when it counts as sound.
    @discardableResult
    mutating func hearSpeakerChunk(rms: Float, at now: Date) -> Bool {
        guard rms > AppConfig.systemAudioEnergyThreshold else { return false }
        lastSpeakerSoundAt = now
        if let last = speakerSoundSpans.last, now.timeIntervalSince(last.end) <= Self.speakerSoundGap {
            speakerSoundSpans[speakerSoundSpans.count - 1].end = now
        } else {
            speakerSoundSpans.append((now.addingTimeInterval(-AppConfig.audioChunkDuration), now))
            speakerSoundSpans = Array(speakerSoundSpans.suffix(Self.speakerSoundSpanLimit))
        }
        return true
    }

    /// The voice detector's verdict on a chunk. True when the mic has just
    /// heard speech over the speaker for long enough to count as their echo.
    @discardableResult
    mutating func hearVoiceDecision(on source: AudioSource, isSpeech: Bool, at now: Date) -> Bool {
        var overlapJustBegan = false
        if source == .microphone {
            let speakerSpeaking = now.timeIntervalSince(lastSpeakerSpeechAt ?? .distantPast)
                < AppConfig.audioChunkDuration * 1.2
            micOverlapRun = isSpeech && speakerSpeaking ? micOverlapRun + 1 : 0
            if micOverlapRun >= Self.micSpeakerOverlapChunks {
                overlapJustBegan = micOverlapRun == Self.micSpeakerOverlapChunks
                micSpeakerOverlapAt = now
            }
        }
        guard isSpeech else { return overlapJustBegan }
        if source == .systemAudio {
            if now.timeIntervalSince(lastSpeakerSpeechAt ?? .distantPast) > AppConfig.speakerBurstGapSeconds {
                speakerBurstStartedAt = now
                unclaimedSpeakerBursts.append(now)
                unclaimedSpeakerBursts = Array(unclaimedSpeakerBursts.suffix(Self.unclaimedSpeakerBurstLimit))
            }
            lastSpeakerSpeechAt = now
        } else {
            if now.timeIntervalSince(lastMicSpeechAt ?? .distantPast) > AppConfig.speakerBurstGapSeconds {
                micBurstStartedAt = now
            }
            lastMicSpeechAt = now
        }
        return overlapJustBegan
    }

    /// The speaker's lane showed words, live or final.
    mutating func hearSpeakerText(at now: Date) {
        lastSpeakerTextAt = now
    }

    /// A final from the speaker's lane. Returns the mic final it repeats, if
    /// the mic heard this line first and it is still open to roll back.
    mutating func recordSpeakerFinal(_ text: String, capturedAt: Date, at now: Date) -> String? {
        recentSpeakerFinals.removeAll { Self.gap($0.time, capturedAt) > Self.speakerFinalRetention }
        recentSpeakerFinals.append((text, capturedAt))
        lastSpeakerTextAt = now
        recentSpeakerFinals = Array(recentSpeakerFinals.suffix(Self.recentSpeakerFinalLimit))
        var repeatedMicText: String?
        if let lastMic = lastMicFinal, lastMic.couldBeBleed,
           Self.gap(lastMic.time, capturedAt) < Self.deduplicationWindow,
           Self.isCopy(lastMic.text, of: text) {
            repeatedMicText = lastMic.text
            lastMicFinal = nil
        }
        lastSpeakerFinal = (text: text, time: capturedAt)
        return repeatedMicText
    }

    enum MicFinalVerdict: Equatable {
        /// The user's own line: remembered, in case the speaker's copy follows.
        case kept
        /// The speaker's line split into sentences on their lane, heard whole.
        case spansSpeakerFinals
        /// The speaker's last line again.
        case repeatsSpeakerFinal
    }

    /// A final from the mic lane. `couldBeBleed` is whether this turn could be
    /// the speaker's sound at all (see ``micTurnCouldBeBleed(startedAt:startedDuringSpeakerSound:at:)``).
    /// `isBleedResidual` is what remains after the speaker's sentences were cut
    /// from the line: those known so far, so it is judged again only against
    /// their next final, and only on a close match.
    mutating func recordMicFinal(
        _ text: String,
        capturedAt: Date,
        couldBeBleed: Bool,
        isBleedResidual: Bool = false
    ) -> MicFinalVerdict {
        let nearbyFinals = speakerFinals(around: capturedAt)
        let judgedWhole = couldBeBleed && !isBleedResidual
        if judgedWhole, STTService.matchesCombinedSystemSegments(text, segments: nearbyFinals) {
            return .spansSpeakerFinals
        }
        if judgedWhole, nearbyFinals.contains(where: { Self.isCopy(text, of: $0) }) {
            return .repeatsSpeakerFinal
        }
        lastMicFinal = (text, capturedAt, couldBeBleed, isBleedResidual)
        return .kept
    }

    /// The remembered mic final was rolled back or no longer matters.
    mutating func forgetMicFinal() {
        lastMicFinal = nil
    }

    // MARK: - Questions

    /// The speaker is talking, or paused mid-sentence.
    func isSpeakerPlaying(at now: Date) -> Bool {
        isCapturingSpeaker && soundWithin(Self.speakerActiveWindow, at: now)
    }

    /// The speaker sounded close enough to now for mic text to be their echo.
    func isSpeakerRecentlyActive(at now: Date) -> Bool {
        isCapturingSpeaker && soundWithin(Self.attributionWindow, at: now)
    }

    /// The speaker's voice detector heard speech in the last few seconds.
    func isSpeakerFlowing(at now: Date) -> Bool {
        guard let lastSpeakerSpeechAt else { return false }
        return now.timeIntervalSince(lastSpeakerSpeechAt) < Self.speakerFlowTimeout
    }

    /// Sound on the speaker's lane after `date`. Raw energy, not the voice
    /// detector, which holds "speech" for 1.4s after the audio stops.
    func speakerSoundedAfter(_ date: Date) -> Bool {
        lastSpeakerSoundAt.map { $0 > date.addingTimeInterval(0.1) } ?? false
    }

    /// Sound on the speaker's lane in the last chunk or so.
    func speakerSounding(at now: Date) -> Bool {
        lastSpeakerSoundAt.map { now.timeIntervalSince($0) <= 0.5 } ?? false
    }

    /// Echo of the speaker can only begin while the speaker is audible: the
    /// mic turn started inside the speaker's sound, the speaker is sounding
    /// now, or the mic heard speech during the speaker's for more than one
    /// chunk. Word overlap alone deleted real answers that reuse the
    /// question's words ("Yes, I can hear you." after "Can you hear me okay?").
    func micTurnCouldBeBleed(startedAt: Date?, startedDuringSpeakerSound: Bool, at now: Date) -> Bool {
        startedDuringSpeakerSound || isSpeakerRecentlyActive(at: now)
            || Self.micTurnOverlappedSpeaker(turnStartedAt: startedAt, overlapAt: micSpeakerOverlapAt)
    }

    /// Whether this stretch of mic audio ran alongside the speaker's sound.
    /// Echo keeps the mic's voice detector open across the speaker's pauses, so
    /// one mic turn can hold their echo and then a reply said in silence. Only
    /// the audio itself tells those apart.
    func micAudioOverlapsSpeaker(_ audio: ClosedRange<Date>) -> Bool {
        let overlap = speakerSoundSpans.reduce(0) { total, span in
            total + max(0, min(audio.upperBound, span.end).timeIntervalSince(max(audio.lowerBound, span.start)))
        }
        let length = audio.upperBound.timeIntervalSince(audio.lowerBound)
        return overlap > 0 && overlap >= min(Self.micEchoOverlap, length / 2)
    }

    /// The mic heard the speaker during this turn, and the speaker's lane has
    /// not produced the words yet: wait for them before deciding.
    func echoAwaitsSpeakerText(turnStartedAt: Date?) -> Bool {
        Self.micTurnOverlappedSpeaker(turnStartedAt: turnStartedAt, overlapAt: micSpeakerOverlapAt)
            && (lastSpeakerTextAt ?? .distantPast) < (micSpeakerOverlapAt ?? .distantPast)
    }

    static func micTurnOverlappedSpeaker(turnStartedAt: Date?, overlapAt: Date?) -> Bool {
        guard let turnStartedAt, let overlapAt else { return false }
        return overlapAt >= turnStartedAt.addingTimeInterval(-AppConfig.audioChunkDuration)
    }

    /// Whether the speaker's current burst began while the user was still
    /// talking. Only overlapping speech can have bled into the mic.
    func speakerBurstOverlapsMicSpeech(at now: Date) -> Bool {
        guard let speakerBurstStartedAt else { return false }
        return speakerBurstStartedAt <= (lastMicSpeechAt ?? now)
    }

    /// When a streamed turn actually began. The provider's StartOfTurn lags the
    /// audio (by up to 9s after an idle lane resumes); the local burst onset is
    /// used when it falls after the lane's previous commit. A speaker lane that
    /// is a whole sentence behind is on its oldest unclaimed burst: stamped with
    /// the newest, the first question was filed after the reply to it.
    func streamedTurnOnset(for source: AudioSource, lastCommitAt: Date?, at now: Date) -> Date {
        if source == .systemAudio,
           let pending = unclaimedSpeakerBursts.first(where: { now.timeIntervalSince($0) < Self.speakerBurstClaimWindow }),
           pending < (speakerBurstStartedAt ?? pending) {
            return pending
        }
        let burst = source == .systemAudio ? speakerBurstStartedAt : micBurstStartedAt
        guard let burst else { return now }
        return min(now, max(burst, lastCommitAt ?? .distantPast))
    }

    /// A streamed speaker turn was stamped with `onset`: that burst, and any
    /// before it, are spoken for.
    mutating func claimSpeakerBursts(through onset: Date) {
        unclaimedSpeakerBursts.removeAll { $0 <= onset }
    }

    /// Everything the speaker has said that mic text could be a copy of: the
    /// live line, the open turn, and their finals of the few seconds around
    /// `now`, which for a final is when its audio ran, not when it arrived.
    func speakerTexts(livePartial: String, openTurn: String, at now: Date) -> [String] {
        var texts = [livePartial, openTurn]
        if let lastSpeakerFinal { texts.append(lastSpeakerFinal.text) }
        texts += speakerFinals(around: now)
        return texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func speakerFinals(around time: Date) -> [String] {
        recentSpeakerFinals.filter { Self.gap($0.time, time) < Self.deduplicationWindow }.map(\.text)
    }

    /// What the speaker has certainly said: no live hypothesis.
    func provenSpeakerTexts(openTurn: String) -> [String] {
        var texts = [openTurn]
        if let lastSpeakerFinal { texts.append(lastSpeakerFinal.text) }
        return texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: - Resets

    /// A meeting starts. The speaker's recent finals and last lines are kept
    /// until the previous meeting stops (``reset()``).
    mutating func beginMeeting() {
        lastMicSpeechAt = nil
        speakerBurstStartedAt = nil
        unclaimedSpeakerBursts.removeAll()
        micBurstStartedAt = nil
        micOverlapRun = 0
        micSpeakerOverlapAt = nil
        lastSpeakerTextAt = nil
    }

    /// Speaker capture stopped mid-meeting.
    mutating func forgetSpeaker() {
        lastSpeakerSpeechAt = nil
        lastSpeakerSoundAt = nil
        speakerSoundSpans.removeAll()
        lastSpeakerFinal = nil
        lastMicFinal = nil
    }

    mutating func forgetRecentSpeakerFinals() {
        recentSpeakerFinals.removeAll()
    }

    /// The meeting stopped.
    mutating func reset() {
        let capturing = isCapturingSpeaker
        self = AttributionArbiter()
        isCapturingSpeaker = capturing
    }

    /// Mic text is a copy of a speaker line: enough shared words, and nothing
    /// of its own ("…too", a negation, a new figure).
    static func isCopy(_ micText: String, of speakerText: String) -> Bool {
        STTService.textSimilarity(.init(lhs: speakerText, rhs: micText)) >= duplicateSimilarity
            && !STTService.isDistinctReply(micText, to: speakerText)
    }

    static func gap(_ first: Date, _ second: Date) -> TimeInterval {
        abs(first.timeIntervalSince(second))
    }

    private func soundWithin(_ window: TimeInterval, at now: Date) -> Bool {
        guard let lastSpeakerSoundAt else { return false }
        return now.timeIntervalSince(lastSpeakerSoundAt) < window
    }
}
