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
        // The user's accepted words, with the speaker's echo that follows them cut
        // off by the audio: their lane has not delivered it, so the words cannot
        // say it yet (2026-11-10: "I'm good. Hey!").
        if let accepted = acceptedWordsBeforeEchoSegment(in: text) {
            micPipeline.heldLivePartial = ""
            micPipeline.liveLineRetractedAsEcho = accepted.isEmpty
            if partialTranscript != accepted { partialTranscript = accepted }
            reconcileCandidateLiveTranscriptSuppression()
            return
        }
        let ownWords = micPartialWithoutSpeakerEcho(text)
        #if DEBUG
        if !text.isEmpty {
            AppLogger.stt.notice("🧪 micLive \"\(text, privacy: .public)\" own=\"\(ownWords, privacy: .public)\" heardEcho=\(self.micTurnHeardSpeakerEcho, privacy: .public) ownVoice=\(self.micTurnHasOwnVoice, privacy: .public) sounding=\(self.speakerSounding(), privacy: .public) couldBeBleed=\(self.micTurnCouldBeSpeakerBleed, privacy: .public) clear=\(self.micTurn.holdsSpeechClearOfSpeaker, privacy: .public) overlapAt=\(self.attribution.micSpeakerOverlapAt.map { String(format: "%.2f", $0.timeIntervalSinceNow) } ?? "-", privacy: .public) start=\(self.micTurn.startedAt.map { String(format: "%.2f", $0.timeIntervalSinceNow) } ?? "-", privacy: .public) roomEchoes=\(String(describing: self.attribution.roomEchoes), privacy: .public) echoKnown=\(self.attribution.echoLevelKnownAt != nil, privacy: .public) spk=\"\(self.speakerPartialTranscript, privacy: .public)\"")
        }
        #endif
        micPipeline.heldLivePartial = ""
        // Words that were entirely the speaker's: the row must not keep them.
        // An empty partial between chunks says nothing either way.
        if !text.isEmpty { micPipeline.liveLineRetractedAsEcho = ownWords.isEmpty }
        guard !shouldSuppressMicrophonePartialTranscript(ownWords, rawLine: text) else {
            // The whole line is kept, not just its own words: it is judged again
            // as the speaker's lane catches up (`restoreHeldMicrophonePartialIfReady`).
            micPipeline.heldLivePartial = text
            if !partialTranscript.isEmpty { partialTranscript = "" }
            reconcileCandidateLiveTranscriptSuppression()
            return
        }

        if partialTranscript != ownWords { partialTranscript = ownWords }
    }

    /// Whether the mic segment still being transcribed is the speaker's echo and
    /// `words` read like it. The audio decides, as it does for the segment's
    /// final (`micSegmentIsEchoOnly`): it ran over the speaker's sound and
    /// carried no voice of the user's. Words plainly not the speaker's are the
    /// user's whatever the levels say. Local transcription only: a cloud lane's
    /// turn carries no segment audio.
    func openMicSegmentIsSpeakerEcho(saying words: String) -> Bool {
        guard isSystemAudioServiceRunning, !usesStreamingTurnDetection(for: .microphone),
              let audio = openMicSegmentAudio(), micSegmentIsEchoOnly(audio),
              !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !Self.sharesFewSpeakerWords(words, speakerTexts: liveSystemTranscriptCandidates())
    }

    /// The user's confirmed words from a live line whose open segment is only the
    /// speaker's echo; nil when the segment is not echo, or the line has no tail.
    private func acceptedWordsBeforeEchoSegment(in line: String) -> String? {
        let accepted = liveTextPrefix(source: .microphone, turn: micTurn).trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix(accepted) else { return nil }
        let tail = String(line.dropFirst(accepted.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tail.isEmpty, openMicSegmentIsSpeakerEcho(saying: tail) else { return nil }
        return accepted
    }

    /// Re-evaluate saved words when the speaker settles, without waiting for another mic event.
    func restoreHeldMicrophonePartialIfReady() {
        let held = micPipeline.heldLivePartial
        guard !held.isEmpty else { return }
        let ownWords = micPartialWithoutSpeakerEcho(held)
        guard !shouldSuppressMicrophonePartialTranscript(ownWords, rawLine: held) else { return }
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

    private func shouldSuppressMicrophonePartialTranscript(_ text: String, rawLine: String) -> Bool {
        guard !text.isEmpty else { return false }
        if micLineOutrunsSpeakerLane(own: text, rawLine: rawLine) { return true }
        let unresolved = isCandidateAttributionPending || speakerHasLiveAttributionPriority()
        let alreadyVisible = !partialTranscript.isEmpty &&
            ComparisonTokens.tokens(text) == ComparisonTokens.tokens(partialTranscript)
        // A reference gap is not new evidence against words already shown.
        // Actual matching speaker text or echo-only audio can still retract them.
        if micPartialOverlapsSpeakerText(text) || micStreamedLineIsEchoOnly { return true }
        return !alreadyVisible && ((unresolved && !microphoneWordsAreDistinct(Self.settledWords(of: text)))
            || micPartialAwaitsSpeakerText(text))
    }

    /// The local transcriber is ahead of the speaker's cloud lane. A line that
    /// opens with sentences the speaker's lane already has, and goes on past
    /// them, carries the next of the speaker's words, which the lane has not
    /// reached. Their lane says "Hey, what's up?" while the mic already holds
    /// "Hey, what's up? What are you doing?", and the rest showed as the user's
    /// for the seconds until the speaker's bubble committed (2026-11-10,
    /// Google Translate, Smart Saver). Held only while the speaker still
    /// plays and their lane is still working; it is judged again at every
    /// speaker update, so the user's own words after the echo show as soon as
    /// the lane has caught up or they stop.
    private func micLineOutrunsSpeakerLane(own: String, rawLine: String) -> Bool {
        guard own != rawLine, isSystemAudioServiceRunning, isSystemAudioPlayingNow, micTurnHeardSpeakerEcho else { return false }
        // Between two halves of one sentence their lane is idle for a beat: it
        // had words a moment ago and is the one the mic is waiting on.
        let laneHadWordsJustNow = attribution.lastSpeakerTextAt
            .map { Date().timeIntervalSince($0) < Self.speakerLaneBetweenHalves } ?? false
        return !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || isSystemCloudTranscribing || isSystemTranscribing || laneHadWordsJustNow
    }

    /// How long after its last words the speaker's lane still counts as working
    /// on the sentence in progress while the speaker plays on.
    nonisolated static let speakerLaneBetweenHalves: TimeInterval = 3.0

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
