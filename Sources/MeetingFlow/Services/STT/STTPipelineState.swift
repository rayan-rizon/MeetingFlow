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

    func reset() {
        vad.reset()
        flushSpeech()
        chunkCount = 0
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
    }
}
