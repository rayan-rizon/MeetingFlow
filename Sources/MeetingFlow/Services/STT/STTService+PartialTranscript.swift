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
        #if DEBUG
        if !text.isEmpty {
            AppLogger.stt.notice("🧪 micLive \"\(text, privacy: .public)\" own=\"\(ownWords, privacy: .public)\" heardEcho=\(self.micTurnHeardSpeakerEcho, privacy: .public) ownVoice=\(self.micTurnHasOwnVoice, privacy: .public) sounding=\(self.speakerSounding(), privacy: .public) couldBeBleed=\(self.micTurnCouldBeSpeakerBleed, privacy: .public) clear=\(self.micTurn.holdsSpeechClearOfSpeaker, privacy: .public) overlapAt=\(self.attribution.micSpeakerOverlapAt.map { String(format: "%.2f", $0.timeIntervalSinceNow) } ?? "-", privacy: .public) start=\(self.micTurn.startedAt.map { String(format: "%.2f", $0.timeIntervalSinceNow) } ?? "-", privacy: .public) roomEchoes=\(String(describing: self.attribution.roomEchoes), privacy: .public) echoKnown=\(self.attribution.echoLevelKnownAt != nil, privacy: .public) spk=\"\(self.speakerPartialTranscript, privacy: .public)\"")
        }
        #endif
        micPipeline.heldLivePartial = ""
        guard !shouldSuppressMicrophonePartialTranscript(ownWords) else {
            micPipeline.heldLivePartial = ownWords
            if !partialTranscript.isEmpty { partialTranscript = "" }
            reconcileCandidateLiveTranscriptSuppression()
            return
        }

        if partialTranscript != ownWords { partialTranscript = ownWords }
    }

    /// Re-evaluate saved words when the speaker settles, without waiting for another mic event.
    func restoreHeldMicrophonePartialIfReady() {
        let held = micPipeline.heldLivePartial
        guard !held.isEmpty else { return }
        let ownWords = micPartialWithoutSpeakerEcho(held)
        guard !shouldSuppressMicrophonePartialTranscript(ownWords) else { return }
        setMicrophonePartialTranscript(held)
    }

    /// What a live mic line holds besides the speaker's echo: the user's own
    /// words, or nothing when the line is all echo. The echo of a long question
    /// stayed on the user's row, under LISTENING, after the speaker had
    /// finished and their own bubble was already in the transcript.
    func micPartialWithoutSpeakerEcho(_ text: String) -> String {
        guard !text.isEmpty, isSystemAudioServiceRunning else { return text }
        // Overlap and relative loudness do not prove echo: a quiet local voice
        // is still independent speech, especially with headphones.
        guard micTurnHeardSpeakerEcho else { return text }
        let speakerTexts = speakerTextsSinceMicTurnBegan()
        guard !speakerTexts.isEmpty else { return text }
        if Self.isWhollySpeakerBleed(text, speakerTexts: speakerTexts) { return "" }
        return Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) ?? text
    }

    /// What the speaker said while the open mic line ran. A local transcriber
    /// runs seconds behind: a 14s line still held the echo of a speaker line
    /// that had aged out of the recent window, and showed it as the user's
    /// after the speaker had finished (2026-11-02 laptop-speaker test).
    func speakerTextsSinceMicTurnBegan() -> [String] {
        let began = (micTurn.startedAt ?? Date()).addingTimeInterval(-AttributionArbiter.voiceOnsetLead)
        return liveSystemTranscriptCandidates()
            + attribution.recentSpeakerFinals.filter { $0.time >= began }.map(\.text)
    }

    private func shouldSuppressMicrophonePartialTranscript(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let unresolved = isCandidateAttributionPending || speakerHasLiveAttributionPriority()
        let alreadyVisible = !partialTranscript.isEmpty &&
            ComparisonTokens.tokens(text) == ComparisonTokens.tokens(partialTranscript)
        // A reference gap is not new evidence against words already shown.
        // Actual matching speaker text or echo-only audio can still retract them.
        if micPartialOverlapsSpeakerText(text) || micStreamedLineIsEchoOnly { return true }
        return !alreadyVisible && ((unresolved && !microphoneWordsAreDistinct(Self.settledWords(of: text)))
            || micPartialAwaitsSpeakerText(text))
    }

    func shouldSuppressPendingCandidateTranscript() -> Bool {
        guard !partialTranscript.isEmpty else { return !microphoneWordsAreDistinct(micTurn.confirmedText) }
        return micPartialOverlapsSpeakerText(partialTranscript) || micStreamedLineIsEchoOnly
    }

    /// A live lane's open mic line that ran over the speaker's sound with no
    /// voice of the user's in it. Its final is dropped as echo whatever it says
    /// (`applyFinalTranscription`), so it is not shown either: on real laptop
    /// speakers it flashed under "You" until the speaker's lane, a second or two
    /// behind after reopening, had text to compare it with.
    private var micStreamedLineIsEchoOnly: Bool {
        usesStreamingTurnDetection(for: .microphone) && micTurnLooksLikeEchoOnly
    }

    /// A live line without the word still being spoken: "Hi, wh" is "Hi," and
    /// the start of whatever follows, which the speaker's "Hi. What" does not
    /// contradict. A line that ends a sentence is complete as it stands.
    nonisolated static func settledWords(of text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, !".?!。？！؟".contains(last), !text.hasSuffix(" ") else { return trimmed }
        guard let space = trimmed.lastIndex(where: { $0 == " " }) else { return "" }
        return String(trimmed[..<space]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The mic lane transcribes the loudspeaker's echo about as fast as the
    /// speaker's own lane transcribes the speaker, and an idle lane that
    /// resumes is a second or two behind. In that gap the words of the
    /// sentence in progress have no reference, and the sentences before it
    /// only prove the echo is "different" text. Words under the speaker's
    /// sound that the speaker's lane has not yet spoken for wait: they appear
    /// once it has text to compare them with (`restoreHeldMicrophonePartialIfReady`),
    /// or at once if they are plainly the user's own voice.
    ///
    /// The level reading of the user's voice is not enough to show them at
    /// once: on laptop speakers it fired during pure echo, and a lane a second
    /// behind left each new echo sentence on the user's row ("I think you
    /// should quit now.", 2026-11-02 test, AssemblyAI). Words that are plainly
    /// not the speaker's show at once; the rest wait while the speaker talks.
    /// With headphones that only delays words that look like the speaker's.
    private func micPartialAwaitsSpeakerText(_ text: String) -> Bool {
        // Playing, not sounding this instant: a gap between two of their
        // words let the echo through. The room's echo verdict is not trusted
        // here either: it read "headphones" in the first seconds of a
        // laptop-speaker meeting (2026-11-02 test, Smart Saver).
        guard isSystemAudioServiceRunning, isSystemAudioPlayingNow, micTurnHeardSpeakerEcho else { return false }
        // Without the user's voice, only the speaker's sentence in progress is
        // a reference: echo of a sentence their lane has not reached shares no
        // words with the ones it finished, and would pass for the user's own.
        guard micTurnHasOwnVoice else {
            return speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !Self.sharesFewSpeakerWords(text, speakerTexts: speakerTextsSinceMicTurnBegan())
    }

    /// Known remote words can confirm a duplicate; remote volume cannot disprove a reply.
    func microphoneWordsAreDistinct(_ text: String) -> Bool {
        let references = liveSystemTranscriptCandidates()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !references.isEmpty else { return false }
        return !Self.candidateTextMatchesSpeakerText(.init(candidateText: text, speakerTexts: references))
            && !Self.isWhollySpeakerBleed(text, speakerTexts: references)
            && !Self.isSpeakerEchoFragment(text, speakerTexts: references)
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
