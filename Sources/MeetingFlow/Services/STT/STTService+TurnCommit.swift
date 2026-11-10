import Foundation

/// Committing the accumulated transcript as a ConversationTurn.
extension STTService {
    // MARK: - Turn Commit (Accumulated Transcript → ConversationTurn)

    /// Schedule a delayed commit of the accumulated transcript.
    /// If speech resumes before the timer fires, the timer is cancelled (in handleAudioChunk).
    /// Cloud engines get a longer window to allow the API round-trip to complete before
    /// the timer fires with an empty buffer.
    func scheduleTurnCommit(source: AudioSource, delayOverride: TimeInterval? = nil) {
        let turn = turnAssembly(for: source)
        let delay = delayOverride ?? Self.commitDelay(.init(
            engine: currentTranscriptionEngine(for: source),
            hasConfirmedText: turn.hasConfirmedText
        ))

        if source == .microphone {
            turnCommitTask = makeTurnCommitTask(source: .microphone, delay: delay, replacing: turnCommitTask)
        } else {
            speakerTurnCommitTask = makeTurnCommitTask(source: .systemAudio, delay: delay, replacing: speakerTurnCommitTask)
        }
    }

    func makeTurnCommitTask(
        source: AudioSource,
        delay: TimeInterval,
        replacing existingTask: Task<Void, Never>?
    ) -> Task<Void, Never> {
        existingTask?.cancel()
        return Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.commitPendingTurn(source: source)
        }
    }

    /// Commit the accumulated transcript as a final ConversationTurn and clear the buffer.
    func commitPendingTurn(
        source: AudioSource,
        allowAttributionDeferral: Bool = true,
        closedEarly: Bool = false
    ) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)
        let facts = TurnCommitFacts(
            // Finals are chained, so what is still running or being said after
            // an echo comes after it and belongs to the next turn.
            isSpeechActive: speechBlocksTurnCommit(pipeline: pipeline, turn: turn) && !closedEarly && !turn.providerFinalReady,
            // Recovered speech counts: it is the start of this turn, and
            // committing without it filed the sentence's end ahead of it.
            pendingFinalCount: closedEarly ? 0 : batchTranscriptionsInFlight(for: source).count,
            hasConfirmedText: turn.hasConfirmedText
        )
        // Attribution is only a question for a microphone line, and gathering it stamps the
        // start of the wait, so it is asked for only once the turn can be committed.
        let decision = turn.requestCommit(facts, now: Date(), attribution: { [self] elapsed in
            attributionContextIfNeeded(source: source, allowed: allowAttributionDeferral, turn: turn, elapsed: elapsed)
        })

        switch decision {
        case .waitForSpeechToSettle:
            markCommitDeferred(for: source)
        case .discardEmptySegment:
            discardEmptySegment(source: source, turn: turn, pipeline: pipeline)
        case .holdForSpeakerWords:
            holdForSpeakerWords()
        case .commit(let asSpeaker):
            // When the wait ends, mic words the speaker never said stay the
            // candidate's. Words that match the speaker fall back to the
            // interviewer unless the local mic was clearly dominant. A later
            // system final is de-duplicated by ConversationContextManager.
            if asSpeaker {
                turn.speakerOverride = .interviewer
                AppLogger.stt.info("🔄 Mic attribution timeout resolved as INTERVIEWER")
            }
            commitTurn(source: source, turn: turn)
        }
    }

    /// A new detector-only segment must not hold a completed answer hostage.
    /// Recognized continuation words and in-flight finals still defer it.
    func speechBlocksTurnCommit(pipeline: STTPipelineState, turn: TurnFinalization) -> Bool {
        guard pipeline === micPipeline, turn.hasConfirmedText else { return pipeline.isSpeechEffectivelyActive }
        // The speaker's echo is not a continuation: it kept the user's finished
        // "I'm good." open for 9s while it played again (2026-11-10).
        return pipeline.isSpeechEffectivelyActive &&
            !pipeline.lastPartialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !openMicSegmentIsSpeakerEcho(saying: pipeline.lastPartialText)
    }

    private func attributionContextIfNeeded(source: AudioSource, allowed: Bool, turn: TurnFinalization, elapsed: TimeInterval) -> CandidateAttributionDeferralContext? {
        guard source == .microphone, allowed else { return nil }
        // Batch finals carry their own audio interval. When that audio was
        // clear of playback, later VAD hangover/noise cannot make it echo.
        if turn.holdsSpeechClearOfSpeaker && !turn.holdsPossibleEcho { return nil }
        return candidateAttributionContext(for: turn, elapsed: elapsed)
    }

    /// Everything the attribution wait needs to know about the microphone line and the speaker
    /// lane. Stamps the start of the wait the first time it is asked.
    private func candidateAttributionContext(for turn: TurnFinalization, elapsed: TimeInterval) -> CandidateAttributionDeferralContext {
        return CandidateAttributionDeferralContext(
            systemAudioEnabled: isSystemAudioServiceRunning,
            hasSpeakerOverride: turn.speakerOverride != nil,
            micClearlyDominant: Self.isMicClearlyDominantForAttribution(.init(
                micLevel: turn.lastSegmentRMS,
                systemAudioLevel: max(systemTurn.lastSegmentRMS, liveSystemAudioLevel)
            )),
            systemSpeechActive: systemPipeline.isSpeechDetected || isSpeakerSpeechActive,
            systemFinalPending: !systemPipeline.finalization.tasks.isEmpty,
            systemTranscribing: isSystemTranscribing || isSystemCloudTranscribing,
            recentSystemActivity: isSystemAudioRecentlyActiveForAttribution,
            elapsed: elapsed,
            startedDuringSystemAudioActivity: turn.startedDuringSystemAudioActivity,
            textDistinctFromSpeaker: !micTurnCouldBeSpeakerBleed || micTextIsDistinctFromSpeaker(),
            systemSpeechOverlapsTurn: attribution.speakerBurstOverlapsMicSpeech(at: Date()),
            hasCurrentSpeakerText: !(speakerPartialTranscript + confirmedSpeakerTranscript)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            echoAwaitsSpeakerText: attribution.echoAwaitsSpeakerText(turnStartedAt: turn.startedAt)
        )
    }

    /// The recognizer heard nothing worth a turn: close the segment without a bubble.
    private func discardEmptySegment(source: AudioSource, turn: TurnFinalization, pipeline: STTPipelineState) {
        endAttributionWait(for: source)
        turn.commitDeferredUntilFinalsComplete = false
        resetTurnTiming(turn)
        // The live row may still show a hypothesis whose final was rejected
        // (a one-word "Friday." under Whisper's short-segment floor). Only
        // the deferred-commit path cleared it, so when the final landed
        // before this commit fired, the word stayed on screen under
        // LISTENING until the next sentence (live test, 2026-10-29).
        guard Self.shouldClearStaleLiveText(
            liveText: partialTranscript(for: source),
            currentHypothesis: pipeline.lastPartialText,
            isSpeechActive: pipeline.isSpeechEffectivelyActive,
            transcriptionsInFlight: batchTranscriptionsInFlight(for: source).count
        ) else { return }
        AppLogger.stt.info("🧹 \(source == .microphone ? "Mic" : "Speaker", privacy: .public): live line had no usable final — cleared")
        setPartialTranscript("", for: source)
        reconcileCandidateLiveTranscriptSuppression()
    }

    private func holdForSpeakerWords() {
        isCandidateAttributionPending = true
        reconcileCandidateLiveTranscriptSuppression()
        AppLogger.stt.debug("⏳ Mic attribution held for system-audio reconciliation")
        scheduleTurnCommit(source: .microphone, delayOverride: AppConfig.speakerAttributionPollInterval)
    }

    /// The wait for the speaker's words is over, one way or the other.
    private func endAttributionWait(for source: AudioSource) {
        guard source == .microphone else { return }
        candidateAttributionDeferralStartedAt = nil
        isCandidateAttributionPending = false
    }

    private func commitTurn(source: AudioSource, turn: TurnFinalization) {
        endAttributionWait(for: source)
        turn.commitDeferredUntilFinalsComplete = false
        let text = textWithoutSpeakerBleedAfterHold(drainConfirmedTranscript(for: source), source: source, turn: turn)
        // A final already in flight when the user turned their voice off.
        guard !text.isEmpty, source == .systemAudio || isMicrophoneTranscriptionEnabled else {
            resetTurnTiming(turn)
            return
        }
        guard !suppressDuplicateMicTurnIfNeeded(text: text, source: source, turn: turn) else {
            resetTurnTiming(turn)
            return
        }
        if source == .microphone, turn.lastSegmentAudioEnd == nil, micTurnMayBeSpeakerEcho(turn) {
            alignMicTurnStartWithOwnVoice(turn)
        }
        publishCommittedTurn(text: text, source: source, turn: turn)
    }

    /// The speaker's words can land only now, after the hold, on a lane that was slow to open.
    /// Their sentences go and the user's stay: suppressing the line whole lost the reply said
    /// over them.
    private func textWithoutSpeakerBleedAfterHold(_ text: String, source: AudioSource, turn: TurnFinalization) -> String {
        guard source == .microphone, isSystemAudioServiceRunning,
              micTurnCouldBeSpeakerBleed || turn.holdsPossibleEcho else { return text }
        let speakerTexts = liveSystemTranscriptCandidates()
        guard let ownWords = Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) else { return text }
        // Cut only now, after the hold, so the turn still starts where the echo did. Live
        // lanes carry no segment times to correct it with.
        if turn.lastSegmentAudioEnd == nil, Self.speakerBleedOpensLine(text, speakerTexts: speakerTexts) {
            startMicTurnAfterEcho(turn)
        }
        turn.speakerOverride = nil
        return ownWords
    }

    private func micTurnMayBeSpeakerEcho(_ turn: TurnFinalization) -> Bool {
        micTurnCouldBeSpeakerBleed || turn.holdsPossibleEcho || micTurnHeardSpeakerEcho
    }

    private func publishCommittedTurn(text: String, source: AudioSource, turn: TurnFinalization) {
        let conversationTurn = buildConversationTurn(text: text, source: source, turn: turn)
        if source == .microphone, isSystemAudioServiceRunning, micTurnMayBeSpeakerEcho(turn) {
            echoSuspectTurnIDs.insert(conversationTurn.id)
            if micTurnHasOwnVoice { echoSuspectsWithOwnVoice.insert(conversationTurn.id) }
        }
        logCommittedTurn(conversationTurn, source: source)
        analyzeCandidateDeliveryIfNeeded(conversationTurn, source: source)
        markLiveTranscriptCommit(source: source)

        EventBus.shared.publish(.transcriptionFinal(conversationTurn))
        scheduleLiveTextClearIfNeeded(text: text, source: source)
        finishCommittedTurn(source: source, turn: turn)
    }

    /// Whether what the microphone transcribed is unlike everything the other
    /// side has said, in whole or in any full sentence: speech of the user's own.
    func micTextIsDistinctFromSpeaker() -> Bool {
        let text = confirmedMicTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let speakerTexts = liveSystemTranscriptCandidates()
        return !Self.candidateTextMatchesSpeakerText(.init(candidateText: text, speakerTexts: speakerTexts))
            && Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) == nil
            && !Self.isWhollySpeakerBleed(text, speakerTexts: speakerTexts)
    }

    func drainConfirmedTranscript(for source: AudioSource) -> String {
        if source == .microphone {
            let text = micTurn.drainConfirmedText()
            turnCommitTask?.cancel()
            turnCommitTask = nil
            return text
        }

        let text = systemTurn.drainConfirmedText()
        speakerTurnCommitTask?.cancel()
        speakerTurnCommitTask = nil
        return text
    }

    func markCommitDeferred(for source: AudioSource) {
        turnAssembly(for: source).commitDeferredUntilFinalsComplete = true
        let label = source == .microphone ? "Mic" : "Speaker"
        AppLogger.stt.info("⏳ \(label): commit deferred while speech or final transcription is active")
    }

    /// The live line was the speaker's echo: the copy held back while they
    /// talked goes too. Left held, it came back on the user's row once the
    /// speaker went quiet, six seconds after their own bubble had the words
    /// (2026-11-02 laptop-speaker test, Soniox).
    private func clearMicLiveLineAsEcho() {
        micPipeline.heldLivePartial = ""
        micPipeline.liveLineRetractedAsEcho = true
        partialTranscript = ""
    }

    /// How long after the speaker's line the mic's verbatim copy of it is echo.
    nonisolated static let verbatimEchoWindow: TimeInterval = 10

    func suppressDuplicateMicTurnIfNeeded(
        text: String,
        source: AudioSource,
        turn: TurnFinalization
    ) -> Bool {
        guard source == .microphone else { return false }

        // The mic's word-for-word copy of what the speaker just said, arriving
        // after their own lane delivered it. The gates below look at the mic
        // turn's timing and level, and let "Do you really think like that?"
        // through as "You" a second after the speaker's identical line
        // (2026-11-02 laptop-speaker test, Soniox).
        let justSaid = liveSystemTranscriptCandidates() + attribution.recentSpeakerFinals
            .filter { Date().timeIntervalSince($0.time) <= Self.verbatimEchoWindow }
            .map(\.text)
        // A word or three of theirs, said over them: "Hi.", "Right now?".
        let isEchoFragment = micTurnMayBeSpeakerEcho(turn) && Self.isSpeakerEchoFragment(text, speakerTexts: justSaid)
        if isSystemAudioServiceRunning, isEchoFragment || Self.isVerbatimSpeakerStretch(text, speakerTexts: justSaid) {
            clearMicLiveLineAsEcho()
            attribution.confirmRoomEchoes()
            turn.finalState = .committed
            AppLogger.stt.info("🔇 Dropped a mic line that repeats the speaker's words verbatim")
            return true
        }

        let hasLiveSpeakerText = !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let recentSpeakerActivity = isSystemAudioRecentlyActiveForAttribution ||
            isSystemAudioFlowing ||
            hasLiveSpeakerText ||
            isSystemCloudTranscribing ||
            isSystemTranscribing

        guard Self.shouldSuppressMicDuplicateInterviewer(context: .init(
            match: .init(
                candidateText: text,
                speakerTexts: liveSystemTranscriptCandidates()
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: recentSpeakerActivity && micTurnCouldBeSpeakerBleed && !micTurnHasOwnVoice
        )) else {
            return false
        }

        clearMicLiveLineAsEcho()
        turn.speakerOverride = .interviewer
        turn.finalState = .committed
        AppLogger.stt.info("🔇 Suppressed mic turn that overlaps live speaker/system transcript")
        return true
    }

    func buildConversationTurn(
        text: String,
        source: AudioSource,
        turn: TurnFinalization
    ) -> ConversationTurn {
        let analysis = QuestionClassifier.shared.analyze(text)
        let category = analysis.category
        let speaker = Self.inferredSpeaker(
            source: source,
            speakerOverride: turn.speakerOverride
        )

        var conversationTurn = ConversationTurn(
            speaker: speaker,
            text: text,
            timestamp: turn.startedAt ?? Date(),
            confidence: turn.confidence,
            detectedLanguage: turn.detectedLanguage,
            questionCategory: category,
            utteranceIntent: analysis.intent,
            transcriptSource: source == .systemAudio
                ? .systemAudio
                : (isSystemAudioServiceRunning ? .microphone : .microphoneOnly),
            speakerIdentityID: turn.speakerIdentityID
        )
        conversationTurn.pauseBefore = turn.providerPauseBefore
        return conversationTurn
    }

    func analyzeCandidateDeliveryIfNeeded(_ conversationTurn: ConversationTurn, source: AudioSource) {
        guard conversationTurn.speaker == .candidate else { return }

        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let duration = pipeline.speechStartTime.map { Date().timeIntervalSince($0) }
        SpeechConfidenceAnalyzer.shared.analyze(segment: conversationTurn.text, speakingDuration: duration)
    }

    func markLiveTranscriptCommit(source: AudioSource) {
        if source == .microphone {
            lastMicCommitTime = Date()
        } else {
            lastSpeakerCommitTime = Date()
        }
    }

    func scheduleLiveTextClearIfNeeded(text: String, source: AudioSource) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard let self else { return }
            let pipeline = source == .microphone ? self.micPipeline : self.systemPipeline
            // Not the raw detector: noise holds it in "speech" for good, and the
            // committed answer then stayed on the live row under LISTENING, shown
            // twice, until the person spoke again (live test, 2026-10-28).
            guard Self.shouldClearLiveTextAfterCommit(
                liveText: self.partialTranscript(for: source),
                committedText: text,
                isSpeechDetected: pipeline.isSpeechEffectivelyActive
            ) else { return }
            self.setPartialTranscript("", for: source)
        }
    }

    func finishCommittedTurn(source: AudioSource, turn: TurnFinalization) {
        if turn.providerFinalReady { setPartialTranscript("", for: source) }
        lastStreamedCommitAt[source] = Date()
        reconcileCandidateLiveTranscriptSuppression()
        turn.speakerOverride = nil
        resetTurnTiming(turn)
        turn.finalState = .committed
        AppLogger.stt.debug("💬 Turn committed — live bubble handoff scheduled")
    }

    func resetTurnTiming(_ turn: TurnFinalization) {
        turn.providerFinalReady = false
        turn.startedAt = nil
        turn.evidenceStartedAt = nil
        turn.providerAudioSpan = nil
        turn.startedDuringSystemAudioActivity = false
        turn.holdsSpeechClearOfSpeaker = false
        turn.holdsPossibleEcho = false
    }

    /// Cancel all pending turn commit tasks.
    func cancelTurnCommitTimers() {
        turnCommitTask?.cancel()
        turnCommitTask = nil
        speakerTurnCommitTask?.cancel()
        speakerTurnCommitTask = nil
        candidateAttributionDeferralStartedAt = nil
        isCandidateAttributionPending = false
    }
}
