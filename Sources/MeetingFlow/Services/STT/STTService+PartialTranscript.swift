import Foundation

extension STTService {
    func setPartialTranscript(_ text: String, for source: AudioSource) {
        if source == .microphone {
            setMicrophonePartialTranscript(text)
        } else {
            speakerPartialTranscript = text
        }

        reconcileCandidateLiveTranscriptSuppression()
    }

    private func setMicrophonePartialTranscript(_ text: String) {
        guard !shouldSuppressMicrophonePartialTranscript(text) else {
            partialTranscript = ""
            reconcileCandidateLiveTranscriptSuppression()
            return
        }

        partialTranscript = text
    }

    private func shouldSuppressMicrophonePartialTranscript(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return speakerSpeechConfirmedForMicSuppression() || micPartialOverlapsSpeakerText(text)
    }

    private func speakerSpeechConfirmedForMicSuppression() -> Bool {
        isSystemAudioServiceRunning &&
            systemPipeline.isSpeechDetected &&
            !Self.isMicDominantForSpeakerPriority(.init(
                micLevel: micLevel,
                systemAudioLevel: systemAudioLevel
            ))
    }

    private func micPartialOverlapsSpeakerText(_ text: String) -> Bool {
        Self.shouldSuppressMicDuplicateInterviewer(context: .init(
            match: .init(
                candidateText: text,
                speakerTexts: liveSystemTranscriptCandidates()
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: recentSpeakerActivityForMicSuppression()
        ))
    }

    private func recentSpeakerActivityForMicSuppression() -> Bool {
        isSystemAudioServiceRunning && (
            isSystemAudioRecentlyActiveForAttribution ||
            isSystemAudioFlowing ||
            isSystemCloudTranscribing ||
            isSystemTranscribing ||
            !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !confirmedSpeakerTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }
}
