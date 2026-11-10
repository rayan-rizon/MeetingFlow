import Foundation

/// Transcribing a segment and applying the result to its turn.
extension STTService {
    // MARK: - Transcription

    /// - Parameter generation: The transcription generation counter at the time this task was created.
    ///   For partials, if the current pipeline generation has advanced past this value by the time
    ///   the result arrives, the result is discarded (stale). Finals are always applied.
    func transcribe(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource,
        generation: Int = 0,
        fallbackText: String? = nil,
        capturedAt: Date? = nil,
        isCurrentFinal: @MainActor () -> Bool = { true }
    ) async {
        let durationSeconds = Double(samples.count) / AppConfig.audioSampleRate
        guard Self.shouldAttemptTranscription(.init(seconds: durationSeconds)) else { return }

        let srcName = source == .microphone ? "🎤" : "🔊"
        let turn = turnAssembly(for: source)
        let epoch = listeningEpoch
        #if DEBUG
        if isFinal, source == .microphone, StreamingLaneEngine.debugMicFinalDelay > 0 {
            try? await Task.sleep(for: .seconds(StreamingLaneEngine.debugMicFinalDelay))
        }
        #endif

        AppLogger.stt.info("\(srcName) Transcribing \(String(format: "%.2f", durationSeconds), privacy: .public)s…")

        do {
            guard let rawEnvelope = try await engineEnvelope(
                samples: samples, isFinal: isFinal, source: source,
                durationSeconds: durationSeconds, fallbackText: fallbackText
            ) else { return }

            // Last gate before anything reaches the transcript. The local
            // decoder is pinned to the meeting language, so text in another
            // script coming back from it is a hallucination — the classic
            // Whisper near-silence artifact — and must not be shown.
            guard let envelope = await languageGate.reconcile(.init(
                envelope: rawEnvelope,
                samples: samples,
                isFinal: isFinal,
                source: source,
                // Both local engines are pinned to the meeting's language — the
                // Apple lane by locale, Whisper by decode language — so foreign
                // script coming back from either is a hallucination, not speech.
                origin: rawEnvelope.engine == .nova3 ? .autoDetecting : .pinnedLocal,
                pinnedFallback: nil,
                allowsLocalTranslation: rawEnvelope.engine != .nova3
            )) else {
                return
            }
            guard epoch == listeningEpoch, isCurrentFinal() else {
                AppLogger.stt.info("\(srcName, privacy: .public) Dropped a transcription from a meeting that has ended")
                return
            }

            let resolvedEnvelope = envelopeWithRecoveredFinal(
                envelope, isFinal: isFinal, source: source, samples: samples, fallbackText: fallbackText)
            AppLogger.stt.info("📝 \(srcName) Transcribed \(resolvedEnvelope.text.count, privacy: .public) chars conf=\(resolvedEnvelope.confidence, privacy: .public)")

            guard !Task.isCancelled else { return }
            if !isFinal, let capturedAt, partialExecutionEngine(for: source) != .appleDictation,
               partialIsHeldByNoise(resolvedEnvelope, source: source, capturedAt: capturedAt) {
                return
            }
            guard applyTranscribedSegment(
                resolvedEnvelope, original: envelope, turn: turn,
                request: .init(samples: samples, isFinal: isFinal, source: source, generation: generation,
                               capturedAt: capturedAt, durationSeconds: durationSeconds,
                               liveHypothesis: fallbackText ?? "")) else { return }
            AppLogger.stt.info("📝 \(srcName) Segment appended to accumulated transcript (\(source == .microphone ? self.confirmedMicTranscript.count : self.confirmedSpeakerTranscript.count) chars total)")
        } catch is CancellationError {
            // A superseded partial must leave the visible transcript completely
            // alone. Writing `confirmedText` back here blanked the live row
            // whenever the first partial of a turn was cancelled — the words the
            // user had just seen were replaced by an empty string, and the row
            // stayed frozen until the final landed.
            guard isFinal, epoch == listeningEpoch, isCurrentFinal() else { return }
            guard !turn.confirmedText.isEmpty else { return }
            setPartialTranscript(turn.confirmedText, for: source)
        } catch {
            guard epoch == listeningEpoch, isCurrentFinal() else { return }
            await showTranscriptionFailure(error, isFinal: isFinal, source: source, turn: turn)
        }
    }

    /// The segment's text from the engine, or from the live hypothesis when the engine gave
    /// none or failed. `nil` when there is nothing to use.
    private func engineEnvelope(
        samples: [Float], isFinal: Bool, source: AudioSource, durationSeconds: Double, fallbackText: String?
    ) async throws -> TranscriptionEnvelope? {
        let srcName = source == .microphone ? "🎤" : "🔊"
        do {
            if let envelope = try await segmentTranscriber.transcribe(
                samples: samples, isFinal: isFinal, source: source, durationSeconds: durationSeconds
            ) {
                return envelope
            }
            guard let fallback = recoveredFinalEnvelope(text: fallbackText, source: source) else { return nil }
            AppLogger.stt.warning("⚠️ \(srcName) Final engine returned no envelope; using latest live hypothesis")
            return fallback
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A cloud final can fail after its live caption already made it
            // to the screen. Do not leave that row in LISTENING forever:
            // promote the same-segment hypothesis, if one exists, and let
            // the normal commit/AI path decide whether it is usable.
            guard let fallback = recoveredFinalEnvelope(text: fallbackText, source: source) else { throw error }
            AppLogger.stt.warning("⚠️ \(srcName) Final engine failed; recovered from latest live hypothesis: \(error.localizedDescription, privacy: .public)")
            return fallback
        }
    }

    /// A final pass can legitimately return no words even though the live decoder already
    /// displayed a usable hypothesis. Resolve the final text before the empty-result gate;
    /// otherwise `commitPendingTurn` has nothing to drain and the AI pipeline is never
    /// triggered for that question.
    ///
    /// Not when the final judged the audio non-speech: the live caption came from the same
    /// recognizer on less of that audio, so it is the invented text the final just rejected.
    /// Recovering it committed loudspeaker noise as an extra "speaker" turn.
    private func envelopeWithRecoveredFinal(
        _ envelope: TranscriptionEnvelope, isFinal: Bool, source: AudioSource, samples: [Float], fallbackText: String?
    ) -> TranscriptionEnvelope {
        let srcName = source == .microphone ? "🎤" : "🔊"
        let keepsRejectedHypothesis = isFinal && envelope.wasRejectedAsNonSpeech && source == .microphone
            && Self.rejectedFinalMayKeepHypothesis(hypothesis: fallbackText, samples: samples)
        if keepsRejectedHypothesis {
            AppLogger.stt.info("🗣️ \(srcName, privacy: .public) final rejected as non-speech, but the audio holds a clear voice — keeping the live words")
        }
        let resolvedFinalText = Self.resolvedFinalTranscriptText(
            finalText: envelope.normalizedText,
            fallbackText: isFinal && (!envelope.wasRejectedAsNonSpeech || keepsRejectedHypothesis) ? fallbackText : nil
        )
        guard isFinal, !resolvedFinalText.isEmpty, envelope.normalizedText.isEmpty else { return envelope }
        AppLogger.stt.warning("⚠️ \(srcName) Empty final recovered from latest live hypothesis")
        return TranscriptionEnvelope(
            text: resolvedFinalText,
            confidence: max(envelope.confidence, 0.60),
            detectedLanguage: envelope.detectedLanguage,
            engine: envelope.engine,
            isFinal: true,
            failureReason: envelope.failureReason ?? "empty_final_recovered_from_live_hypothesis"
        )
    }

    /// Whether this partial belongs to speech the noise detector is holding. Records the
    /// word evidence, and lets speech resume once real words arrive.
    private func partialIsHeldByNoise(_ envelope: TranscriptionEnvelope, source: AudioSource, capturedAt: Date) -> Bool {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        guard pipeline.isSpeechDetected else { return false }
        let wasHeldByNoise = pipeline.speechIsHeldByNoise
        pipeline.recordWordEvidence(text: envelope.normalizedText, audioAt: capturedAt)
        if pipeline.speechIsHeldByNoise {
            handleSpeechHeldByNoise(pipeline: pipeline, source: source)
            return true
        }
        if wasHeldByNoise { resumeSpeechAfterNoise(pipeline: pipeline, source: source) }
        return false
    }

    struct TranscribedSegment {
        let samples: [Float]
        let isFinal: Bool
        let source: AudioSource
        let generation: Int
        let capturedAt: Date?
        let durationSeconds: Double
        var liveHypothesis = ""
    }

    /// Whether the segment was added to the turn's transcript.
    private func applyTranscribedSegment(
        _ resolved: TranscriptionEnvelope, original envelope: TranscriptionEnvelope, turn: TurnFinalization, request: TranscribedSegment
    ) -> Bool {
        let source = request.source
        // Read before this result overwrites it: the last live line's.
        let liveGuessConfidence = turn.confidence
        let keepsStockPhrase = source == .microphone && Self.micStockPhraseIsSpoken(
            samples: request.samples,
            couldBeSpeakerBleed: micTurnCouldBeSpeakerBleed
        )
        guard shouldApplyTranscriptionResult(isFinal: request.isFinal, source: source, generation: request.generation),
              let processedText = processedTranscriptionText(from: resolved, keepsStockPhrase: keepsStockPhrase) else {
            return false
        }

        guard let appliedFinal = applyTranscriptionResult(TranscriptionApplication(
            text: processedText,
            envelope: resolved,
            isFinal: request.isFinal,
            source: source,
            turn: turn,
            audioDuration: request.durationSeconds,
            generation: request.generation,
            audioSpan: request.capturedAt.map { $0.addingTimeInterval(-request.durationSeconds)...$0 },
            finalIsUnsureGuess: request.isFinal && envelope.normalizedText.isEmpty
                && liveGuessConfidence < AppConfig.unsureLiveGuessConfidence,
            liveHypothesis: request.isFinal ? request.liveHypothesis : ""
        )) else { return false }
        // The text the turn holds now, which bleed removal may have cut:
        // rolling back the uncut text found nothing to remove.
        return recordFinalTranscriptionForDeduplication(
            appliedFinal,
            source: source,
            capturedAt: request.capturedAt ?? Date()
        )
    }

    private func showTranscriptionFailure(_ error: Error, isFinal: Bool, source: AudioSource, turn: TurnFinalization) async {
        AppLogger.stt.error("❌ STTService error: \(error.localizedDescription, privacy: .public)")
        AppLogger.logError(error, context: "STTService.transcribe", logger: AppLogger.stt)
        let appError = error as? AppError ?? .transcriptionFailed(reason: error.localizedDescription)
        EventBus.shared.publish(.errorOccurred(appError))

        // The error event above reaches the user. The live row is for words
        // said: the provider's raw error there read as a line the user had
        // spoken ("⚠️ Transcription failed: HTTP 402: {…}", 2026-11-02 test).
        guard isFinal else { return }
        setPartialTranscript(turn.confirmedText, for: source)
    }

    func recoveredFinalEnvelope(
        text: String?,
        source: AudioSource
    ) -> TranscriptionEnvelope? {
        guard let text,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return TranscriptionEnvelope(
            text: text,
            confidence: 0.60,
            detectedLanguage: SpokenLanguageDetector.detect(
                text,
                fallback: WhisperModelResolver.currentLanguageCode()
            ),
            engine: partialExecutionEngine(for: source),
            isFinal: true,
            failureReason: "final_recovered_from_live_hypothesis"
        )
    }

    /// A final as it was added to its turn.
    struct AppliedFinal {
        let text: String
        /// The speaker's sentences were cut from the line and these are what
        /// was left: words already judged not to be theirs.
        let isBleedResidual: Bool
        /// Whether this segment could be the speaker's sound at all.
        let couldBeBleed: Bool
        let audioSpan: ClosedRange<Date>?
    }

    struct TranscriptionApplication {
        let text: String
        let envelope: TranscriptionEnvelope
        let isFinal: Bool
        let source: AudioSource
        let turn: TurnFinalization
        var audioDuration: Double? = nil
        var generation: Int = 0
        /// When the segment's audio ran. Nil on the live lanes, whose turn ends
        /// are not tied to local capture, and on recovered speech.
        var audioSpan: ClosedRange<Date>? = nil
        /// The final found no words in the audio and the text is a live
        /// hypothesis the recognizer was itself unsure of.
        var finalIsUnsureGuess = false
        /// The segment's last live line, when the final pass ran over it.
        var liveHypothesis = ""
    }

    func shouldApplyTranscriptionResult(isFinal: Bool, source: AudioSource, generation: Int) -> Bool {
        guard !isFinal else { return true }

        let currentGen = source == .microphone
            ? micPipeline.transcriptionGeneration
            : systemPipeline.transcriptionGeneration
        let currentPartial = partialTranscript(for: source)
        if generation != currentGen && !currentPartial.isEmpty {
            AppLogger.stt.debug("🗑 Discarding stale partial (gen \(generation) < current \(currentGen)) — transcript already visible")
            return false
        }

        return true
    }

    /// The text a final appended to its turn, or nil for a partial or a final
    /// that was all bleed.
    func applyTranscriptionResult(_ application: TranscriptionApplication) -> AppliedFinal? {
        application.turn.detectedLanguage = application.envelope.detectedLanguage
        application.turn.confidence = application.envelope.confidence
        currentLanguage = application.envelope.detectedLanguage

        if application.isFinal {
            return applyFinalTranscription(application)
        }

        applyPartialTranscription(application.text, source: application.source, turn: application.turn, audioDuration: application.audioDuration)
        return nil
    }

    func applyPartialTranscription(_ windowText: String, source: AudioSource, turn: TurnFinalization, audioDuration: Double?) {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let window = Self.streamingPartialPolicy(for: partialExecutionEngine(for: source)).windowSeconds
        let wasWindowed = (audioDuration ?? 0) + 0.05 >= window
        let processedText = wasWindowed
            ? Self.stitchWindowedPartial(previous: pipeline.lastPartialText, window: windowText)
            : windowText
        pipeline.lastPartialText = processedText
        // The segment in progress is the speaker's echo: show the turn's own
        // words without it. The user's earlier answer, still open, used to show
        // the next question's echo appended to it.
        let shownText = source == .microphone && openMicSegmentAudio().map(micSegmentIsEchoOnly) == true
            ? "" : processedText

        // Live text = the turn's finalised segments, plus the recognizer's
        // current hypothesis for the segment in progress.
        let prefix = liveTextPrefix(source: source, turn: turn)
        applyStreamingPartial(
            fullPartial: prefix + shownText,
            processedText: shownText,
            source: source,
            audioDuration: audioDuration
        )
        turn.finalState = .streaming
    }

    /// The text appended to the turn, or nil when the whole final was bleed.
    func applyFinalTranscription(_ application: TranscriptionApplication) -> AppliedFinal? {
        let pipeline = application.source == .microphone ? micPipeline : systemPipeline
        pipeline.resetPartialPeak()
        let audioSpan = application.audioSpan
        let couldBeBleed = application.source == .microphone && micSegmentCouldBeSpeakerBleed(audioSpan)
        // Live lanes: a turn the mic only heard the speaker during is their echo
        // whatever it says; their lane may never deliver the sentence.
        let isEchoOnly = application.source == .microphone && audioSpan == nil && micTurnLooksLikeEchoOnly
        #if DEBUG
        if application.source == .microphone {
            let turn = application.turn
            let span = turn.providerAudioSpan.map { "\(String(format: "%.2f", $0.lowerBound.timeIntervalSinceNow))…\(String(format: "%.2f", $0.upperBound.timeIntervalSinceNow))" } ?? "-"
            AppLogger.stt.notice("🧪 micFinal \"\(application.text, privacy: .public)\" couldBeBleed=\(couldBeBleed, privacy: .public) echoOnly=\(isEchoOnly, privacy: .public) ownVoice=\(self.micTurnHasOwnVoice, privacy: .public) clear=\(turn.holdsSpeechClearOfSpeaker, privacy: .public) overlapped=\(self.micTurnOverlappedSpeaker, privacy: .public) span=\(span, privacy: .public) speakerOverlap=\(turn.providerAudioSpan.map { self.attribution.micAudioOverlapsSpeaker($0) } ?? false, privacy: .public) roomEchoes=\(String(describing: self.attribution.roomEchoes), privacy: .public)")
        }
        #endif

        var text = application.text
        var isBleedResidual = false
        if application.source == .microphone, isSystemAudioServiceRunning, couldBeBleed || isEchoOnly {
            switch filterSpeakerBleed(application, pipeline: pipeline) {
            case .droppedAsEcho: return nil
            case .keptWhole: break
            case .keptResidual(let residual): (text, isBleedResidual) = (residual, true)
            }
        }
        stampMicSegment(application, couldBeBleed: couldBeBleed)
        application.turn.appendConfirmedText(text)
        pipeline.finalization.retireHead(application.generation)
        // A cut segment's head lands while the person is still talking: keep
        // showing the hypothesis for what they have said since.
        let liveTail = pipeline.isSpeechDetected ? pipeline.lastPartialText : ""
        setPartialTranscript(
            (liveTextPrefix(source: application.source, turn: application.turn) + liveTail)
                .trimmingCharacters(in: .whitespaces),
            for: application.source
        )
        attributeFinal(application, text: text, couldBeBleed: couldBeBleed)
        scheduleCommitAfterFinal(application, pipeline: pipeline)
        application.turn.finalState = .finalReady
        return AppliedFinal(
            text: text,
            isBleedResidual: isBleedResidual,
            couldBeBleed: couldBeBleed,
            audioSpan: audioSpan
        )
    }

    private enum SpeakerBleedFilter {
        case droppedAsEcho
        case keptWhole
        case keptResidual(String)
    }

    /// A microphone line that may be the speaker's voice coming back: drop it when it is entirely
    /// theirs, or cut their words from it and keep the candidate's own.
    private func filterSpeakerBleed(
        _ application: TranscriptionApplication, pipeline: STTPipelineState
    ) -> SpeakerBleedFilter {
        let text = application.text
        let audioSpan = application.audioSpan
        let speakerTexts = liveSystemTranscriptCandidates(around: audioSpan?.upperBound)
        if let ownWords = ownWordsTheFinalLost(application, speakerTexts: speakerTexts) {
            AppLogger.stt.info("🔇 The final heard only the speaker's echo; kept the user's words the live pass heard")
            return .keptResidual(ownWords)
        }
        // The final heard no words in this audio, and the unsure live guess
        // it was recovered from is a guess at the speaker's quiet echo
        // ("You're being okay." for "Can you hear me okay?"). A confident
        // live line is a real voice: "Okay, thank you." said over them.
        let isGuessAtEcho = audioSpan != nil && application.finalIsUnsureGuess
        // A local segment the mic only heard the speaker during is their echo
        // whatever Whisper made of it: "Distribute it systems and Kafka" matched
        // no speaker line by text and opened the user's next answer.
        let isEchoSegment = audioSpan.map(micSegmentIsEchoOnly) ?? false
        // The level check misses a voice said over a loud speaker: the user's
        // "My name is…" was dropped as echo while the speaker's lane already
        // held "Hi, what's your name?" (2026-11-02 laptop-speaker test). Words
        // that are plainly not the speaker's outweigh the levels.
        let audioSaysEcho = (isGuessAtEcho || isEchoSegment)
            && !Self.sharesFewSpeakerWords(text, speakerTexts: speakerTexts)
        let wordsSayEcho = Self.isEntirelySpeakerEcho(text, speakerTexts: speakerTexts)
        if wordsSayEcho { attribution.confirmRoomEchoes() }
        if audioSaysEcho || wordsSayEcho {
            AppLogger.stt.info("🔇 Dropped a microphone line that is entirely the speaker's words")
            pipeline.finalization.retireHead(application.generation)
            if let audioSpan {
                closeMicTurnAtEcho(endedAt: audioSpan.upperBound)
            } else {
                releaseEmptiedMicTurnStart(application.turn)
            }
            setPartialTranscript(
                liveTextPrefix(source: .microphone, turn: application.turn).trimmingCharacters(in: .whitespaces),
                for: .microphone
            )
            // Nothing of the line is left: the row must go, not wait on a busy mic.
            if partialTranscript.isEmpty { micPipeline.liveLineRetractedAsEcho = true }
            scheduleTurnCommit(source: .microphone)
            return .droppedAsEcho
        }
        // A leading run of the speaker's words is cut only when the segment's
        // own audio opened on their echo: a reply that repeats the question's
        // words ("Experience with React in production, I…") is the user's.
        let opensOnEcho = audioSpan.map { span in
            micSegmentIsEchoOnly(span.lowerBound...min(span.upperBound,
                                                       span.lowerBound.addingTimeInterval(2 * AttributionArbiter.micEchoOverlap)))
        } ?? false
        guard let residual = Self.textWithoutSpeakerBleed(text, speakerTexts: speakerTexts)
            ?? (opensOnEcho ? Self.textWithoutLeadingSpeakerRun(text, speakerTexts: speakerTexts) : nil)
        else { return .keptWhole }
        AppLogger.stt.info("🔇 Removed speaker bleed from the microphone line, kept the candidate's own words")
        // Live lanes give no segment times. The turn's start was the
        // echo's; the words left follow it.
        if audioSpan == nil, Self.speakerBleedOpensLine(text, speakerTexts: speakerTexts) {
            startMicTurnAfterEcho(application.turn)
        }
        return .keptResidual(residual)
    }

    /// A local final over a segment the user spoke into while the speaker
    /// played can come back as the louder echo alone. The live pass over the
    /// same audio heard "My name is Raya." and the final "Hi, what's your
    /// name? What are you doing right now?" (2026-11-02 laptop-speaker test,
    /// Smart Saver). When the user's voice was in the segment, the final is
    /// mostly the speaker's words and the live line plainly is not, the live
    /// line is what the user said.
    private func ownWordsTheFinalLost(_ application: TranscriptionApplication, speakerTexts: [String]) -> String? {
        let live = application.liveHypothesis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let audio = application.audioSpan, !live.isEmpty,
              Self.sharesFewSpeakerWords(live, speakerTexts: speakerTexts),
              !Self.sharesFewSpeakerWords(application.text, speakerTexts: speakerTexts) else { return nil }
        let lead = AttributionArbiter.voiceOnsetLead
        guard attribution.micHadOwnVoice(in: audio.lowerBound.addingTimeInterval(-lead)...audio.upperBound) else { return nil }
        return Self.textWithoutSpeakerBleed(live, speakerTexts: speakerTexts) ?? live
    }

    /// Every word of the line is the speaker's, whole or as a fragment of what they said.
    private static func isEntirelySpeakerEcho(_ text: String, speakerTexts: [String]) -> Bool {
        isWhollySpeakerBleed(text, speakerTexts: speakerTexts) || isSpeakerEchoFragment(text, speakerTexts: speakerTexts)
    }

    /// Where a microphone segment sits in the turn, and whether it may hold the speaker's echo.
    private func stampMicSegment(_ application: TranscriptionApplication, couldBeBleed: Bool) {
        let turn = application.turn
        if application.source == .microphone, let audioSpan = application.audioSpan {
            closeMicTurnAcrossPause(before: audioSpan)
            turn.lastSegmentAudioEnd = audioSpan.upperBound
            if !couldBeBleed {
                // Echo may have held this turn open past when these words began.
                if !turn.hasConfirmedText, turn.startedAt.map({ $0 > audioSpan.lowerBound }) ?? true {
                    turn.startedAt = audioSpan.lowerBound
                }
                turn.holdsSpeechClearOfSpeaker = true
            }
        }
        if couldBeBleed { turn.holdsPossibleEcho = true }
    }

    private func attributeFinal(_ application: TranscriptionApplication, text: String, couldBeBleed: Bool) {
        if application.source == .microphone {
            updateMicSpeakerOverride(
                text: text,
                confidence: application.envelope.confidence,
                turn: application.turn,
                couldBeBleed: couldBeBleed
            )
        } else {
            application.turn.speakerOverride = .interviewer
        }
    }

    private func scheduleCommitAfterFinal(_ application: TranscriptionApplication, pipeline: STTPipelineState) {
        let commitDelay = Self.postFinalCommitDelay(.init(
            isInterviewerTurn: Self.inferredSpeaker(
                source: application.source,
                speakerOverride: application.turn.speakerOverride
            ) == .interviewer,
            text: application.turn.confirmedText,
            intent: QuestionClassifier.shared.analyze(application.turn.confirmedText).intent
        ))
        // Speech judged over by the recognizer, not by a detector that noise keeps
        // open: the silence was already observed, so do not wait it out again.
        let delay = pipeline.speechIsHeldByNoise ? min(commitDelay, AppConfig.noiseEndCommitDelay) : commitDelay
        scheduleTurnCommit(source: application.source, delayOverride: delay)
    }

    func updateMicSpeakerOverride(text: String, confidence: Float, turn: TurnFinalization, couldBeBleed: Bool) {
        guard couldBeBleed else {
            turn.speakerOverride = nil
            return
        }
        // A reply that says something of its own is never the speaker's line,
        // however many of its words it reuses.
        // Judged on everything the turn holds: an echo segment appended to the
        // user's reply is not the whole turn, and relabelling on it filed the
        // reply under "Speaker".
        let judged = turn.confirmedText.isEmpty ? text : turn.confirmedText
        let similarityToSystem = attribution.lastSpeakerFinal.map {
            Self.isDistinctReply(judged, to: $0.text) ? 0 : Self.textSimilarity(.init(lhs: $0.text, rhs: judged))
        } ?? 0
        let context = RelabelContext(
            systemAudioEnabled: isSystemAudioServiceRunning,
            recentSystemActivity: isSystemAudioRecentlyActiveForAttribution || isSystemAudioFlowing,
            textSimilarity: similarityToSystem,
            micRMS: turn.lastSegmentRMS,
            systemAudioLevel: max(liveSystemAudioLevel, AppConfig.systemAudioEnergyThreshold),
            confidence: confidence
        )

        if Self.shouldRelabelMicAsInterviewer(context: context) {
            turn.speakerOverride = .interviewer
            AppLogger.stt.info("🔄 Mic transcription re-labeled as INTERVIEWER (system audio overlap)")
        } else {
            turn.speakerOverride = nil
        }
    }

    /// - Parameter capturedAt: when the audio behind `text` finished, not when its
    ///   transcript arrived. The large local Whisper model takes 6-10s for a 3s
    ///   segment on an M1, so measuring the window at arrival let real bleed of
    ///   the other person's question fall outside it and be committed twice.
    func recordFinalTranscriptionForDeduplication(_ applied: AppliedFinal, source: AudioSource, capturedAt: Date) -> Bool {
        let text = applied.text
        if source == .microphone {
            guard recordMicFinalTranscription(applied, capturedAt: capturedAt) else { return false }
        }

        if source == .systemAudio {
            recordSystemFinalTranscription(text, capturedAt: capturedAt)
        }

        return true
    }

    func recordMicFinalTranscription(_ applied: AppliedFinal, capturedAt: Date) -> Bool {
        // What is left after the speaker's sentences were cut is the
        // candidate's. A whole-line comparison then deleted the reply itself:
        // "Yes, I can hear you." after the echo of "Can you hear me okay?".
        let text = applied.text
        lastMicFinalAudioEnd = applied.audioSpan?.upperBound
        switch attribution.recordMicFinal(
            text,
            capturedAt: capturedAt,
            couldBeBleed: applied.couldBeBleed,
            isBleedResidual: applied.isBleedResidual
        ) {
        case .kept:
            return true
        case .spansSpeakerFinals:
            AppLogger.stt.info("Suppressing mic bleed spanning multiple system transcript segments")
        case .repeatsSpeakerFinal:
            AppLogger.stt.info("🔇 Suppressing duplicate mic transcription (matches recent system audio)")
        }
        attribution.confirmRoomEchoes()
        rollbackDuplicate(for: .microphone, text: text)
        if let audioSpan = applied.audioSpan {
            closeMicTurnAtEcho(endedAt: audioSpan.upperBound)
            scheduleTurnCommit(source: .microphone)
        }
        return false
    }

    func recordSystemFinalTranscription(_ text: String, capturedAt: Date) {
        if let micCopy = attribution.recordSpeakerFinal(text, capturedAt: capturedAt, at: Date()) {
            AppLogger.stt.info("🔇 Replacing duplicate mic transcription with system audio")
            rollBackMicLine(micCopy, comparedWith: [text])
        }
        reclaimCommittedMicEcho()
    }

    func appleTranscriptionEnvelope(
        samples: [Float],
        source: AudioSource,
        isFinal: Bool
    ) async throws -> TranscriptionEnvelope {
        let engine = Self.appleSpeechEngine(for: source)
        try await ensureAppleSpeechModelLoaded(engine: engine, source: source)
        await engine.configure(languageCode: WhisperModelResolver.currentLanguageCode())
        await installApplePartialCallback(on: engine, source: source)

        do {
            let result = try await engine.transcribe(samples, supersedeActive: !isFinal)
            await engine.setOnPartial(nil)
            return TranscriptionEnvelope(result: result, engine: .appleDictation)
        } catch {
            await engine.setOnPartial(nil)
            throw error
        }
    }

    func ensureAppleSpeechModelLoaded(
        engine: AppleSpeechEngine,
        source: AudioSource
    ) async throws {
        let loaded = await engine.isLoaded
        guard !loaded else { return }

        AppLogger.stt.info("⏳ Preparing Apple Dictation lane for \(source.rawValue, privacy: .public)…")
        isModelLoading = true
        defer { isModelLoading = false }
        try await engine.loadModel()
    }

    func installApplePartialCallback(
        on engine: AppleSpeechEngine,
        source: AudioSource
    ) async {
        let capturedSource = source
        await engine.setOnPartial { @Sendable [weak self] partialText in
            Task { @MainActor in
                self?.handleApplePartial(partialText, source: capturedSource)
            }
        }
    }

    func handleApplePartial(_ partialText: String, source: AudioSource) {
        if let last = lastApplePartialUpdateTime[source],
           Date().timeIntervalSince(last) < applePartialThrottleInterval {
            return
        }
        lastApplePartialUpdateTime[source] = Date()

        let turn = turnAssembly(for: source)
        let prefix = liveTextPrefix(source: source, turn: turn)
        let fullPartial = prefix + partialText

        if !partialText.isEmpty {
            applyStreamingPartial(
                fullPartial: fullPartial,
                processedText: partialText,
                source: source
            )
        }
    }

    /// Re-runs the local recognizer in translate mode.
    var languageGate: TranscriptLanguageGate {
        TranscriptLanguageGate(translate: { [weak self] samples, isFinal, source in
            try await self?.ensureWhisperModelLoaded()
            return try await WhisperEngine.shared.transcribe(
                samples,
                isFinal: isFinal,
                lane: Self.whisperLane(for: source),
                translateToEnglish: true
            )
        })
    }

    var segmentTranscriber: SegmentTranscriber {
        SegmentTranscriber(host: self, recognizers: SegmentRecognizers(
            batch: { samples, isFinal in
                try await BatchTranscriptionEngine.shared.transcribe(samples, isFinal: isFinal)
            },
            whisper: { samples, isFinal, source in
                try await WhisperEngine.shared.transcribe(samples, isFinal: isFinal, lane: Self.whisperLane(for: source))
            },
            apple: { [weak self] samples, source, isFinal in
                guard let self else { throw CancellationError() }
                return try await self.appleTranscriptionEnvelope(samples: samples, source: source, isFinal: isFinal)
            },
            loadWhisper: { [weak self] in try await self?.ensureWhisperModelLoaded() }
        ))
    }

    func ensureWhisperModelLoaded() async throws {
        let model = WhisperModelResolver.resolvedModel()
        guard !(await WhisperEngine.shared.isLoaded(model)) else { return }

        AppLogger.stt.info("⏳ Loading Whisper model…")
        isModelLoading = true
        defer { isModelLoading = false }

        try? await Task.sleep(nanoseconds: 50_000_000)
        try await WhisperEngine.shared.loadModel(model)
    }
}
