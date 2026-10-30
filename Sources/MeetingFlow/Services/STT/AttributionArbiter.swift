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
    private(set) var lastMicSpeechAt: Date?
    private(set) var micBurstStartedAt: Date?
    /// Mic speech heard while the speaker lane was speaking, in consecutive
    /// capture chunks, and when that last ran long enough to be their sound
    /// coming back through the room.
    private var micOverlapRun = 0
    private(set) var micSpeakerOverlapAt: Date?
    /// When the speaker's lane last produced words, live or final.
    private(set) var lastSpeakerTextAt: Date?

    // MARK: - Recent finals

    private(set) var lastSpeakerFinal: (text: String, time: Date)?
    private(set) var lastMicFinal: (text: String, time: Date, couldBeBleed: Bool)?
    /// The speaker's finals of the last few seconds, at most six. Live lanes end
    /// a turn at each sentence while the mic's copy arrives as one.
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
    static let recentSpeakerFinalLimit = 6

    // MARK: - Events

    /// A chunk from the speaker's lane at this energy. True when it counts as sound.
    @discardableResult
    mutating func hearSpeakerChunk(rms: Float, at now: Date) -> Bool {
        guard rms > AppConfig.systemAudioEnergyThreshold else { return false }
        lastSpeakerSoundAt = now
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
        recentSpeakerFinals.removeAll { Self.gap($0.time, capturedAt) > Self.deduplicationWindow }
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
    mutating func recordMicFinal(_ text: String, capturedAt: Date, couldBeBleed: Bool) -> MicFinalVerdict {
        recentSpeakerFinals.removeAll { Self.gap($0.time, capturedAt) > Self.deduplicationWindow }
        if couldBeBleed, STTService.matchesCombinedSystemSegments(text, segments: recentSpeakerFinals.map(\.text)) {
            return .spansSpeakerFinals
        }
        if couldBeBleed, let lastSpeaker = lastSpeakerFinal,
           Self.gap(lastSpeaker.time, capturedAt) < Self.deduplicationWindow,
           Self.isCopy(text, of: lastSpeaker.text) {
            return .repeatsSpeakerFinal
        }
        lastMicFinal = (text: text, time: capturedAt, couldBeBleed: couldBeBleed)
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
    /// used when it falls after the lane's previous commit.
    func streamedTurnOnset(for source: AudioSource, lastCommitAt: Date?, at now: Date) -> Date {
        let burst = source == .systemAudio ? speakerBurstStartedAt : micBurstStartedAt
        guard let burst else { return now }
        return min(now, max(burst, lastCommitAt ?? .distantPast))
    }

    /// Everything the speaker has said that mic text could be a copy of: the
    /// live line, the open turn, and their finals of the last few seconds.
    func speakerTexts(livePartial: String, openTurn: String, at now: Date) -> [String] {
        var texts = [livePartial, openTurn]
        if let lastSpeakerFinal { texts.append(lastSpeakerFinal.text) }
        texts += recentSpeakerFinals
            .filter { Self.gap($0.time, now) < Self.deduplicationWindow }
            .map(\.text)
        return texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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
        micBurstStartedAt = nil
        micOverlapRun = 0
        micSpeakerOverlapAt = nil
        lastSpeakerTextAt = nil
    }

    /// Speaker capture stopped mid-meeting.
    mutating func forgetSpeaker() {
        lastSpeakerSpeechAt = nil
        lastSpeakerSoundAt = nil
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
