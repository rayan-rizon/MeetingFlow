import Foundation

extension STTService {
    func setPartialTranscript(_ text: String, for source: AudioSource) {
        if source == .microphone {
            setMicrophonePartialTranscript(text)
        } else {
            // `@Published` fires on equal writes; clearing an already-empty
            // partial happens on every discard path and re-rendered the overlay.
            if speakerPartialTranscript != text { speakerPartialTranscript = text }
            if !text.isEmpty { attribution.hearSpeakerText(at: Date()) }
        }

        reconcileCandidateLiveTranscriptSuppression()
    }

    private func setMicrophonePartialTranscript(_ text: String) {
        let ownWords = micPartialWithoutSpeakerEcho(text)
        guard !shouldSuppressMicrophonePartialTranscript(ownWords) else {
            if !partialTranscript.isEmpty { partialTranscript = "" }
            reconcileCandidateLiveTranscriptSuppression()
            return
        }

        if partialTranscript != ownWords { partialTranscript = ownWords }
    }

    /// What a live mic line holds besides the speaker's echo: the user's own
    /// words, or nothing when the line is all echo. The echo of a long question
    /// stayed on the user's row, under LISTENING, after the speaker had
    /// finished and their own bubble was already in the transcript.
    func micPartialWithoutSpeakerEcho(_ text: String) -> String {
        guard !text.isEmpty, isSystemAudioServiceRunning else { return text }
        // Nothing but their echo, whether or not their lane has delivered these
        // words: the audio says so.
        if micTurnLooksLikeEchoOnly { return "" }
        guard micTurnHeardSpeakerEcho else { return text }
        let speakerTexts = liveSystemTranscriptCandidates()
        guard !speakerTexts.isEmpty else { return text }
        if Self.isWhollySpeakerBleed(text, speakerTexts: speakerTexts) { return "" }
        return Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) ?? text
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
            speakerActivityConfirmed: (recentSpeakerActivityForMicSuppression() || micTurnHeardSpeakerEcho)
                && micTurnCouldBeSpeakerBleed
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
