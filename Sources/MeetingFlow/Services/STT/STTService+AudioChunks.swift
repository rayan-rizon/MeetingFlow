import Foundation

/// A stretch of audio waiting for its final transcript.
struct FinalSegment {
    let samples: [Float]
    /// Its place in line (see `STTPipelineState.beginFinalGeneration`).
    let generation: Int
    /// What the live hypothesis said, kept in case the final comes back empty.
    let fallbackText: String
    /// When the audio was captured, so a slow decoder is judged by what it heard.
    let capturedAt: Date
}

/// The audio chunk path: voice decisions, segment cutting, finishing a segment.
extension STTService {
    // MARK: - Audio Chunk Processing

    /// - Parameter decision: the voice-activity verdict for this chunk, already
    ///   computed on the source's serial capture queue. Passed in rather than
    ///   derived here so the main actor never runs the detector; see ``vads``.
    func handleAudioChunk(
        _ chunk: AudioChunk,
        precomputedRMS: Float = -1.0,
        decision: VADDecision,
        source: AudioSource
    ) {
        guard ChunkRoute.admits(
            source: source,
            isPaused: isPaused,
            microphoneTranscribed: isMicrophoneTranscriptionEnabled,
            microphoneMutedInCall: isMicrophoneMutedInCall()
        ) else { return }
        observe(chunk, precomputedRMS: precomputedRMS, decision: decision, source: source)

        let pipeline = pipeline(for: source)
        let turn = turnAssembly(for: source)
        switch ChunkRoute.of(
            droppedAsBleed: shouldDropMicrophoneChunk(chunk, precomputedRMS: precomputedRMS, source: source),
            streams: usesStreamingTurnDetection(for: source),
            isSpeech: decision.isSpeech
        ) {
        case .dropAsBleed:
            // The stream still has to stay continuous for Flux — a gap is a
            // stalled turn, not a quiet one — and the silence pump covers
            // exactly this.
            pipeline.preRoll = []
            finalizeChunkState(pipeline: pipeline, source: source)
        case .streamToSocket:
            handleStreamingAudioChunk(chunk, precomputedRMS: precomputedRMS, decision: decision, source: source)
        case .speech:
            handleSpeechChunk(chunk, pipeline: pipeline, turn: turn, source: source)
            finalizeChunkState(pipeline: pipeline, source: source)
        case .silence:
            handleSilence(chunk, pipeline: pipeline, turn: turn, source: source)
            finalizeChunkState(pipeline: pipeline, source: source)
        }
    }

    /// The VAD observes EVERY frame, before any suppression decision.
    ///
    /// Bleed suppression used to `return` ahead of this, which starved the
    /// detector of the very frames it needed: `isSpeechDetected` could never
    /// become true, so the "candidate is mid-sentence, keep collecting" guard
    /// inside the suppression rule could never engage, so the next chunk was
    /// dropped too. Once the other person had made any sound, the microphone
    /// was locked out until the candidate happened to out-shout them — which is
    /// why the candidate's line lagged far behind the speaker's.
    ///
    /// That property is preserved now that detection runs on the capture queue:
    /// it is driven by *arrival*, upstream of every rule in `handleAudioChunk`,
    /// so no suppression path can skip a frame.
    private func observe(_ chunk: AudioChunk, precomputedRMS: Float, decision: VADDecision, source: AudioSource) {
        recordPipelineLag(for: chunk, source: source)
        if source == .systemAudio {
            processSystemAudioEnergy(from: chunk, precomputedRMS: precomputedRMS)
        }

        pipeline(for: source).chunkCount += 1
        handleVADDecision(decision, source: source)
        if source == .microphone {
            let level = Self.level(of: chunk.samples, precomputed: precomputedRMS)
            publishMicLevel(level)
            attribution.hearMicChunk(rms: level, isSpeech: decision.isSpeech, at: Date())
        }
    }

    /// A quiet chunk on the batch path: it may end the segment in progress, and
    /// it waits as the pre-roll that opens the next one.
    private func handleSilence(_ chunk: AudioChunk, pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        switch Self.speechEndAction(
            isSpeechDetected: pipeline.isSpeechDetected,
            hasBufferedSpeech: !pipeline.speechFrames.isEmpty
        ) {
        case .finishSegment:
            finishSpeechSegment(pipeline: pipeline, turn: turn, source: source)
        case .finishFullyCutSegment:
            finishFullyCutSpeechSegment(pipeline: pipeline, turn: turn, source: source)
        case .stayIdle:
            markSpeechInactive(pipeline: pipeline, source: source)
        }
        pipeline.keepPreRoll(adding: chunk)
    }

    func handleStreamingAudioChunk(_ chunk: AudioChunk, precomputedRMS: Float, decision: VADDecision, source: AudioSource) {
        let pipeline = pipeline(for: source)
        let turn = turnAssembly(for: source)
        // Drive idle-lane suspension from the local VAD, which observes
        // every chunk whether or not the socket is open. Speech onset on a
        // suspended lane reopens it; the chunk still goes to `send` below,
        // which parks it in the pre-roll ring until the socket is live.
        if decision.isSpeech {
            if lanes.hearSpeech(on: source, at: Date()) { laneSuspension.resume(source) }
        }
        // Flux is a continuous socket with its own turn detection, so the
        // whole stream goes out — including the silence our VAD would have
        // trimmed, which is exactly what the model uses to decide a turn has
        // ended. The VAD above still runs, but only to drive levels, speaker
        // activity and mic-suppression state for the UI.
        // Synchronous and ordered — see `StreamingLaneEngine.send`. Wrapping
        // this in `Task {}` let consecutive frames race each other to the
        // socket.
        Self.streamingEngine(
            for: source,
            kind: activeStreamingKind
        ).send(chunk.samples)

        if decision.isSpeech {
            noteStreamingSpeech(
                level: Self.level(of: chunk.samples, precomputed: precomputedRMS),
                pipeline: pipeline,
                turn: turn,
                source: source
            )
        } else {
            markSpeechInactive(pipeline: pipeline, source: source)
        }
        finalizeChunkState(pipeline: pipeline, source: source)
    }

    /// A speech frame on a streamed lane.
    ///
    /// Speaker attribution compares how loud this lane was against the other
    /// one. That figure is normally captured in `finishSpeechSegment`, which
    /// Flux bypasses entirely — so it sat at zero, every microphone turn looked
    /// silent next to the speaker, and the candidate's own speech was relabelled
    /// as the other person. Track the loudest speech frame of the turn here.
    func noteStreamingSpeech(level: Float, pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        turn.lastSegmentRMS = max(turn.lastSegmentRMS, level)

        guard !pipeline.isSpeechDetected else { return }
        if source == .microphone { beginStreamingVoiceDelivery() }
        pipeline.isSpeechDetected = true
        if source == .microphone { isSpeechDetected = true }
    }

    /// The loudness of a chunk: the figure the capture queue already measured,
    /// else measured here. A negative figure means it was not measured.
    nonisolated static func level(of samples: [Float], precomputed: Float) -> Float {
        precomputed >= 0 ? precomputed : computeRMS(.init(samples: samples))
    }

    /// How far behind real time this chunk is by the time it reaches the main
    /// actor, i.e. capture-to-processing lag.
    ///
    /// Every audio chunk crosses onto the main queue, where it competes with all
    /// SwiftUI rendering for the overlay. If that queue ever falls behind, chunks
    /// queue up and *every* engine appears slow by the same amount — which is
    /// exactly the signature of "Nova and Flux both take 8 seconds". No
    /// transcription change can recover time lost here, so it is measured
    /// directly instead of inferred.
    func recordPipelineLag(for chunk: AudioChunk, source: AudioSource) {
        let lag = Date().timeIntervalSince(chunk.timestamp)
        pipelineLagPeakSeconds = max(pipelineLagPeakSeconds, lag)

        guard Date().timeIntervalSince(lastPipelineLagReport) >= 5 else { return }
        lastPipelineLagReport = Date()
        let peak = pipelineLagPeakSeconds
        pipelineLagPeakSeconds = 0

        if peak > AppConfig.audioPipelineLagWarningSeconds {
            AppLogger.stt.warning(
                """
                ⏱️ Audio pipeline is \(String(format: "%.2f", peak), privacy: .public)s behind real time \
                (\(source.rawValue, privacy: .public)). Transcription cannot be faster than this — \
                the main thread is not keeping up with capture.
                """
            )
        } else {
            AppLogger.stt.info("⏱️ Audio pipeline lag peak \(String(format: "%.0f", peak * 1000), privacy: .public)ms")
        }
    }

    func shouldDropMicrophoneChunk(
        _ chunk: AudioChunk,
        precomputedRMS: Float,
        source: AudioSource
    ) -> Bool {
        guard source == .microphone, !chunk.echoProcessed else { return false }

        let micRMS = precomputedRMS >= 0 ? precomputedRMS : Self.computeRMS(.init(samples: chunk.samples))
        publishMicLevel(micRMS)
        return shouldDropMicrophoneChunkDuringSystemAudio(micRMS: micRMS)
    }

    /// Audio callbacks arrive faster than the UI needs to animate. Bound
    /// ObservableObject invalidation so the large overlay is not recomputed for
    /// every capture buffer.
    func publishMicLevel(_ level: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastMicLevelPublication) >= 0.1 else { return }
        lastMicLevelPublication = now
        micLevel = level
    }

    func handleVADDecision(_ decision: VADDecision, source: AudioSource) {
        if source == .microphone, let event = decision.event {
            EventBus.shared.publish(event)
        }

        if attribution.hearVoiceDecision(on: source, isSpeech: decision.isSpeech, at: Date()) {
            AppLogger.stt.info("🔁 Mic hears speech while the speaker talks — treating it as possible echo")
        }
    }

    func handleSpeechChunk(
        _ chunk: AudioChunk,
        pipeline: STTPipelineState,
        turn: TurnAssembly,
        source: AudioSource
    ) {
        if !pipeline.isSpeechDetected {
            handleVADSpeechStart(pipeline: pipeline, turn: turn, source: source)
            pipeline.adoptPreRollIfSegmentIsEmpty()
        }
        pipeline.appendSpeech(chunk, rms: Self.computeRMS(.init(samples: chunk.samples)))
        if source == .microphone {
            isSpeechDetected = true
        }

        feedLiveCaption(chunk, source: source)
        cutLongSpeechSegmentIfDue(pipeline: pipeline, source: source)
        pipeline.boundSpeechBuffer(.standard)
    }

    private func feedLiveCaption(_ chunk: AudioChunk, source: AudioSource) {
        guard usesLocalDraftLane(for: source) else {
            scheduleStreamingPartialIfNeeded(for: source)
            return
        }
        // Feed just the newest slice into the open continuous session —
        // never the whole growing window. That is the entire fix: the
        // recognizer decodes incrementally instead of re-decoding an
        // ever-larger batch on every tick.
        // Ordered for the same reason as the Flux path: a recognizer fed
        // shuffled audio produces late or wrong text.
        Self.appleSpeechEngine(for: source).appendStreamingAudio(chunk.samples)
    }

    private func cutLongSpeechSegmentIfDue(pipeline: STTPipelineState, source: AudioSource) {
        let segmentSeconds = Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate
        let levels = pipeline.segmentChunkLevels
        guard let cut = Self.longSegmentCutIndex(levels: levels.map(\.rms), segmentSeconds: segmentSeconds) else { return }
        cutLongSpeechSegment(
            pipeline: pipeline,
            source: source,
            at: levels[cut].end,
            atSegmentEnd: cut == levels.count - 1
        )
    }

    /// The detector still hears "speech" but the recognizer has heard no new
    /// word for `noNewWordsSpeechEndSeconds` of audio: the person has stopped.
    ///
    /// Whatever words the open segment holds are cut off and transcribed like
    /// any finished segment, so they are committed and never dropped. Audio with
    /// no words is discarded. Either way the turn is no longer "speech active",
    /// so its commit can go ahead even though the detector never goes quiet.
    func handleSpeechHeldByNoise(pipeline: STTPipelineState, source: AudioSource) {
        guard !pipeline.heldByNoiseHandled else { return }
        pipeline.heldByNoiseHandled = true
        let turn = turnAssembly(for: source)
        let srcName = source == .microphone ? "🎤" : "🔊"
        let hasWords = !pipeline.lastPartialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // No live words is not proof of no speech: the live decoder sees a short
        // window with no fallbacks, and a soft or hesitant opening ("Um… so")
        // can stay wordless there for 1.5s. Dropping that audio lost the
        // sentence for good. The final decoder judges it like any segment, once
        // per noise episode (`heldByNoiseHandled`), and commits nothing if it
        // hears nothing.
        if !pipeline.speechFrames.isEmpty {
            AppLogger.stt.info(
                "🤫 \(srcName, privacy: .public) no new words for \(String(format: "%.1f", AppConfig.noNewWordsSpeechEndSeconds), privacy: .public)s — finishing \(hasWords ? "the words heard" : "the wordless audio", privacy: .public) while the detector keeps hearing noise"
            )
            cutLongSpeechSegment(
                pipeline: pipeline,
                source: source,
                at: pipeline.speechFrames.count,
                atSegmentEnd: true
            )
        } else if !turn.hasConfirmedText, batchTranscriptionsInFlight(for: source).isEmpty {
            // A segment that heard nothing must not keep its start time for the
            // next real sentence.
            resetTurnTiming(turn)
            turn.finalState = .idle
        }

        finishDeferredCommitIfReady(source: source)
        if turn.hasConfirmedText || !batchTranscriptionsInFlight(for: source).isEmpty {
            scheduleTurnCommit(source: source, delayOverride: AppConfig.noiseEndCommitDelay)
        }
    }

    /// Words arrived again after the speech was judged over: a new utterance
    /// inside a segment the detector never closed.
    func resumeSpeechAfterNoise(pipeline: STTPipelineState, source: AudioSource) {
        handleVADSpeechStart(pipeline: pipeline, turn: turnAssembly(for: source), source: source)
    }

    /// Transcribe the head of a long unbroken segment while the person keeps
    /// talking.
    ///
    /// The segment used to grow until a long-enough silence, and past 30s
    /// `trimSpeechFrames` kept only the newest audio: a 39s answer was
    /// committed without its first three sentences (replay, 2026-10-28). It
    /// also left all of the transcription for after the person stopped. Cutting
    /// at a pause keeps every word and leaves only the tail to transcribe at
    /// the end. Finals are chained, so the pieces land in order, and the turn
    /// cannot commit while speech is still active.
    func cutLongSpeechSegment(
        pipeline: STTPipelineState,
        source: AudioSource,
        at sampleCount: Int,
        atSegmentEnd: Bool
    ) {
        // The live hypothesis covers the head exactly only when the cut is at
        // the newest chunk; otherwise it already includes words after the cut.
        let hypothesis = atSegmentEnd ? pipeline.lastPartialText : ""
        let head = pipeline.takeSegmentHead(sampleCount)
        let turn = turnAssembly(for: source)
        pipeline.cutHeadPeakRMS = max(pipeline.cutHeadPeakRMS, Self.computeRMS(.init(samples: head)))
        turn.lastSegmentRMS = pipeline.cutHeadPeakRMS

        pipeline.partialProcessingTask?.cancel()
        pipeline.partialProcessingTask = nil
        pipeline.partialRefreshQueued = false
        if usesLocalDraftLane(for: source) {
            // The draft session transcribes from its own start; restart it so
            // the head is not shown twice once its final is confirmed.
            endLocalDraftSession(source: source)
            beginLocalDraftSession(source: source)
        }

        let generation = pipeline.beginFinalGeneration()
        if !hypothesis.isEmpty { pipeline.pendingSplitHeadText[generation] = hypothesis }
        let srcName = source == .microphone ? "🎤" : "🔊"
        AppLogger.stt.info(
            "✂️ \(srcName, privacy: .public) long segment cut at \(String(format: "%.1f", Double(head.count) / AppConfig.audioSampleRate), privacy: .public)s — transcribing it while speech continues"
        )
        startFinalTranscriptionTask(
            FinalSegment(
                samples: head,
                generation: generation,
                fallbackText: hypothesis,
                // The head ended where the audio left in the buffer begins.
                capturedAt: Date().addingTimeInterval(-Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate)
            ),
            pipeline: pipeline,
            source: source
        )
    }

    /// Where to cut a long unbroken segment: the index of the last chunk of the
    /// head, or nil to keep growing. Past `longSegmentCutMinSeconds` the first
    /// clearly quiet chunk (a breath between sentences) is the cut; past
    /// `longSegmentCutHardSeconds` with no such pause, the quietest chunk of the
    /// second half is.
    nonisolated static func longSegmentCutIndex(levels: [Float], segmentSeconds: Double) -> Int? {
        guard segmentSeconds >= AppConfig.longSegmentCutMinSeconds, levels.count >= 4 else { return nil }
        let speechLevel = levels.sorted()[levels.count / 2]
        if let last = levels.last, last < speechLevel * AppConfig.longSegmentPauseLevelRatio {
            return levels.count - 1
        }
        guard segmentSeconds >= AppConfig.longSegmentCutHardSeconds else { return nil }
        return (levels.count / 2..<(levels.count - 1)).min { levels[$0] < levels[$1] }
    }

    /// Confirmed text plus the hypotheses of segment heads still being
    /// transcribed, ready to prefix the live hypothesis of the newest audio.
    func liveTextPrefix(source: AudioSource, turn: TurnAssembly) -> String {
        let pending = pipeline(for: source).pendingSplitHeadText.sorted { $0.key < $1.key }.map(\.value)
        let parts = ([turn.confirmedText] + pending).filter { !$0.isEmpty }
        return parts.isEmpty ? "" : parts.joined(separator: " ") + " "
    }

    func beginLocalDraftSession(source: AudioSource) {
        // Locale and the partial callback are both installed once, up front,
        // by `prepareAppleSpeechLanes()` when the meeting starts — a single
        // actor hop here is what keeps this ahead of the first chunk's
        // `appendStreamingAudio` call, which races it on the same actor.
        let engine = Self.appleSpeechEngine(for: source)
        Task { await engine.beginStreamingSegment() }
    }

    func endLocalDraftSession(source: AudioSource) {
        let engine = Self.appleSpeechEngine(for: source)
        Task { await engine.endStreamingSegment() }
    }

    func finishSpeechSegment(pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        let durationSec = Double(pipeline.speechFrames.count) / AppConfig.audioSampleRate
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech END — \(String(format: "%.2f", durationSec))s → Whisper")

        // Safe unconditionally — a no-op if no draft session is open. The
        // committed final still comes from Nova/Whisper below; this only ever
        // fed the live row.
        endLocalDraftSession(source: source)

        markSpeechSegmentEnded(pipeline: pipeline, source: source)

        let finalSamples = pipeline.speechFrames
        // Whisper/Apple can produce a useful live hypothesis and then return
        // an empty final for the same audio (silence/error races are common at
        // the end of a system-audio buffer). Preserve the latest hypothesis
        // before `beginSegment()` clears the rolling state so the turn can
        // still be committed and reach the response pipeline.
        let finalFallbackText = pipeline.lastPartialText
        pipeline.speechFrames.removeAll()
        pipeline.lastTranscribedFrameCount = 0
        // Heads cut off this segment were louder than a trailing quiet tail
        // may be; the segment's loudness is the loudest of them.
        turn.lastSegmentRMS = max(Self.computeRMS(.init(samples: finalSamples)), pipeline.cutHeadPeakRMS)
        // The final covers the whole segment, so the segment's rolling-window
        // bookkeeping retires with it.
        pipeline.beginSegment()
        turn.finalState = .transcribingFinal

        pipeline.partialProcessingTask?.cancel()
        pipeline.partialProcessingTask = nil
        pipeline.partialRefreshQueued = false

        startFinalTranscriptionTask(
            FinalSegment(
                samples: finalSamples,
                generation: pipeline.beginFinalGeneration(),
                fallbackText: finalFallbackText,
                capturedAt: Date()
            ),
            pipeline: pipeline,
            source: source
        )
        scheduleTurnCommit(source: source)
    }

    /// The speech ended with nothing left in the buffer: every chunk of the
    /// segment had already been cut off for transcription.
    ///
    /// That is the normal ending of an answer over five seconds. The first quiet
    /// chunk after its last sentence is a pause, so `longSegmentCutIndex` cuts
    /// the whole segment there, while the VAD hangover still calls it speech.
    /// By the time the hangover ran out `finishSpeechSegment` had no audio to
    /// finish and was skipped, and with it everything that ends a turn: no
    /// commit was scheduled, and a commit that had already fired and deferred
    /// itself for "speech still active" was never looked at again. The answer
    /// sat as confirmed text, shown and then cleared, and was never committed.
    func finishFullyCutSpeechSegment(pipeline: STTPipelineState, turn: TurnAssembly, source: AudioSource) {
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech END — segment already cut, \(pipeline.finalProcessingTasks.count) final(s) pending")

        endLocalDraftSession(source: source)
        markSpeechSegmentEnded(pipeline: pipeline, source: source)
        pipeline.beginSegment()
        pipeline.lastTranscribedFrameCount = 0
        pipeline.partialProcessingTask?.cancel()
        pipeline.partialProcessingTask = nil
        pipeline.partialRefreshQueued = false

        if !pipeline.finalProcessingTasks.isEmpty { turn.finalState = .transcribingFinal }
        // A deferred commit was waiting on this speech to end; the finals it was
        // also waiting on may all have landed already.
        finishDeferredCommitIfReady(source: source)
        if turn.hasConfirmedText || !batchTranscriptionsInFlight(for: source).isEmpty {
            scheduleTurnCommit(source: source)
        }
    }

    func markSpeechSegmentEnded(pipeline: STTPipelineState, source: AudioSource) {
        pipeline.isSpeechDetected = false
        pipeline.speechStartTime = nil

        if source == .microphone {
            isSpeechDetected = false
            lastMicSpeechEndTime = Date()
            resetVoiceAnalysis()
        } else {
            lastSpeakerSpeechEndTime = Date()
        }
    }

    /// Queue a final behind the one before it, so the pieces of a long answer
    /// land in order.
    func startFinalTranscriptionTask(_ segment: FinalSegment, pipeline: STTPipelineState, source: AudioSource) {
        let segment = source == .microphone ? trimmingLeadingSpeakerEcho(segment) : segment
        let previousTask = pipeline.latestFinalProcessingTask
        let task = Task { @MainActor [weak self] in
            await previousTask?.value
            guard let self else { return }

            if !Task.isCancelled {
                await self.transcribe(
                    samples: segment.samples,
                    isFinal: true,
                    source: source,
                    generation: segment.generation,
                    fallbackText: segment.fallbackText,
                    capturedAt: segment.capturedAt
                )
            }
            self.finalizeTranscriptionTask(source: source, generation: segment.generation)
        }
        pipeline.finalProcessingTasks[segment.generation] = task
        pipeline.latestFinalProcessingTask = task
        pipeline.latestFinalGeneration = segment.generation
        setTranscribingFlag(true, for: source)
    }

    /// A mic segment that opened over the speaker's sound and carried the
    /// user's voice only later: what came before their voice is the speaker's
    /// echo. Whisper heard both as one line ("What happened when the primary
    /// database and third, can I add one thing first?"), and with no sentence
    /// break between them the echo could not be cut from the text. The segment
    /// is transcribed from just before their voice instead.
    func trimmingLeadingSpeakerEcho(_ segment: FinalSegment) -> FinalSegment {
        guard isSystemAudioServiceRunning, !segment.samples.isEmpty else { return segment }
        let duration = Double(segment.samples.count) / AppConfig.audioSampleRate
        let start = segment.capturedAt.addingTimeInterval(-duration)
        let opening = start...start.addingTimeInterval(min(duration, 2 * AttributionArbiter.micEchoOverlap))
        guard micSegmentIsEchoOnly(opening),
              let ownVoice = attribution.firstOwnVoice(in: start...segment.capturedAt) else { return segment }
        // Own voice is noted when its chunk is processed; keep that chunk and
        // the voice detector's onset lead before it.
        let keepFrom = ownVoice.addingTimeInterval(-(AppConfig.audioChunkDuration + AttributionArbiter.voiceOnsetLead))
        let dropped = min(segment.samples.count, Int(keepFrom.timeIntervalSince(start) * AppConfig.audioSampleRate))
        guard Double(dropped) / AppConfig.audioSampleRate >= Self.leadingEchoMinimumSeconds else { return segment }
        AppLogger.stt.info("🔇 Cut \(String(format: "%.1f", Double(dropped) / AppConfig.audioSampleRate), privacy: .public)s of the speaker's echo from the start of a microphone segment")
        return FinalSegment(
            samples: Array(segment.samples.dropFirst(dropped)),
            generation: segment.generation,
            // The live guess covered the echo too; it must not come back as the final.
            fallbackText: "",
            capturedAt: segment.capturedAt
        )
    }

    /// Less leading echo than this is left in: too little audio for Whisper to make words of.
    nonisolated static let leadingEchoMinimumSeconds: TimeInterval = 0.5

    func markSpeechInactive(pipeline: STTPipelineState, source: AudioSource) {
        let wasSpeaking = pipeline.isSpeechDetected
        pipeline.isSpeechDetected = false
        if source == .microphone {
            isSpeechDetected = false
            suspendVoiceAnalysis()
        }
        // A commit deferred while this lane was speaking waits for the speech
        // to end. Streamed lanes end speech here, not in `finishSpeechSegment`,
        // so without this the deferred turn stayed open until the provider's
        // next final arrived and was committed with it: the echo of the
        // speaker's "…running late." opened the candidate's answer 5s later
        // (live replay, 2026-10-30).
        if wasSpeaking {
            finishDeferredCommitIfReady(source: source)
        }
    }

    func finalizeChunkState(pipeline: STTPipelineState, source: AudioSource) {
        if pipeline.isSpeechDetected || isSystemAudioPlayingNow {
            lastSpeechEndTime = Date()
            if isProlongedSilence { isProlongedSilence = false }
        }

        if source == .systemAudio {
            syncSpeakerSpeechActive()
        }

        reconcileCandidateLiveTranscriptSuppression()
        if source == .microphone { refreshVoiceDeliveryState() }
    }

    func finalizeTranscriptionTask(source: AudioSource, generation: Int) {
        if source == .microphone {
            finalizeMicTranscriptionTask(generation: generation)
        } else {
            finalizeSystemTranscriptionTask(generation: generation)
        }
    }

    func finalizeMicTranscriptionTask(generation: Int) {
        micPipeline.finalProcessingTasks[generation] = nil
        micPipeline.pendingSplitHeadText[generation] = nil
        if micPipeline.latestFinalGeneration == generation {
            micPipeline.latestFinalProcessingTask = nil
            micPipeline.latestFinalGeneration = nil
        }
        isMicTranscribing = !micPipeline.finalProcessingTasks.isEmpty
        finishDeferredCommitIfReady(source: .microphone)
    }

    func finalizeSystemTranscriptionTask(generation: Int) {
        systemPipeline.finalProcessingTasks[generation] = nil
        systemPipeline.pendingSplitHeadText[generation] = nil
        if systemPipeline.latestFinalGeneration == generation {
            systemPipeline.latestFinalProcessingTask = nil
            systemPipeline.latestFinalGeneration = nil
        }
        isSystemTranscribing = !systemPipeline.finalProcessingTasks.isEmpty
        finishDeferredCommitIfReady(source: .systemAudio)
    }

    func finishDeferredCommitIfReady(source: AudioSource) {
        let pipeline = pipeline(for: source)
        let turn = turnAssembly(for: source)
        let context = TurnCommitContext(
            isSpeechActive: speechBlocksTurnCommit(pipeline: pipeline, turn: turn),
            // Recovered speech counts: it is the start of this turn, and
            // committing without it filed the sentence's end ahead of it.
            pendingFinalCount: batchTranscriptionsInFlight(for: source).count,
            hasConfirmedText: turn.hasConfirmedText,
            isDeferred: turn.commitDeferredUntilFinalsComplete
        )
        guard context.isDeferred else { return }
        guard !Self.shouldDeferTurnCommit(context) else { return }

        turn.commitDeferredUntilFinalsComplete = false
        guard Self.shouldCommitDeferredTurn(context) else {
            let label = source == .microphone ? "Mic" : "Speaker"
            AppLogger.stt.warning("⚠️ \(label): final transcription completed without usable text")
            discardUnusableDeferredTurn(source: source, pipeline: pipeline, turn: turn)
            return
        }

        let label = source == .microphone ? "Mic" : "Speaker"
        AppLogger.stt.info("⚡ \(label): all queued final segments completed — committing turn")
        commitPendingTurn(source: source)
    }

    /// Clears a failed final's live presentation state. Without this, an Apple
    /// recognizer task that ended empty left its last partial text in the lane;
    /// `syncSpeakerSpeechActive()` then treated that stale text as perpetual
    /// activity and the UI stayed on “Listening…” forever.
    func discardUnusableDeferredTurn(
        source: AudioSource,
        pipeline: STTPipelineState,
        turn: TurnAssembly
    ) {
        setPartialTranscript("", for: source)
        pipeline.beginSegment()
        pipeline.resetPartialPeak()
        pipeline.speechStartTime = nil
        resetTurnTiming(turn)
        turn.finalState = .idle

        if source == .microphone {
            candidateAttributionDeferralStartedAt = nil
            isCandidateAttributionPending = false
        } else {
            syncSpeakerSpeechActive()
        }
        reconcileCandidateLiveTranscriptSuppression()
    }

    func setTranscribingFlag(_ value: Bool, for source: AudioSource) {
        if source == .microphone {
            isMicTranscribing = value
        } else {
            isSystemTranscribing = value
        }
    }

    func processSystemAudioEnergy(from chunk: AudioChunk, precomputedRMS: Float) {
        totalSystemAudioChunks += 1
        let chunkRMS = precomputedRMS >= 0 ? precomputedRMS : Self.computeRMS(.init(samples: chunk.samples))

        logSystemAudioChunkIfNeeded(chunkRMS)
        publishSystemAudioLevel(chunkRMS)
        EventBus.shared.publish(.systemAudioLevel(rms: chunkRMS))
        updateSystemAudioActiveState(chunkRMS: chunkRMS)
        syncSpeakerSpeechActive()
    }

    /// Capture callbacks outpace what the level bars can show. Bound
    /// ObservableObject invalidation the same way `publishMicLevel` does.
    func publishSystemAudioLevel(_ level: Float) {
        liveSystemAudioLevel = level
        let now = Date()
        guard now.timeIntervalSince(lastSystemLevelPublication) >= 0.1 else { return }
        lastSystemLevelPublication = now
        systemAudioLevel = level
    }

    func logSystemAudioChunkIfNeeded(_ chunkRMS: Float) {
        if totalSystemAudioChunks <= 20 || totalSystemAudioChunks % 50 == 0 {
            AppLogger.stt.info("🔊 SYS AUDIO CHUNK #\(self.totalSystemAudioChunks) — RMS=\(String(format: "%.6f", chunkRMS)) threshold=\(String(format: "%.6f", self.systemAudioEnergyThreshold)) isAbove=\(chunkRMS > self.systemAudioEnergyThreshold)")
        }
    }

    func updateSystemAudioActiveState(chunkRMS: Float) {
        guard chunkRMS > systemAudioEnergyThreshold else {
            updateSystemAudioInactiveDiagnostic()
            return
        }

        updateSystemAudioEnergyDetected(chunkRMS)
    }

    func updateSystemAudioEnergyDetected(_ chunkRMS: Float) {
        let wasPlaying = isSystemAudioPlayingNow
        attribution.hearSpeakerChunk(rms: chunkRMS, at: Date())
        systemAudioDiagnostic = "🟢 Energy detected (RMS=\(String(format: "%.4f", chunkRMS)))"

        if !wasPlaying {
            AppLogger.stt.info("🔊 System audio ENERGY detected (RMS=\(String(format: "%.4f", chunkRMS))) — mic suppression ACTIVE")
        }
    }

    func updateSystemAudioInactiveDiagnostic() {
        if totalSystemAudioChunks <= 5 {
            systemAudioDiagnostic = "Chunks flowing (\(totalSystemAudioChunks)) — no energy yet"
        }
    }

    /// Decide whether to drop a mic chunk as speaker bleed-through.
    ///
    /// AUDIO IS NEVER DESTROYED LIGHTLY: dropping chunks (or flushing accumulated
    /// frames) permanently loses candidate speech — the old raw-energy gate meant
    /// ANY system sound (music, notification dings, Zoom comfort noise) silenced
    /// the mic pipeline entirely ("doesn't transcribe at all"). Now we require:
    ///   1. The system pipeline's VAD to be actively detecting SPEECH (not just energy), AND
    ///   2. The mic to NOT be dominant (candidate deliberately talking over), AND
    ///   3. No candidate speech already in progress (never wipe mid-sentence).
    /// Everything else flows through: transcription + text-dedup + relabeling
    /// handle residual bleed-through reversibly downstream.
    func shouldDropMicrophoneChunkDuringSystemAudio(micRMS: Float) -> Bool {
        guard isSystemAudioServiceRunning,
              systemPipeline.isSpeechDetected,
              isSystemAudioPlayingNow else { return false }

        let micIsDeliberatelySpeaking = Self.isMicDominantForSpeakerPriority(.init(
            micLevel: micRMS,
            systemAudioLevel: liveSystemAudioLevel
        ))
        guard !micIsDeliberatelySpeaking else { return false }

        // Candidate mid-sentence? Keep collecting — dedup handles overlap later.
        let micHasSpeechInProgress = micPipeline.isSpeechDetected || !micPipeline.speechFrames.isEmpty
        guard !micHasSpeechInProgress else { return false }

        reconcileCandidateLiveTranscriptSuppression()
        return true
    }

    func syncSpeakerSpeechActive() {
        let isActive = systemPipeline.isSpeechDetected ||
            isSystemAudioPlayingNow ||
            isSystemCloudTranscribing ||
            isSystemTranscribing ||
            !speakerPartialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if isSpeakerSpeechActive != isActive {
            isSpeakerSpeechActive = isActive
        }
    }
}
