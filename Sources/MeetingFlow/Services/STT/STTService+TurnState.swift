import Foundation

extension STTService {
    func turnAssembly(for source: AudioSource) -> TurnFinalization {
        source == .microphone ? micTurn : systemTurn
    }

    func pipeline(for source: AudioSource) -> STTPipelineState {
        source == .microphone ? micPipeline : systemPipeline
    }

    func partialTranscript(for source: AudioSource) -> String {
        source == .microphone ? partialTranscript : speakerPartialTranscript
    }

    /// History plus active, not-yet-committed speech. Stop Meeting originally
    /// read only `ConversationContextManager.history`; final events are added
    /// there on the next main-loop turn, so a quick stop could render visible
    /// speech but publish no report. This is a read-only snapshot and does not
    /// alter the normal turn-commit lifecycle.
    func reportSnapshot(merging history: [ConversationTurn]) -> [ConversationTurn] {
        var snapshot = history.filter { $0.speaker == .candidate || $0.speaker == .interviewer }

        for source in [AudioSource.systemAudio, .microphone] {
            let turn = turnAssembly(for: source)
            guard turn.startedAt != nil else { continue }

            let text = (turn.confirmedText.isEmpty ? partialTranscript(for: source) : turn.confirmedText)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let speaker = Self.inferredSpeaker(source: source, speakerOverride: turn.speakerOverride)
            let sourceMetadata = reportTranscriptSource(for: source)
            let alreadyPresent = snapshot.contains {
                $0.speaker == speaker &&
                    $0.transcriptSource == sourceMetadata &&
                    $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        .caseInsensitiveCompare(text) == .orderedSame
            }
            guard !alreadyPresent else { continue }

            let analysis = QuestionClassifier.shared.analyze(text)
            snapshot.append(ConversationTurn(
                speaker: speaker,
                text: text,
                timestamp: turn.startedAt ?? Date(),
                confidence: turn.confidence,
                detectedLanguage: turn.detectedLanguage,
                questionCategory: analysis.category,
                utteranceIntent: analysis.intent,
                transcriptSource: sourceMetadata
            ))
        }

        return snapshot.sorted { $0.timestamp < $1.timestamp }
    }

    private func reportTranscriptSource(for source: AudioSource) -> TranscriptSource {
        source == .systemAudio
            ? .systemAudio
            : (isSystemAudioServiceRunning ? .microphone : .microphoneOnly)
    }

    func beginCloudRequest(for source: AudioSource) {
        let turn = turnAssembly(for: source)
        turn.cloudInFlightCount += 1
        refreshCloudTranscribing()
    }

    func endCloudRequest(for source: AudioSource) {
        let turn = turnAssembly(for: source)
        turn.cloudInFlightCount = max(0, turn.cloudInFlightCount - 1)
        refreshCloudTranscribing()
    }

    func refreshCloudTranscribing() {
        isCloudTranscribing = Self.isAnyCloudTranscriptionInFlight(.init(
            micCount: micTurn.cloudInFlightCount,
            systemCount: systemTurn.cloudInFlightCount
        ))
        isMicCloudTranscribing = micTurn.cloudInFlightCount > 0
        isSystemCloudTranscribing = systemTurn.cloudInFlightCount > 0
    }
}
