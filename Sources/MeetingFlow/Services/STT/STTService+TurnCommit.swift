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
        let context = TurnCommitContext(
            // Finals are chained, so what is still running or being said after
            // an echo comes after it and belongs to the next turn.
            isSpeechActive: pipeline.isSpeechEffectivelyActive && !closedEarly,
            // Recovered speech counts: it is the start of this turn, and
            // committing without it filed the sentence's end ahead of it.
            pendingFinalCount: closedEarly ? 0 : batchTranscriptionsInFlight(for: source).count,
            hasConfirmedText: turn.hasConfirmedText,
            isDeferred: turn.commitDeferredUntilFinalsComplete
        )
        guard !Self.shouldDeferTurnCommit(context) else {
            markCommitDeferred(for: source)
            return
        }

        // A segment the recognizer heard as nothing (a cough, a chair, room
        // noise) must not stay open: its start time was inherited by the
        // candidate's next real sentence, which was then filed seconds too
        // early, above the question it answered, and the empty turn sat in the
        // attribution hold blanking the live line before anyone spoke.
        guard turn.hasConfirmedText else {
            if source == .microphone {
                candidateAttributionDeferralStartedAt = nil
                isCandidateAttributionPending = false
            }
            turn.commitDeferredUntilFinalsComplete = false
            resetTurnTiming(turn)
            // The live row may still show a hypothesis whose final was rejected
            // (a one-word "Friday." under Whisper's short-segment floor). Only
            // the deferred-commit path cleared it, so when the final landed
            // before this commit fired, the word stayed on screen under
            // LISTENING until the next sentence (live test, 2026-10-29).
            if Self.shouldClearStaleLiveText(
                liveText: partialTranscript(for: source),
                currentHypothesis: pipeline.lastPartialText,
                isSpeechActive: pipeline.isSpeechEffectivelyActive,
                transcriptionsInFlight: batchTranscriptionsInFlight(for: source).count
            ) {
                AppLogger.stt.info("🧹 \(source == .microphone ? "Mic" : "Speaker", privacy: .public): live line had no usable final — cleared")
                setPartialTranscript("", for: source)
                reconcileCandidateLiveTranscriptSuppression()
            }
            return
        }

        if source == .microphone, allowAttributionDeferral {
            let startedAt = candidateAttributionDeferralStartedAt ?? Date()
            candidateAttributionDeferralStartedAt = startedAt
            let attributionContext = CandidateAttributionDeferralContext(
                systemAudioEnabled: isSystemAudioServiceRunning,
                hasSpeakerOverride: turn.speakerOverride != nil,
                micClearlyDominant: Self.isMicClearlyDominantForAttribution(.init(
                    micLevel: turn.lastSegmentRMS,
                    systemAudioLevel: max(systemTurn.lastSegmentRMS, liveSystemAudioLevel)
                )),
                systemSpeechActive: systemPipeline.isSpeechDetected || isSpeakerSpeechActive,
                systemFinalPending: !systemPipeline.finalProcessingTasks.isEmpty,
                systemTranscribing: isSystemTranscribing || isSystemCloudTranscribing,
                recentSystemActivity: isSystemAudioRecentlyActiveForAttribution,
                elapsed: Date().timeIntervalSince(startedAt),
                startedDuringSystemAudioActivity: turn.startedDuringSystemAudioActivity,
                textDistinctFromSpeaker: !micTurnCouldBeSpeakerBleed || micTextIsDistinctFromSpeaker(),
                systemSpeechOverlapsTurn: attribution.speakerBurstOverlapsMicSpeech(at: Date()),
                hasCurrentSpeakerText: !(speakerPartialTranscript + confirmedSpeakerTranscript)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                echoAwaitsSpeakerText: attribution.echoAwaitsSpeakerText(turnStartedAt: turn.startedAt)
            )
            if Self.shouldDeferCandidateAttribution(attributionContext) {
                isCandidateAttributionPending = true
                reconcileCandidateLiveTranscriptSuppression()
                AppLogger.stt.debug("⏳ Mic attribution held for system-audio reconciliation")
                scheduleTurnCommit(
                    source: .microphone,
                    delayOverride: AppConfig.speakerAttributionPollInterval
                )
                return
            }

            // When the wait ends, mic words the speaker never said stay the
            // candidate's. Words that match the speaker fall back to the
            // interviewer unless the local mic was clearly dominant. A later
            // system final is de-duplicated by ConversationContextManager.
            if Self.shouldResolveCandidateAsInterviewerAfterDeferral(attributionContext) {
                turn.speakerOverride = .interviewer
                AppLogger.stt.info("🔄 Mic attribution timeout resolved as INTERVIEWER")
            }
        }
        if source == .microphone {
            candidateAttributionDeferralStartedAt = nil
            isCandidateAttributionPending = false
        }

        turn.commitDeferredUntilFinalsComplete = false
        var text = drainConfirmedTranscript(for: source)
        // The speaker's words can land only now, after the hold, on a lane that
        // was slow to open. Their sentences go and the user's stay: suppressing
        // the line whole lost the reply said over them.
        if source == .microphone, isSystemAudioServiceRunning,
           micTurnCouldBeSpeakerBleed || turn.holdsPossibleEcho,
           case let speakerTexts = liveSystemTranscriptCandidates(),
           let ownWords = Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) {
            // Cut only now, after the hold, so the turn still starts where the
            // echo did. Live lanes carry no segment times to correct it with.
            if turn.lastSegmentAudioEnd == nil, Self.speakerBleedOpensLine(text, speakerTexts: speakerTexts) {
                startMicTurnAfterEcho(turn)
            }
            text = ownWords
            turn.speakerOverride = nil
        }
        // A final already in flight when the user turned their voice off.
        guard !text.isEmpty, source == .systemAudio || isMicrophoneTranscriptionEnabled else {
            resetTurnTiming(turn)
            return
        }

        guard !suppressDuplicateMicTurnIfNeeded(text: text, source: source, turn: turn) else {
            resetTurnTiming(turn)
            return
        }

        if source == .microphone, turn.lastSegmentAudioEnd == nil,
           micTurnCouldBeSpeakerBleed || turn.holdsPossibleEcho || micTurnHeardSpeakerEcho {
            alignMicTurnStartWithOwnVoice(turn)
        }
        let conversationTurn = buildConversationTurn(text: text, source: source, turn: turn)
        if source == .microphone, isSystemAudioServiceRunning,
           micTurnCouldBeSpeakerBleed || turn.holdsPossibleEcho || micTurnHeardSpeakerEcho {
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
            let text = confirmedMicTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            confirmedMicTranscript = ""
            turnCommitTask?.cancel()
            turnCommitTask = nil
            return text
        }

        let text = confirmedSpeakerTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        confirmedSpeakerTranscript = ""
        speakerTurnCommitTask?.cancel()
        speakerTurnCommitTask = nil
        return text
    }

    func markCommitDeferred(for source: AudioSource) {
        turnAssembly(for: source).commitDeferredUntilFinalsComplete = true
        let label = source == .microphone ? "Mic" : "Speaker"
        AppLogger.stt.info("⏳ \(label): commit deferred while speech or final transcription is active")
    }

    func suppressDuplicateMicTurnIfNeeded(
        text: String,
        source: AudioSource,
        turn: TurnAssembly
    ) -> Bool {
        guard source == .microphone else { return false }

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

        partialTranscript = ""
        turn.speakerOverride = .interviewer
        turn.finalState = .committed
        AppLogger.stt.info("🔇 Suppressed mic turn that overlaps live speaker/system transcript")
        return true
    }

    func buildConversationTurn(
        text: String,
        source: AudioSource,
        turn: TurnAssembly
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

    func finishCommittedTurn(source: AudioSource, turn: TurnAssembly) {
        lastStreamedCommitAt[source] = Date()
        reconcileCandidateLiveTranscriptSuppression()
        turn.speakerOverride = nil
        resetTurnTiming(turn)
        turn.finalState = .committed
        AppLogger.stt.debug("💬 Turn committed — live bubble handoff scheduled")
    }

    func resetTurnTiming(_ turn: TurnAssembly) {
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
