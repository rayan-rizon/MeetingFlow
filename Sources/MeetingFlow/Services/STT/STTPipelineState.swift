import Foundation

/// How much audio a speech segment may hold.
struct SpeechBufferLimits {
    /// A backstop only: a segment is cut long before it reaches it.
    let maxSamples: Int
    /// A segment held open by noise and already handed on keeps just enough
    /// audio to open the next utterance, instead of piling up noise.
    let heldByNoiseMaxSamples: Int

    static var standard: SpeechBufferLimits {
        SpeechBufferLimits(
            maxSamples: Int(AppConfig.maxWhisperContextSeconds * AppConfig.audioSampleRate),
            heldByNoiseMaxSamples: Int(AppConfig.noiseHeldBufferSeconds * AppConfig.audioSampleRate)
        )
    }
}

@MainActor
final class STTPipelineState {
    /// The detector for this source.
    ///
    /// `let`, not `var`: `STTService` hands the *same* instance to the capture
    /// queue that runs `process()`, so reassigning it here would silently
    /// detach detection from `reset()` — the queue would keep driving the old
    /// state machine while this one was reset.
    let vad: VADProcessor

    init(vad: VADProcessor = VADProcessor(), source: AudioSource = .microphone) {
        finalization = TurnFinalization(source: source)
        self.vad = vad
    }

    var speechFrames: [Float] = []
    /// The last chunk the VAD called silence. A word that starts late in a
    /// 0.3s chunk leaves too little energy for that chunk to count as speech,
    /// so it was discarded and the segment began mid-word: "My biggest
    /// weakness is…" was transcribed as "biggest weaknesses…". The segment now
    /// opens with this chunk.
    var preRoll: [Float] = []
    var lastTranscribedFrameCount: Int = 0
    var isSpeechDetected: Bool = false
    var chunkCount: Int = 0
    var partialProcessingTask: Task<Void, Never>?
    let finalization: TurnFinalization
    var partialRefreshQueued: Bool = false
    /// Cloud HTTP captions are charged per request. Keep their per-segment
    /// count so selected-engine policy can enforce a bounded live cadence.
    var streamingPartialRequestCount: Int = 0

    /// Monotonically increasing counter incremented on every new transcription task.
    /// Used to detect and discard stale partial results.
    var transcriptionGeneration: Int = 0

    /// When the current speech segment began.
    var speechStartTime: Date?

    /// Longest partial transcript length seen in the current turn.
    var partialPeakLength: Int = 0

    /// When the peak was last increased.
    var partialPeakLastUpdateTime: Date?

    // MARK: - Streaming partial window

    /// Most recent partial text produced for the current segment.
    var lastPartialText: String = ""
    /// Own words awaiting speaker attribution. Cleared with the segment or its final.
    var heldLivePartial = ""
    /// The live line was all the speaker's echo and was taken back. Until the
    /// user's own words arrive, a mic that is merely busy (room noise keeps the
    /// detector and the transcriber running) is not activity worth keeping the
    /// retracted words on screen for. Not cleared by a new segment: noise opens
    /// those too (2026-11-10 log). Cleared by the user's own words, or a reset.
    var liveLineRetractedAsEcho = false

    /// Per-chunk loudness of the segment in progress, with where each chunk
    /// ends in `speechFrames`. Finds the pause to cut a long segment at.
    var segmentChunkLevels: [(end: Int, rms: Float)] = []

    /// Loudest head cut off the segment in progress. Attribution compares how
    /// loud the microphone was against the speaker channel, and that figure was
    /// only ever taken from the audio left at the end of a segment: a long
    /// answer cut at its last pause left almost nothing to measure.
    var cutHeadPeakRMS: Float = 0

    // MARK: - Speech held open by noise

    /// The voice detector only ends a segment when the mic falls below its energy
    /// threshold. A loud or noisy mic (live test: chunk RMS 0.2–0.5, far above
    /// the 0.010 threshold) holds the segment open forever, so the turn-end path
    /// never ran and answers were never committed. The transcripts themselves are
    /// the better witness: when the recognizer has returned no new words for a
    /// few seconds of audio, the person has stopped talking, whatever the
    /// detector says.
    var wordlessSince: Date?
    var latestWordlessAudioAt: Date?
    private var lastEvidenceText = ""

    /// The words heard so far were handed on for transcription once the speech
    /// was judged over; cleared when new words arrive.
    var heldByNoiseHandled = false

    /// - Parameter audioAt: when the audio the result covers was captured, so a
    ///   slow decoder is judged by what it heard and not by when it answered.
    func recordWordEvidence(text: String, audioAt: Date) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty, words != lastEvidenceText {
            lastEvidenceText = words
            wordlessSince = nil
            latestWordlessAudioAt = nil
            heldByNoiseHandled = false
            return
        }
        if wordlessSince == nil { wordlessSince = audioAt }
        latestWordlessAudioAt = max(latestWordlessAudioAt ?? audioAt, audioAt)
    }

    /// The detector says speech, but the recognizer has heard no new word for
    /// `noNewWordsSpeechEndSeconds` of audio.
    var speechIsHeldByNoise: Bool {
        guard let since = wordlessSince, let latest = latestWordlessAudioAt else { return false }
        return latest.timeIntervalSince(since) >= AppConfig.noNewWordsSpeechEndSeconds
    }

    /// Whether the person is still talking as far as ending a turn is concerned.
    var isSpeechEffectivelyActive: Bool {
        isSpeechDetected && !speechIsHeldByNoise
    }

    func reset() {
        liveLineRetractedAsEcho = false
        vad.reset()
        flushSpeech()
        preRoll = []
        chunkCount = 0
    }

    /// Begin a fresh speech segment.
    func beginSegment() {
        heldLivePartial = ""
        lastPartialText = ""
        streamingPartialRequestCount = 0
        segmentChunkLevels = []
        cutHeadPeakRMS = 0
        wordlessSince = nil
        latestWordlessAudioAt = nil
        lastEvidenceText = ""
        heldByNoiseHandled = false
    }

    /// Audio for the next streaming partial: the most recent `maxSamples` of the
    /// segment in progress.
    ///
    /// This is deliberately a plain suffix. An earlier version froze the text of
    /// an outgrown window and started a fresh one, so the live row could keep
    /// its opening words — but the recognizer has no idea where the previous
    /// window's text ended, so the seam landed mid-word and spliced fragments
    /// together ("'d e   plan for ."). A suffix is always a coherent
    /// transcription of a real span of audio; the only cost is that the head of
    /// a very long unbroken utterance is not shown live, and the final for that
    /// segment restores it in full a moment later.
    func partialWindowSamples(maxSamples: Int) -> [Float] {
        guard speechFrames.count > maxSamples else { return speechFrames }
        return Array(speechFrames.suffix(maxSamples))
    }

    func trimSpeechFrames(maxSamples: Int) {
        guard speechFrames.count > maxSamples else { return }

        let removedCount = speechFrames.count - maxSamples
        speechFrames = Array(speechFrames.suffix(maxSamples))
        segmentChunkLevels = []
        // This offset belongs to the retained buffer. Old samples leaving
        // must not count as newly transcribed audio; keep the unprocessed tail
        // accumulating so caption cadence survives a long speech segment.
        lastTranscribedFrameCount = max(0, lastTranscribedFrameCount - removedCount)
    }

    /// `minNewSeconds` is the spacing *between* passes. Applying it to the first
    /// pass of a segment as well made the opening caption wait for the longer of
    /// the two gates: with Nova's 2.4s interval, nothing appeared for 2.4s of
    /// speech even though 1.0s of audio was already enough to transcribe.
    func hasEnoughNewAudioForStreamingPartial(
        minTotalSeconds: Double,
        minNewSeconds: Double,
        sampleRate: Double
    ) -> Bool {
        let totalAudioSeconds = Double(speechFrames.count) / sampleRate
        guard totalAudioSeconds >= minTotalSeconds else { return false }
        guard lastTranscribedFrameCount > 0 else { return true }

        let newSeconds = Double(speechFrames.count - lastTranscribedFrameCount) / sampleRate
        return newSeconds >= minNewSeconds
    }

    /// Keep the currently decoding partial alive and ask for one fresh pass as
    /// soon as it finishes. Cancelling every 300ms means a slower local decoder
    /// never produces a live hypothesis; the first visible words then arrive
    /// only with the cloud final after the speaker stops.
    @discardableResult
    func queueStreamingPartialRefreshIfInFlight() -> Bool {
        guard let task = partialProcessingTask, !task.isCancelled else { return false }
        partialRefreshQueued = true
        return true
    }

    func resetPartialPeak() {
        partialPeakLength = 0
        partialPeakLastUpdateTime = nil
    }

    /// Discard buffered speech without full VAD reset.
    func flushSpeech() {
        finalization.resetJobs()
        flushSpeechKeepingFinals()
    }

    /// Like `flushSpeech`, but finals already transcribing finish and land.
    func flushSpeechKeepingFinals() {
        speechFrames.removeAll()
        lastTranscribedFrameCount = 0
        isSpeechDetected = false
        partialProcessingTask?.cancel()
        partialProcessingTask = nil
        partialRefreshQueued = false
        streamingPartialRequestCount = 0
        // Keep generations monotonic so a cancelled task from before a reset
        // cannot finalize and remove a newer task with the same identifier.
        transcriptionGeneration += 1
        speechStartTime = nil
        partialPeakLength = 0
        partialPeakLastUpdateTime = nil
        finalization.clearHeads()
        beginSegment()
    }

    // MARK: - The segment buffer

    /// A segment that is just opening starts with the quiet chunk before it.
    func adoptPreRollIfSegmentIsEmpty() {
        if speechFrames.isEmpty {
            speechFrames.append(contentsOf: preRoll)
        }
    }

    /// Take a chunk the detector called speech into the segment. `rms` is
    /// recorded where the chunk ends, so a pause can be found later.
    func appendSpeech(_ chunk: AudioChunk, rms: Float) {
        preRoll = []
        isSpeechDetected = true
        speechFrames.append(contentsOf: chunk.samples)
        segmentChunkLevels.append((end: speechFrames.count, rms: rms))
    }

    /// Quiet audio waiting to open the next segment: the newest few hundred
    /// milliseconds, `AppConfig.speechPreRollSeconds` of them.
    func keepPreRoll(adding chunk: AudioChunk) {
        let limit = Int(AppConfig.speechPreRollSeconds * AppConfig.audioSampleRate)
        preRoll = Array((preRoll + chunk.samples).suffix(limit))
    }

    func boundSpeechBuffer(_ limits: SpeechBufferLimits) {
        trimSpeechFrames(maxSamples: limits.maxSamples)
        if heldByNoiseHandled {
            trimSpeechFrames(maxSamples: limits.heldByNoiseMaxSamples)
        }
    }

    /// The next final's place in line. Generations only increase, so a result
    /// that arrives late cannot be mistaken for a newer one.
    func beginFinalGeneration() -> Int {
        transcriptionGeneration += 1
        return transcriptionGeneration
    }

    /// Cut the first `count` samples off the segment in progress. The rest
    /// continues as the same segment; offsets that pointed into it shift.
    func takeSegmentHead(_ count: Int) -> [Float] {
        let head = Array(speechFrames.prefix(count))
        speechFrames.removeFirst(min(count, speechFrames.count))
        lastTranscribedFrameCount = max(0, lastTranscribedFrameCount - count)
        segmentChunkLevels = segmentChunkLevels
            .filter { $0.end > count }
            .map { (end: $0.end - count, rms: $0.rms) }
        lastPartialText = ""
        return head
    }
}
