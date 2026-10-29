import Foundation

extension STTService {
    func setPartialTranscript(_ text: String, for source: AudioSource) {
        if source == .microphone {
            setMicrophonePartialTranscript(text)
        } else {
            speakerPartialTranscript = text
            if !text.isEmpty { lastSpeakerTextAt = Date() }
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
        return isCandidateAttributionPending ||
            speakerHasLiveAttributionPriority() ||
            micPartialOverlapsSpeakerText(text)
    }

    private func speakerHasLiveAttributionPriority() -> Bool {
        guard isSystemAudioServiceRunning else { return false }
        // Direct system capture owns overlapping speech. Loudspeaker bleed can
        // be louder on the mic than the system channel, so mic RMS is not a safe
        // bypass while the speaker source is actively producing/transcribing.
        return systemPipeline.isSpeechDetected ||
            isSystemAudioPlayingNow ||
            isSystemTranscribing ||
            isSystemCloudTranscribing ||
            !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func micPartialOverlapsSpeakerText(_ text: String) -> Bool {
        Self.shouldSuppressMicDuplicateInterviewer(context: .init(
            match: .init(
                candidateText: text,
                speakerTexts: liveSystemTranscriptCandidates()
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: recentSpeakerActivityForMicSuppression() && micTurnCouldBeSpeakerBleed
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
