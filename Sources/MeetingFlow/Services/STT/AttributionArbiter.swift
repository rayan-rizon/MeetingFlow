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
    /// When the speaker's lane last delivered a final.
    private(set) var lastSpeakerFinalAt: Date?
    /// The energy of the speaker's lane at its last sound, and the mic's share
    /// of it in recent chunks that were their echo.
    private var lastSpeakerRMS: Float = 0
    private var echoRatios: [Float] = []
    private var ownVoiceTimes: [Date] = []
    /// When the mic had first heard enough of the speaker's sound to know its
    /// echo level. Before then nothing on the mic can be called echo by level:
    /// with headphones there is no echo, and the first time the user talked over
    /// the speaker their own voice was learned as "the echo level".
    private(set) var echoLevelKnownAt: Date?
    /// Whether the speaker's sound reaches the mic, once judged: nil until then.
    private(set) var roomEchoes: Bool?
    /// Judged windows in a row that found no echo; any echo evidence clears it.
    private(set) var flatEchoWindows = 0
    private var echoJudgeSamples: [(speaker: Float, mic: Float)] = []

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
    /// How long after its last word a provider may report a turn's end: its
    /// endpointing wait plus a relay that is slow to answer.
    static let streamedOnsetLagAllowance: TimeInterval = 6.0
    static let unclaimedSpeakerBurstLimit = 16
    /// Echo reaches the mic this long after the speaker's last sound (reverb,
    /// capture latency).
    static let echoTail: TimeInterval = 0.8
    /// Chunks (3s) of the speaker sounding over which the mic's level is
    /// compared with theirs to decide whether the room echoes.
    static let roomEchoSamples = 10
    /// Correlation at or above which the mic is following the speaker: echo.
    static let roomEchoCorrelation: Float = 0.3
    /// Flat windows in a row before echo cancellation treats the mic as behind
    /// headphones. Every echo replay on 2026-11-13 read its first window as
    /// headphones and the next as echo (levels are paired by arrival, not by
    /// capture time), so one window is not enough to stop cancelling.
    static let headphoneWindowsForCancellation = 3
    /// The mic is the user's when it rides this far above the echo's usual share.
    static let ownVoiceMargin: Float = 2.5
    static let echoRatioSamplesNeeded = 5
    /// The voice detector hears speech this long after it began.
    static let voiceOnsetLead: TimeInterval = 0.5
    static let echoRatioLimit = 60
    static let ownVoiceLimit = 400

    // MARK: - Events

    /// A chunk from the speaker's lane at this energy. True when it counts as sound.
    @discardableResult
    mutating func hearSpeakerChunk(rms: Float, at now: Date) -> Bool {
        guard rms > AppConfig.systemAudioEnergyThreshold else { return false }
        lastSpeakerSoundAt = now
        lastSpeakerRMS = rms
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
            // The speaker's sound, not their voice detector: it holds "speech"
            // for over a second after the audio stops, and mic speech in that
            // silence held a finished reply for the speaker's next question
            // (2026-11-13). Windows judges the same way.
            let speakerSounding = now.timeIntervalSince(lastSpeakerSoundAt ?? .distantPast)
                < AppConfig.audioChunkDuration * 1.2
            micOverlapRun = isSpeech && speakerSounding ? micOverlapRun + 1 : 0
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
        lastSpeakerFinalAt = now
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

    // MARK: - Own voice

    /// Mic chunks that are the speaker's echo carry a steady share of the
    /// speaker's own energy: the room, the speakers and the mic fix it. The
    /// user's voice is right at the mic and rides well above it. The share is
    /// learned from the meeting itself, as the middle of the chunks heard while
    /// the speaker played, because most of those are echo alone.
    ///
    /// This is evidence about the audio, not the words. Text matching cannot
    /// tell echo from the user when the speaker's lane has not delivered a
    /// sentence the mic already transcribed, and was deleting the user's own
    /// words when theirs were spliced into the echo.
    mutating func hearMicChunk(rms: Float, isSpeech: Bool, at now: Date) {
        let underSpeaker = isCapturingSpeaker && soundWithin(Self.echoTail, at: now)
        if underSpeaker { judgeRoomEcho(micRMS: rms) }
        guard isSpeech else { return }
        guard underSpeaker else {
            noteOwnVoice(at: now)
            return
        }
        // Nothing of the speaker reaches this mic (headphones): speech under
        // them is the user talking over them. It used to be learned as "the
        // echo level", after which the user's voice no longer counted as theirs.
        if roomEchoes == false {
            noteOwnVoice(at: now)
            return
        }
        let ratio = rms / max(lastSpeakerRMS, 0.0001)
        if echoRatios.count >= Self.echoRatioSamplesNeeded,
           ratio > echoRatios.sorted()[echoRatios.count / 2] * Self.ownVoiceMargin {
            noteOwnVoice(at: now)
            return
        }
        echoRatios.append(ratio)
        echoRatios = Array(echoRatios.suffix(Self.echoRatioLimit))
        if echoLevelKnownAt == nil, echoRatios.count >= Self.echoRatioSamplesNeeded { echoLevelKnownAt = now }
    }

    /// Decide once whether the speaker's sound reaches the mic: echo rises and
    /// falls with their voice, while a mic behind headphones hears only the room.
    /// A level threshold could not tell them apart: real laptop-speaker echo
    /// reached the built-in mic at under 5% of the tap's level and was taken
    /// for headphones (2026-11-02 acoustic test).
    ///
    /// "No echo" stays open to revision: at a lower volume the first window
    /// read as headphones, and for the rest of the meeting every echo counted
    /// as the user's voice (2026-11-02 test, volume 44). A later window that
    /// follows the speaker, or the mic transcribing their words, overturns it.
    private mutating func judgeRoomEcho(micRMS: Float) {
        guard roomEchoes != true else { return }
        echoJudgeSamples.append((lastSpeakerRMS, micRMS))
        guard echoJudgeSamples.count >= Self.roomEchoSamples else { return }
        // A speaker at one steady level says nothing either way: keep looking.
        guard let correlation = Self.levelCorrelation(echoJudgeSamples) else {
            echoJudgeSamples.removeFirst()
            return
        }
        let echoes = correlation >= Self.roomEchoCorrelation
        let wasJudged = roomEchoes != nil
        roomEchoes = echoes
        flatEchoWindows = echoes ? 0 : flatEchoWindows + 1
        echoJudgeSamples.removeAll()
        if !echoes, !wasJudged {
            // What was learned before this was the user's voice or the room.
            echoRatios.removeAll()
            echoLevelKnownAt = nil
        }
    }

    /// The mic transcribed the speaker's own words: their sound reaches it,
    /// whatever the levels said.
    mutating func confirmRoomEchoes() {
        guard roomEchoes != true else { return }
        roomEchoes = true
        flatEchoWindows = 0
        echoJudgeSamples.removeAll()
    }

    /// The room verdict echo cancellation acts on: echo once any evidence says
    /// so, headphones only after several flat windows, undecided (cancel) between.
    var echoVerdictForCancellation: Bool? {
        if roomEchoes == true { return true }
        return flatEchoWindows >= Self.headphoneWindowsForCancellation ? false : nil
    }

    /// Pearson correlation of the speaker's and the mic's chunk levels: 0 for a
    /// flat mic (a silent mic is not following the speaker), nil for a flat
    /// speaker (nothing to follow).
    static func levelCorrelation(_ pairs: [(speaker: Float, mic: Float)]) -> Float? {
        let n = Float(pairs.count)
        guard n > 1 else { return nil }
        let meanS = pairs.reduce(0) { $0 + $1.speaker } / n
        let meanM = pairs.reduce(0) { $0 + $1.mic } / n
        var cov: Float = 0, varS: Float = 0, varM: Float = 0
        for pair in pairs {
            let ds = pair.speaker - meanS, dm = pair.mic - meanM
            cov += ds * dm; varS += ds * ds; varM += dm * dm
        }
        guard varS > 1e-12 else { return nil }
        guard varM > 1e-12 else { return 0 }
        return cov / (varS * varM).squareRoot()
    }

    /// Whether the mic heard something other than the speaker's echo since `date`.
    func micHadOwnVoice(since date: Date) -> Bool {
        ownVoiceTimes.contains { $0 >= date }
    }

    /// Whether the mic heard something other than the speaker's echo inside `range`.
    func micHadOwnVoice(in range: ClosedRange<Date>) -> Bool {
        ownVoiceTimes.contains { range.contains($0) }
    }

    /// Chunks inside `range` that carried the user's own voice.
    func ownVoiceChunks(in range: ClosedRange<Date>) -> Int {
        ownVoiceTimes.reduce(0) { $0 + (range.contains($1) ? 1 : 0) }
    }

    /// When the user's voice first appears inside `range`.
    func firstOwnVoice(in range: ClosedRange<Date>) -> Date? {
        ownVoiceTimes.filter { range.contains($0) }.min()
    }

    /// When the user's voice first appears on the mic at or after `date`.
    func firstOwnVoice(since date: Date) -> Date? {
        ownVoiceTimes.filter { $0 >= date }.min()
    }

    private mutating func noteOwnVoice(at now: Date) {
        ownVoiceTimes.append(now)
        ownVoiceTimes = Array(ownVoiceTimes.suffix(Self.ownVoiceLimit))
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
            && !speakerFinalCoversTheirSound
    }

    /// The speaker's lane delivered a final after their last sound: it has
    /// transcribed everything it heard, so no more of their words can arrive
    /// for the mic's to be compared with.
    var speakerFinalCoversTheirSound: Bool {
        guard let lastSpeakerFinalAt, let lastSpeakerSoundAt else { return false }
        return lastSpeakerFinalAt >= lastSpeakerSoundAt
    }

    static func micTurnOverlappedSpeaker(turnStartedAt: Date?, overlapAt: Date?) -> Bool {
        guard let turnStartedAt, let overlapAt else { return false }
        return overlapAt >= turnStartedAt.addingTimeInterval(-AppConfig.audioChunkDuration)
    }

    /// Whether the speaker's current burst began while the user was still
    /// talking. Only overlapping speech can have bled into the mic.
    func speakerBurstOverlapsMicSpeech(at now: Date) -> Bool {
        guard let speakerBurstStartedAt else { return false }
        // A burst keeps its onset after it ends. Compare its end too, or a
        // later reply waits for a speaker turn that has already finished.
        if let micBurstStartedAt, let lastSpeakerSpeechAt,
           lastSpeakerSpeechAt < micBurstStartedAt.addingTimeInterval(-AppConfig.audioChunkDuration) {
            return false
        }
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

    /// The earliest a streamed turn can have begun, given when the provider
    /// ended it and how long its words ran. A microphone whose voice detector
    /// never goes quiet (room noise, a speaker's echo running into the reply)
    /// has one burst stretching back to the start of the meeting, and a turn
    /// stamped with it was filed above the speaker line it answered.
    static func earliestStreamedOnset(endedAt: Date, speechSeconds: TimeInterval) -> Date {
        endedAt.addingTimeInterval(-(max(0, speechSeconds) + streamedOnsetLagAllowance))
    }

    /// Where a microphone turn's own words begin once the speaker's echo has
    /// been cut from the front of it: when the speaker stopped, not when their
    /// sound first reached the mic.
    func onsetAfterEcho(turnStartedAt: Date) -> Date {
        guard let lastSpeakerSoundAt, turnStartedAt < lastSpeakerSoundAt else { return turnStartedAt }
        return lastSpeakerSoundAt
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
        lastSpeakerFinalAt = nil
        echoRatios.removeAll()
        ownVoiceTimes.removeAll()
        echoLevelKnownAt = nil
        roomEchoes = nil
        flatEchoWindows = 0
        echoJudgeSamples.removeAll()
    }

    /// Speaker capture stopped mid-meeting.
    mutating func forgetSpeaker() {
        lastSpeakerSpeechAt = nil
        lastSpeakerSoundAt = nil
        speakerSoundSpans.removeAll()
        lastSpeakerFinal = nil
        lastSpeakerFinalAt = nil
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
