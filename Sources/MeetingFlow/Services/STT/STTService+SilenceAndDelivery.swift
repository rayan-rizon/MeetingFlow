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
        guard micPipeline.isSpeechDetected else { return }

        pitchHistory.append(pitch)
        let maxCount = Int(AppConfig.metronomeAnalysisWindow / AppConfig.audioChunkDuration)
        if pitchHistory.count > maxCount {
            pitchHistory.removeFirst()
        }

        updateDeliveryState()
    }

    func calculateWPM(text: String) {
        guard let startTime = micPipeline.speechStartTime else { return }
        let elapsed = Date().timeIntervalSince(startTime)
        let wordCount = text.split { $0.isWhitespace || $0.isPunctuation }.count

        if elapsed > 1.0 && wordCount > 2 {
            lastWPM = (Double(wordCount) / elapsed) * 60.0
            updateDeliveryState()
        }
    }

    private func updateDeliveryState() {
        if lastWPM > AppConfig.metronomeMaxWPM {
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
