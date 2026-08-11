import Foundation

@MainActor
final class STTPipelineState {
    var vad: VADProcessor

    init(vad: VADProcessor = VADProcessor()) {
        self.vad = vad
    }

    var speechFrames: [Float] = []
    var lastTranscribedFrameCount: Int = 0
    var isSpeechDetected: Bool = false
    var chunkCount: Int = 0
    var partialProcessingTask: Task<Void, Never>?
    var finalProcessingTasks: [Int: Task<Void, Never>] = [:]
    var latestFinalProcessingTask: Task<Void, Never>?
    var latestFinalGeneration: Int?
    var partialRefreshQueued: Bool = false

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

    func reset() {
        vad.reset()
        flushSpeech()
        chunkCount = 0
    }

    /// Begin a fresh speech segment.
    func beginSegment() {
        lastPartialText = ""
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

        speechFrames = Array(speechFrames.suffix(maxSamples))
        lastTranscribedFrameCount = min(lastTranscribedFrameCount, speechFrames.count)
    }

    func hasEnoughNewAudioForStreamingPartial(
        minTotalSeconds: Double,
        minNewSeconds: Double,
        sampleRate: Double
    ) -> Bool {
        let newFrames = speechFrames.count - lastTranscribedFrameCount
        let newSeconds = Double(newFrames) / sampleRate
        let totalAudioSeconds = Double(speechFrames.count) / sampleRate
        return totalAudioSeconds >= minTotalSeconds && newSeconds >= minNewSeconds
    }

    func resetPartialPeak() {
        partialPeakLength = 0
        partialPeakLastUpdateTime = nil
    }

    /// Discard buffered speech without full VAD reset.
    func flushSpeech() {
        speechFrames.removeAll()
        lastTranscribedFrameCount = 0
        isSpeechDetected = false
        partialProcessingTask?.cancel()
        partialProcessingTask = nil
        finalProcessingTasks.values.forEach { $0.cancel() }
        finalProcessingTasks.removeAll()
        latestFinalProcessingTask = nil
        latestFinalGeneration = nil
        partialRefreshQueued = false
        // Keep generations monotonic so a cancelled task from before a reset
        // cannot finalize and remove a newer task with the same identifier.
        transcriptionGeneration += 1
        speechStartTime = nil
        partialPeakLength = 0
        partialPeakLastUpdateTime = nil
        beginSegment()
    }
}
