import Foundation

extension STTService {
    func startSilenceTimer() {
        stopSilenceTimer()
        lastSpeechEndTime = Date()
        isProlongedSilence = false
        silenceTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                self?.handleSilenceTimerTick()
            }
        }
    }

    private func handleSilenceTimerTick() {
        guard isListening, !isSpeechDetected else { return }

        if isModelLoading || isSpeechActiveForSilenceTimer() {
            markRecentSpeechForSilenceTimer()
            return
        }

        markProlongedSilenceIfNeeded()
    }

    private func isSpeechActiveForSilenceTimer() -> Bool {
        micPipeline.isSpeechDetected ||
            systemPipeline.isSpeechDetected ||
            isSystemAudioPlayingNow
    }

    private func markRecentSpeechForSilenceTimer() {
        lastSpeechEndTime = Date()
        if isProlongedSilence {
            isProlongedSilence = false
        }
    }

    private func markProlongedSilenceIfNeeded() {
        guard let lastSpeech = lastSpeechEndTime else { return }
        guard Date().timeIntervalSince(lastSpeech) > 30.0 else { return }
        guard !isProlongedSilence else { return }

        isProlongedSilence = true
        AppLogger.stt.info("🤫 Prolonged silence detected (>30s)")
    }

    func stopSilenceTimer() {
        silenceTimerTask?.cancel()
        silenceTimerTask = nil
        isProlongedSilence = false
    }

    func handlePitchUpdate(_ pitch: Float) {
        guard micPipeline.isSpeechDetected, !isPaused,
              !isCandidateLiveTranscriptSuppressed, !isCandidateAttributionPending else {
            suspendVoiceAnalysis()
            return
        }

        pitchHistory.append(pitch)
        let maxCount = Int(AppConfig.metronomeAnalysisWindow / AppConfig.audioChunkDuration)
        if pitchHistory.count > maxCount {
            pitchHistory.removeFirst()
        }

        updateDeliveryState()
    }

    func calculateWPM(text: String, audioDuration: Double? = nil, now: Date = Date()) {
        guard micPipeline.isSpeechDetected, !isPaused,
              !isCandidateLiveTranscriptSuppressed, !isCandidateAttributionPending else {
            suspendVoiceAnalysis()
            return
        }
        if let audioDuration {
            lastWPM = speechPaceTracker.recordWindow(text: text, seconds: audioDuration, now: now).wordsPerMinute
        } else if let startTime = streamingPaceStartedAt ?? micPipeline.speechStartTime {
            lastWPM = speechPaceTracker.recordCumulative(
                text: text, seconds: now.timeIntervalSince(startTime), now: now
            ).wordsPerMinute
        } else {
            resetVoiceAnalysis()
        }
        updateDeliveryState(now: now)
    }

    func resetVoiceAnalysis() {
        speechPaceTracker.reset()
        streamingPaceStartedAt = nil
        pitchHistory.removeAll()
        lastWPM = 0
        voiceDeliveryState = .good
    }

    func beginStreamingVoiceDelivery(now: Date = Date()) {
        if let start = streamingPaceStartedAt {
            speechPaceTracker.resume(at: now.timeIntervalSince(start))
        } else {
            resetVoiceAnalysis()
            streamingPaceStartedAt = now
        }
    }

    /// Local VAD pauses can occur inside one provider turn. Keep its cumulative
    /// word baseline, but require a fresh sample after speech resumes.
    func suspendVoiceAnalysis() {
        speechPaceTracker.clearFeedback()
        pitchHistory.removeAll()
        lastWPM = 0
        voiceDeliveryState = .good
    }

    /// Refresh from audio ticks too: a stalled recognizer must not leave its
    /// previous pace warning on screen when pitch events are unavailable.
    func refreshVoiceDeliveryState(now: Date = Date()) {
        guard micPipeline.isSpeechDetected, !isPaused,
              !isCandidateLiveTranscriptSuppressed, !isCandidateAttributionPending else {
            suspendVoiceAnalysis()
            return
        }
        updateDeliveryState(now: now)
    }

    private func updateDeliveryState(now: Date = Date()) {
        let pace = speechPaceTracker.current(now: now)
        lastWPM = pace.wordsPerMinute
        if pace.isTooFast {
            voiceDeliveryState = .tooFast
            return
        }

        if pitchHistory.count >= 10 {
            let mean = pitchHistory.reduce(0, +) / Float(pitchHistory.count)
            let variance = pitchHistory.reduce(0) { $0 + pow($1 - mean, 2) } / Float(pitchHistory.count)
            let stdDev = sqrt(variance)

            if stdDev < AppConfig.metronomeMonotoneThreshold {
                voiceDeliveryState = .monotone
                return
            }
        }

        voiceDeliveryState = .good
    }
}
