import Foundation

/// Live partials on the batch path and suppression of echoed mic captions.
extension STTService {
    // MARK: - Utilities

    func scheduleStreamingPartialIfNeeded(for source: AudioSource) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        guard pipeline.isSpeechDetected, !pipeline.speechFrames.isEmpty else {
            pipeline.partialRefreshQueued = false
            return
        }

        guard shouldStartStreamingPartial(pipeline: pipeline, source: source) else {
            return
        }

        startStreamingPartialTask(pipeline: pipeline, source: source)
    }

    /// The engine that actually runs a live caption pass. For Nova this is the
    /// on-device draft lane whenever it is available, so the cadence, the window
    /// and the per-segment budget below are all the cheap local ones.
    func partialExecutionEngine(for source: AudioSource) -> TranscriptionEngine {
        Self.executionEngine(
            selectedEngine: currentTranscriptionEngine(for: source),
            isFinal: false,
            isLocalDraftLaneAvailable: isLocalDraftLaneAvailable
        )
    }

    func shouldStartStreamingPartial(pipeline: STTPipelineState, source: AudioSource) -> Bool {
        let policy = Self.streamingPartialPolicy(for: partialExecutionEngine(for: source))

        if let maximum = policy.maximumRequestsPerSegment,
           pipeline.streamingPartialRequestCount >= maximum {
            return false
        }

        // Never starve the live transcript by cancelling a decoder that is
        // close to completing. Queue exactly one newest-window refresh instead.
        if pipeline.queueStreamingPartialRefreshIfInFlight() {
            return false
        }

        guard pipeline.hasEnoughNewAudioForStreamingPartial(
            minTotalSeconds: policy.minimumAudioSeconds,
            minNewSeconds: policy.intervalSeconds,
            sampleRate: AppConfig.audioSampleRate
        ) else {
            return false
        }

        return true
    }

    func startStreamingPartialTask(pipeline: STTPipelineState, source: AudioSource) {
        let policy = Self.streamingPartialPolicy(for: partialExecutionEngine(for: source))
        pipeline.partialRefreshQueued = false
        pipeline.streamingPartialRequestCount += 1
        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration

        let maxPartialSamples = Int(policy.windowSeconds * AppConfig.audioSampleRate)
        let samplesToTranscribe = pipeline.partialWindowSamples(maxSamples: maxPartialSamples)
        pipeline.lastTranscribedFrameCount = pipeline.speechFrames.count

        let capturedAt = Date()
        pipeline.partialProcessingTask = Task { [weak self] in
            await self?.transcribe(samples: samplesToTranscribe, isFinal: false, source: source, generation: generation, capturedAt: capturedAt)
            await MainActor.run { [weak self] in
                self?.finishStreamingPartialTask(source: source, generation: generation)
            }
        }
    }

    func finishStreamingPartialTask(source: AudioSource, generation: Int) {
        let activePipeline = source == .microphone ? micPipeline : systemPipeline
        guard activePipeline.transcriptionGeneration == generation else { return }

        activePipeline.partialProcessingTask = nil

        if activePipeline.partialRefreshQueued {
            scheduleStreamingPartialIfNeeded(for: source)
        }
    }

    /// Maps a capture source onto its dedicated Whisper inference lane. Keeping
    /// the two sources in separate lanes is what allows the speaker transcript to
    /// keep streaming while the candidate is also being transcribed.
    nonisolated static func whisperLane(for source: AudioSource) -> WhisperEngine.Lane {
        source == .microphone ? .microphone : .systemAudio
    }

    /// Maps each capture source to an independent Apple Speech actor. A shared
    /// actor has one callback and one serial task chain, which caused the system
    /// transcript to remain at “Listening” whenever microphone work overlapped.
    nonisolated static func appleSpeechEngine(for source: AudioSource) -> AppleSpeechEngine {
        source == .microphone ? .microphone : .systemAudio
    }

    /// Kept as an explicit policy seam so the UI promise has a regression test.
    /// Changing this requires changing the user-visible privacy/cost contract.
    nonisolated static let selectedWhisperPermitsCloudRescue = false

    /// A mic line accepted before the speaker's words arrived turned out to
    /// repeat them. Takes back their sentences only: a line can hold their echo
    /// and then the user's own "Okay, thank you.", and removing it whole lost
    /// the reply whenever the speaker's lane was a few seconds behind. A line
    /// already committed is left alone: its residual would commit a second time.
    func rollBackMicLine(_ text: String, comparedWith speakerTexts: [String]) {
        guard rollbackDuplicate(for: .microphone, text: text) else { return }
        if let residual = Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) {
            if lastMicFinalAudioEnd == nil, Self.speakerBleedOpensLine(text, speakerTexts: speakerTexts) {
                startMicTurnAfterEcho(micTurn)
            }
            micTurn.appendConfirmedText(residual)
            setPartialTranscript(micTurn.confirmedText, for: .microphone)
            return
        }
        if let lastMicFinalAudioEnd {
            closeMicTurnAtEcho(endedAt: lastMicFinalAudioEnd)
            scheduleTurnCommit(source: .microphone)
        }
    }

    @discardableResult
    func rollbackDuplicate(for source: AudioSource, text: String) -> Bool {
        let turn = turnAssembly(for: source)
        guard turn.removeTrailingSegment(text) else { return false }
        if source == .microphone {
            releaseEmptiedMicTurnStart(turn)
            if turn.confirmedText.isEmpty { micPipeline.liveLineRetractedAsEcho = true }
        }
        setPartialTranscript(turn.confirmedText, for: source)
        return true
    }

    /// A mic turn whose only words were the speaker's echo no longer starts
    /// when that echo did. The candidate's reply, said into the same turn,
    /// kept the echo's start and was filed above the question it answered.
    func releaseEmptiedMicTurnStart(_ turn: TurnFinalization) {
        guard turn.confirmedText.isEmpty else { return }
        turn.startedAt = micPipeline.isSpeechDetected ? Date() : nil
        turn.startedDuringSystemAudioActivity = false
    }

    /// The words left of a live-lane mic line once the speaker's echo was cut
    /// from it begin when the echo ended. The turn kept the echo's start, so a
    /// reply the speaker's line had run into was filed above that line.
    func startMicTurnAfterEcho(_ turn: TurnFinalization) {
        guard let start = turn.startedAt else { return }
        turn.startedAt = attribution.onsetAfterEcho(turnStartedAt: start)
    }

    /// A mic segment that held only the speaker's echo ended whatever the user
    /// had said before it, even though the echo kept the voice detector open.
    /// Left open, the turn ran on through the speaker's whole next line, took
    /// the user's next reply too, and was filed above the line that reply
    /// answers. What follows starts a turn of its own.
    func closeMicTurnAtEcho(endedAt: Date) {
        micTurn.speakerOverride = nil
        if micTurn.hasConfirmedText {
            commitPendingTurn(source: .microphone, allowAttributionDeferral: false, closedEarly: true)
        }
        micTurn.startedAt = endedAt
        micTurn.startedDuringSystemAudioActivity = false
        micTurn.holdsSpeechClearOfSpeaker = false
        micTurn.holdsPossibleEcho = false
    }

    /// A pause this long ends a turn when finals keep up. A slow transcriber
    /// returned the first of two replies only after the second had begun, so
    /// speech was active, the commit waited, and the two came out as one.
    func closeMicTurnAcrossPause(before audio: ClosedRange<Date>) {
        guard micTurn.hasConfirmedText, let lastEnd = micTurn.lastSegmentAudioEnd,
              audio.lowerBound.timeIntervalSince(lastEnd) > AppConfig.postTranscriptionCommitDelay else { return }
        commitPendingTurn(source: .microphone, allowAttributionDeferral: false, closedEarly: true)
        micTurn.startedAt = audio.lowerBound
    }

    /// - Parameter around: when the mic audio being compared ran, if it is not
    ///   happening now. A slow transcriber returns it long after.
    func liveSystemTranscriptCandidates(around time: Date? = nil) -> [String] {
        attribution.speakerTexts(
            livePartial: speakerPartialTranscript,
            openTurn: confirmedSpeakerTranscript,
            at: time ?? Date()
        )
    }

    func reconcileCandidateLiveTranscriptSuppression() {
        guard !isReconcilingCandidateLiveTranscript else { return }
        isReconcilingCandidateLiveTranscript = true
        defer { isReconcilingCandidateLiveTranscript = false }

        applyCandidateLiveSuppressionFlag()
        rollbackConfirmedMicDuplicateIfNeeded()
        restoreHeldMicrophonePartialIfReady()
    }

    func applyCandidateLiveSuppressionFlag() {
        let shouldSuppressLiveTranscript = shouldSuppressCandidateLiveTranscriptNow()
        if isCandidateLiveTranscriptSuppressed != shouldSuppressLiveTranscript {
            isCandidateLiveTranscriptSuppressed = shouldSuppressLiveTranscript
        }

        if shouldSuppressLiveTranscript && !partialTranscript.isEmpty {
            micPipeline.heldLivePartial = partialTranscript
            partialTranscript = ""
            AppLogger.stt.debug("🔇 Candidate live transcript hidden while speaker owns the turn")
        } else if !partialTranscript.isEmpty {
            // The speaker's words can reach their own lane after the mic's copy
            // is already on screen: take the copy back out of the line.
            let ownWords = micPartialWithoutSpeakerEcho(partialTranscript)
            if ownWords != partialTranscript {
                if ownWords.isEmpty { micPipeline.liveLineRetractedAsEcho = true }
                partialTranscript = ownWords
            }
        }
    }

    func shouldSuppressCandidateLiveTranscriptNow() -> Bool {
        if isCandidateAttributionPending {
            return shouldSuppressPendingCandidateTranscript()
        }

        return Self.shouldSuppressCandidateLiveTranscript(context: .init(
            match: .init(
                candidateText: partialTranscript,
                speakerTexts: liveSystemTranscriptCandidates()
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: (speakerIsActiveForLiveSuppression() || micTurnHeardSpeakerEcho)
                && micTurnCouldBeSpeakerBleed && !micTurnHasOwnVoice
        ))
    }

    func speakerIsActiveForLiveSuppression() -> Bool {
        isSystemAudioServiceRunning && (
            systemPipeline.isSpeechDetected ||
            isSystemAudioPlayingNow ||
            isSystemCloudTranscribing ||
            isSystemTranscribing ||
            !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    func rollbackConfirmedMicDuplicateIfNeeded() {
        guard let lastMicTranscription = attribution.lastMicFinal, lastMicTranscription.couldBeBleed,
              !lastMicTranscription.isBleedResidual,
              !attribution.micHadOwnVoice(since: lastMicTranscription.time.addingTimeInterval(-15)) else { return }
        guard Self.shouldRollbackCandidateConfirmedTranscript(context: .init(
            match: .init(
                candidateText: lastMicTranscription.text,
                speakerTexts: attribution.provenSpeakerTexts(openTurn: confirmedSpeakerTranscript)
            ),
            systemAudioEnabled: isSystemAudioServiceRunning,
            speakerActivityConfirmed: true
        )) else {
            return
        }

        attribution.forgetMicFinal()
        AppLogger.stt.info("🔇 Rolled back confirmed mic transcript after speaker confirmation")
        rollBackMicLine(
            lastMicTranscription.text,
            comparedWith: attribution.provenSpeakerTexts(openTurn: confirmedSpeakerTranscript)
        )
    }

    func applyStreamingPartial(
        fullPartial: String,
        processedText: String,
        source: AudioSource,
        audioDuration: Double? = nil,
        now: Date = Date()
    ) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        // Keep the exact latest hypothesis available for final recovery. This
        // is intentionally separate from `turn.confirmedText`: it belongs only
        // to the open segment and must not duplicate earlier finalised words.
        pipeline.lastPartialText = processedText

        if source == .systemAudio {
            // Speaker live transcription must keep moving even if the recognizer
            // revises the sentence to something shorter. Applying the candidate-side
            // monotonic anti-shrink rule here causes the speaker bubble to freeze
            // after the first longer revision until the final transcript arrives.
            systemPipeline.partialPeakLength = max(systemPipeline.partialPeakLength, processedText.count)
            systemPipeline.partialPeakLastUpdateTime = Date()
            setPartialTranscript(fullPartial, for: source)
            EventBus.shared.publish(.transcriptionPartial(
                fullPartial,
                confidence: systemTurn.confidence,
                speaker: .interviewer
            ))
            return
        }

        // A hypothesis in another script than the meeting's is never shown: its
        // final is dropped the same way, so the row would only flash it.
        if isOffScriptMicrophoneText(processedText) {
            if !partialTranscript.isEmpty { setPartialTranscript("", for: .microphone) }
            return
        }

        // Candidate partials keep the anti-shrink guard to avoid obvious jumpiness.
        if let lastUpdate = micPipeline.partialPeakLastUpdateTime,
           Date().timeIntervalSince(lastUpdate) > 3.0 {
            micPipeline.partialPeakLength = micPipeline.partialPeakLength / 2
            micPipeline.partialPeakLastUpdateTime = Date()
        }

        let peakTolerance = max(15, micPipeline.partialPeakLength / 3)
        if processedText.count >= micPipeline.partialPeakLength - peakTolerance {
            micPipeline.partialPeakLength = max(micPipeline.partialPeakLength, processedText.count)
            micPipeline.partialPeakLastUpdateTime = Date()
            setPartialTranscript(fullPartial, for: source)
            calculateWPM(text: processedText, audioDuration: audioDuration, now: now)
        }
    }
}
