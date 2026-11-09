import Foundation

/// Opening live lanes, handling their events, reconnecting and recovering lost speech.
extension STTService {
    // MARK: - Deepgram Flux

    func connectStreamingLanes(kind: StreamingLaneEngine.StreamKind) async {
        guard isListening, !Task.isCancelled else { return }
        let languageHint = WhisperModelResolver.currentLanguageCode()
        var sources: [AudioSource]
        if currentTranscriptionRoutingMode() == .smartSaver {
            sources = isSystemAudioServiceRunning ? [.systemAudio] : []
        } else {
            sources = isSystemAudioServiceRunning ? [.microphone, .systemAudio] : [.microphone]
        }
        if !isMicrophoneTranscriptionEnabled {
            sources.removeAll { $0 == .microphone }
        }
        guard !sources.isEmpty else { return }
        // Before any lane opens: resumes and recycles reuse the same list.
        STTVocabulary.refresh()
        lanes.begin(Set(sources), at: Date())
        activeStreamingKind = kind
        streamingGeneration = UUID()
        isFluxShutdownInProgress = false

        do {
            let accessToken = try await SupabaseService.shared.getAccessToken()
            guard isListening, !Task.isCancelled else { return }
            await installFluxHandlers(for: sources)
            guard isListening, !Task.isCancelled else { return }
            for source in sources {
                try await StreamingLaneEngine.engine(for: kind, source: source).connect(
                    accessToken: accessToken,
                    languageHint: languageHint,
                    // The microphone lane labels speakers only when it is the
                    // sole lane (an in-room meeting), as `stampStreamedTurnEnd` reads them.
                    diarizeSpeakers: source == .systemAudio || !isSystemAudioServiceRunning
                )
                guard isListening, !Task.isCancelled else {
                    disconnectFluxLanes()
                    return
                }
            }

            // Deliberately NOT marking the lanes live here. `resume()` returns
            // immediately whether or not the handshake succeeds, so setting it
            // optimistically meant a rejected request (a bad query parameter, an
            // expired key) still routed all audio into a dead socket while
            // disabling the batch fallback — silence, with no error raised. The
            // `Connected` frame flips the flag instead.
            AppLogger.stt.info("⚡ \(kind.logName, privacy: .public) connecting (\(languageHint, privacy: .public))…")
            scheduleStreamingHandshakeDeadline()

            // Prepare the batch path's draft lane too: it stays in charge until
            // the socket confirms, and takes over again if it ever drops.
            await prepareAppleSpeechLanes(announce: false)
            guard isListening, !Task.isCancelled else {
                disconnectFluxLanes()
                return
            }
            refreshLocalDraftLaneAvailability()
        } catch {
            lanes.failToOpen()
            disconnectFluxLanes()
            guard isListening, !Task.isCancelled else { return }
            AppLogger.stt.error("⚡ \(kind.logName, privacy: .public) unavailable, falling back to batch transcription: \(error.localizedDescription, privacy: .public)")
            handleStreamingFallbackNotice()
            // The batch path still needs its on-device draft lane resolved.
            await prepareAppleSpeechLanes(announce: false)
            guard isListening, !Task.isCancelled else { return }
        }
    }

    func installFluxHandlers(for sources: [AudioSource]) async {
        let generation = streamingGeneration
        for source in sources {
            let engine = Self.streamingEngine(for: source, kind: activeStreamingKind)
            await engine.setOnEvent { @Sendable [weak self] event in
                Task { @MainActor in
                    guard self?.streamingGeneration == generation else { return }
                    self?.handleStreamingEvent(event, source: source)
                }
            }
        }
    }

    nonisolated static func streamingEngine(
        for source: AudioSource,
        kind: StreamingLaneEngine.StreamKind
    ) -> StreamingLaneEngine {
        StreamingLaneEngine.engine(for: kind, source: source)
    }

    func handleStreamingEvent(_ event: StreamingLaneEngine.Event, source: AudioSource, now: Date = Date()) {
        switch event {
        case .connected(let readiness):
            resetStreamClockIfNeeded(readiness, source: source)
            handleStreamingConnection(readiness, source: source)

        case .disconnected(let reason):
            handleStreamingDisconnection(reason, source: source)

        case .turnStarted:
            handleStreamingTurnStarted(source: source, now: now)

        case .draft(let text), .eagerEnd(let text):
            handleStreamingDraft(text, source: source, now: now)

        case .turnResumed:
            // The speaker was not finished. Nothing was committed on the eager
            // signal, so there is nothing to undo — just keep the row live.
            turnAssembly(for: source).finalState = .streaming

        case .turnEnded(let text, let confidence, let speakerID, let audioWindow):
            handleStreamingTurnEnded(
                StreamingTurnEnd(text: text, confidence: confidence, speakerID: speakerID, audioWindow: audioWindow),
                source: source, now: now)
        }
    }

    private func resetStreamClockIfNeeded(_ readiness: StreamingLaneEngine.Event.ConnectionReadiness, source: AudioSource) {
        // The provider's second readiness signal belongs to the already-open relay socket.
        guard readiness == .relay || !lanes.connected.contains(source) else { return }
        lastStreamedTurnAudioEnd[source] = nil
        streamClocks[source] = nil
        streamedFinalLedgers[source] = nil
        lastStreamedWordsEndAt[source] = nil
    }

    private func handleStreamingTurnStarted(source: AudioSource, now: Date) {
        let turn = turnAssembly(for: source)
        if turn.providerFinalReady, turn.hasConfirmedText {
            commitPendingTurn(source: source, allowAttributionDeferral: false, closedEarly: true)
        }
        turn.providerFinalReady = false
        if source == .microphone { forcedStreamEnds[.microphone] = nil }
        turn.previousTurnEndedAt = lastStreamedTurnEndAt[source]
        // The local onset may precede the provider's StartOfTurn by several
        // words. Preserve it so the opening words and duration match.
        if source == .microphone, streamingPaceStartedAt == nil {
            beginStreamingVoiceDelivery(now: now)
        }
        // Fresh turn, fresh loudness measurement — otherwise the peak from a
        // previous turn decides this turn's speaker attribution.
        turn.lastSegmentRMS = 0
        if turn.startedAt == nil { markStreamedTurnOnset(turn, source: source) }
        turn.finalState = .streaming
    }

    private func markStreamedTurnOnset(_ turn: TurnFinalization, source: AudioSource) {
        turn.startedAt = attribution.streamedTurnOnset(
            for: source,
            lastCommitAt: source == .microphone
                ? (lastStreamedWordsEndAt[source] ?? lastStreamedCommitAt[source])
                : lastStreamedCommitAt[source],
            at: Date()
        )
        if source == .microphone {
            markMicTurnEvidenceStart()
            turn.startedDuringSystemAudioActivity = isSystemAudioRecentlyActiveForAttribution
        } else if let onset = turn.startedAt {
            attribution.claimSpeakerBursts(through: onset)
        }
    }

    private func handleStreamingDraft(_ text: String, source: AudioSource, now: Date) {
        if !text.isEmpty, !liveWordsLoggedSources.contains(source) {
            liveWordsLoggedSources.insert(source)
            AppLogger.stt.info("⏱ first live words (\(source == .microphone ? "mic" : "system", privacy: .public))")
        }
        // Flux revises freely inside a turn, so this is the same kind of
        // hypothesis the local draft lane produces — show it, do not commit it.
        applyStreamingPartial(fullPartial: text, processedText: text, source: source, now: now)
        if source == .microphone {
            draftWatchdogs[.microphone, default: StreamedDraftWatchdog()].hear(text, at: now)
            armStaleDraftCheck()
        }
    }

    private func handleStreamingTurnEnded(_ end: StreamingTurnEnd, source: AudioSource, now: Date) {
        if source == .microphone {
            if endsATurnAlreadyCommittedFromItsDraft(end, now: now) { return }
            draftWatchdogs[.microphone]?.clear()
            staleDraftTask?.cancel()
        }
        // After a lane outage the start of this sentence may still be on
        // the batch engine. Ending the turn first put the sentence's end
        // ahead of its middle, so wait for those to land.
        let earlier = batchTranscriptionsInFlight(for: source)
        guard !earlier.isEmpty else {
            finishStreamingTurn(end, source: source, now: now)
            return
        }
        AppLogger.stt.info("⏳ provider end-of-turn waits for \(earlier.count, privacy: .public) batch transcription(s) on this lane")
        let epoch = listeningEpoch
        pipeline(for: source).finalization.afterPending(earlier) { [weak self] in
            guard let self, self.listeningEpoch == epoch else { return }
            self.finishStreamingTurn(end, source: source, now: now)
        }
    }

    /// The provider is ending a turn the microphone already committed from its last hypothesis.
    private func endsATurnAlreadyCommittedFromItsDraft(_ end: StreamingTurnEnd, now: Date) -> Bool {
        guard let forced = forcedStreamEnds.removeValue(forKey: .microphone),
              now.timeIntervalSince(forced.at) < Self.forcedEndDuplicateWindow,
              Self.textSimilarity(.init(lhs: forced.text, rhs: end.text)) >= 0.8 else { return false }
        // A revised hypothesis may have reopened the row after the watchdog committed.
        // Retire only this turn's text, preserving unrelated newer live words.
        if Self.textSimilarity(.init(lhs: partialTranscript, rhs: end.text)) >= 0.65 {
            draftWatchdogs[.microphone]?.clear()
            staleDraftTask?.cancel()
            setPartialTranscript("", for: .microphone)
        }
        AppLogger.stt.info("⏱ Provider ended a turn already committed from its last hypothesis — ignored")
        return true
    }

    func handleStreamingConnection(_ readiness: StreamingLaneEngine.Event.ConnectionReadiness, source: AudioSource) {
        // The authenticated relay accepted the upgrade and buffers audio
        // while Deepgram finishes opening upstream. It is now safe to route
        // audio away from the batch path without clipping the first word.
        guard lanes.required.contains(source), !isFluxShutdownInProgress else { return }
        guard lanes.confirm(source) else { return }
        handleStreamingFallbackNotice()
        laneSuspension.startAudit()
        Task { await SubscriptionService.shared.refresh() }
        if activeStreamingKind == .nova3 { closeLocalDraftsForNova() }
        finishBatchSegmentsOnConnectedLanes()
        if lanes.required.contains(.microphone) { resetVoiceAnalysis() }
        let readySource = readiness == .relay ? "relay" : "provider"
        AppLogger.stt.info("⚡ \(self.activeStreamingKind.logName, privacy: .public) socket live via \(readySource, privacy: .public) — streaming turns")
        streamingReconnectAttempts = 0
        if warningMessage == Self.streamingUnavailableWarning
            || warningMessage == Self.captionServiceUnreachableWarning
            || warningMessage == Self.offlineWarning { warningMessage = nil }
    }

    /// Nova owns the live row once the relay is ready. An Apple fallback session may have been
    /// opened during admission, so close it before its callback can overwrite Nova's interim.
    private func closeLocalDraftsForNova() {
        for connectedSource in lanes.required {
            endLocalDraftSession(source: connectedSource)
            setPartialTranscript("", for: connectedSource)
        }
        refreshLocalDraftLaneAvailability()
    }

    /// Chunks captured on the batch engine before this lane set started connecting (a reconnect
    /// after a drop) never reached a socket. They used to be discarded here, along with the
    /// batch final already transcribing them — after a dropped lane that was everything said
    /// during the reconnect, measured at 4.7s. Finish the segment on the batch engine instead
    /// and let finals in flight land. Only the lanes that now stream: in Smart Saver the
    /// microphone stays on Whisper.
    private func finishBatchSegmentsOnConnectedLanes() {
        for streamingSource in lanes.required {
            let pipeline = streamingSource == .microphone ? micPipeline : systemPipeline
            if !pipeline.speechFrames.isEmpty {
                finishSpeechSegment(pipeline: pipeline, turn: turnAssembly(for: streamingSource), source: streamingSource)
            }
            pipeline.flushSpeechKeepingFinals()
        }
    }

    func handleStreamingDisconnection(_ reason: String, source: AudioSource) {
        // A dead socket must never keep swallowing audio with the batch
        // fallback disabled. That combination is total silence with nothing
        // reported anywhere, which is exactly how a rejected query parameter
        // presented: connected-looking, transcribing nothing.
        guard lanes.required.contains(source), !isFluxShutdownInProgress else { return }
        let lostSpeech = takeUncommittedStreamingSpeech()
        lanes.lose(source)
        AppLogger.stt.error("⚡ \(self.activeStreamingKind.logName, privacy: .public) socket lost — reverting to batch transcription: \(reason, privacy: .public)")
        handleStreamingFallbackNotice()
        disconnectFluxLanes()
        for (lane, samples) in lostSpeech {
            recoverLostStreamingSpeech(samples, source: lane)
        }
        Task { [weak self] in
            await self?.prepareAppleSpeechLanes(announce: false)
            await MainActor.run { self?.refreshLocalDraftLaneAvailability() }
        }
        scheduleStreamingReconnect()
    }

    /// Transcribe, with the batch engine, speech a live lane lost when its
    /// socket died: the open turn and anything said after the provider's last
    /// end of turn. Without this the question the other person was asking at
    /// the moment of the drop never reached the transcript or the AI.
    ///
    /// Not a pipeline final: the lane usually reconnects within two seconds,
    /// and a reconnect flushes the pipeline, which cancelled the recovery before
    /// it ran. The text lands in the open turn, so if the new socket finishes
    /// the same sentence the two halves commit as one turn; otherwise it is
    /// committed on its own. The live row's draft is the fallback text, exactly
    /// as for a batch segment whose final comes back empty.
    func recoverLostStreamingSpeech(_ samples: [Float], source: AudioSource) {
        guard !samples.isEmpty, isListening, !isPaused,
              source == .systemAudio || isMicrophoneTranscriptionEnabled else { return }
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        let turn = turnAssembly(for: source)
        let seconds = Double(samples.count) / AppConfig.audioSampleRate
        AppLogger.stt.info("🩹 Recovering \(String(format: "%.1f", seconds), privacy: .public)s of \(source.rawValue, privacy: .public) speech the live lane lost")
        if turn.startedAt == nil { turn.startedAt = Date().addingTimeInterval(-seconds) }
        pipeline.transcriptionGeneration += 1
        let generation = pipeline.transcriptionGeneration
        let fallbackText = partialTranscript(for: source)
        // The dead lane's caption now belongs to this recovery alone. Left in
        // place it became the "latest live hypothesis" for the next batch
        // segment, and a failed final there committed it a second time.
        pipeline.lastPartialText = ""
        setPartialTranscript("", for: source)
        let id = UUID()
        lostSpeechRecoveryTasks[id] = (source, Task { @MainActor [weak self] in
            guard let self else { return }
            await self.transcribe(
                samples: samples,
                isFinal: true,
                source: source,
                generation: generation,
                fallbackText: fallbackText
            )
            self.lostSpeechRecoveryTasks[id] = nil
            guard self.isListening else { return }
            self.finishDeferredCommitIfReady(source: source)
            self.scheduleTurnCommit(source: source)
        })
    }

    /// Batch transcriptions still running on a lane: speech recovered from a
    /// dead socket, and what the lane heard while it reconnected.
    func batchTranscriptionsInFlight(for source: AudioSource) -> [Task<Void, Never>] {
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        return Array(pipeline.finalization.tasks.values)
            + lostSpeechRecoveryTasks.values.filter { $0.source == source }.map(\.task)
    }

    #if DEBUG
    /// `meetingflow://debug/lane-fault`: fault a live lane of the running meeting.
    func debugFaultLane(_ source: AudioSource, stall: Bool) async {
        guard lanes.required.contains(source) else {
            AppLogger.stt.notice("🧪 lane-fault: \(source.rawValue, privacy: .public) lane is not streaming")
            return
        }
        await Self.streamingEngine(for: source, kind: activeStreamingKind).debugFault(stall: stall)
    }
    #endif

    /// Ends the microphone's turn from its last hypothesis when the provider
    /// has not (see ``StreamedDraftWatchdog``). Speaker lanes are left to the
    /// provider: noise committed there would be answered as a question.
    func commitStaleMicDraftIfNeeded(now: Date) {
        guard let draft = draftWatchdogs[.microphone]?.staleDraft(at: now) else { return }
        draftWatchdogs[.microphone]?.clear()
        AppLogger.stt.info("⏱ Mic hypothesis unchanged for \(Int(StreamedDraftWatchdog.staleAfter), privacy: .public)s and no end of turn — committing it")
        forcedStreamEnds[.microphone] = (draft, now)
        finishStreamingTurn(
            StreamingTurnEnd(text: draft, confidence: 0.6, speakerID: nil, audioWindow: nil),
            source: .microphone,
            now: now
        )
    }

    /// Checks again once the hypothesis could have gone stale.
    func armStaleDraftCheck() {
        staleDraftTask?.cancel()
        staleDraftTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(StreamedDraftWatchdog.staleAfter + 0.2))
            guard !Task.isCancelled, let self else { return }
            self.commitStaleMicDraftIfNeeded(now: Date())
        }
    }

    func isOffScriptMicrophoneText(_ text: String) -> Bool {
        TranscriptLanguagePolicy.isScriptMismatch(
            configuredLanguage: WhisperModelResolver.currentLanguageCode(),
            text: text
        )
    }

    /// Place streamed turns against their words. System speech follows the provider
    /// clock; microphone speech keeps a plausible local onset while rejecting stale
    /// bursts held open by noise. Confirmed earlier segments retain their onset.
    func restrainStreamedOnset(
        of turn: TurnFinalization,
        source: AudioSource,
        window: ClosedRange<Double>,
        endedAt: Date
    ) {
        streamClocks[source, default: StreamClock()].observe(arrivedAt: endedAt, streamEnd: window.upperBound)
        lastStreamedWordsEndAt[source] = streamClocks[source]?.wallTime(ofStreamSecond: window.upperBound)
        let span = streamClocks[source]?.wallSpan(of: window)
        if turn.hasConfirmedText, let previous = turn.providerAudioSpan, let span {
            turn.providerAudioSpan = min(previous.lowerBound, span.lowerBound)...max(previous.upperBound, span.upperBound)
        } else {
            turn.providerAudioSpan = span
        }
        // Earlier accepted segments still own the turn's start and audio evidence.
        guard !turn.hasConfirmedText, let start = turn.startedAt else { return }
        let earliest = streamClocks[source]?.bestGuess(ofStreamSecond: window.lowerBound)
            ?? AttributionArbiter.earliestStreamedOnset(
                endedAt: endedAt,
                speechSeconds: window.upperBound - window.lowerBound
            )
        guard source == .systemAudio || start < earliest else { return }
        AppLogger.stt.info("🕰 Streamed turn start moved \(String(format: "%.1f", earliest.timeIntervalSince(start)), privacy: .public)s — its words only span \(String(format: "%.1f", window.upperBound - window.lowerBound), privacy: .public)s")
        turn.startedAt = earliest
    }

    struct StreamingTurnEnd {
        let text: String
        let confidence: Float
        let speakerID: String?
        let audioWindow: ClosedRange<Double>?
    }

    func finishStreamingTurn(_ result: StreamingTurnEnd, source: AudioSource, now: Date) {
        // Suppress repeated audio, while retaining different speakers' overlapping words.
        if let window = result.audioWindow,
           !streamedFinalLedgers[source, default: StreamedFinalLedger()].admit(text: result.text, window: window) { return }
        let turn = turnAssembly(for: source)
        stampStreamedTurnEnd(result, source: source, turn: turn, now: now)
        let pipeline = source == .microphone ? micPipeline : systemPipeline
        defer {
            if source == .microphone { resetVoiceAnalysis() }
        }
        liveWordsLoggedSources.remove(source)
        let window = result.audioWindow.map { String(format: " words %.2f–%.2fs", $0.lowerBound, $0.upperBound) } ?? ""
        AppLogger.stt.info("⏱ provider end-of-turn (\(source == .microphone ? "mic" : "system", privacy: .public))\(window, privacy: .public)")
        let envelope = streamedFinalEnvelope(for: result)
        guard let processed = processedTranscriptionText(from: envelope) else { return }
        // The batch path gates every result on the meeting's language; a live
        // lane's final used to skip that. The user's own voice is in the language
        // they picked, so text in another script is the recognizer's mistake,
        // not speech (English in Bengali script, live test 2026-10-31).
        if source == .microphone, isOffScriptMicrophoneText(processed) {
            AppLogger.stt.info("🌐 Dropped a live microphone line written in another script than the meeting language")
            commitPendingTurn(source: source)
            setPartialTranscript("", for: source)
            return
        }

        // Flux's turn boundary supersedes the local VAD. `commitPendingTurn`
        // defers while `isSpeechDetected` is set, and the only thing that
        // un-defers it is a batch final completing — which never happens on
        // this path. Left as-is the turn was never committed at all.
        pipeline.isSpeechDetected = false
        if source == .microphone { isSpeechDetected = false }

        turn.providerFinalReady = true
        commitStreamedFinal(processed: processed, envelope: envelope, source: source, now: now)
    }

    private func commitStreamedFinal(processed: String, envelope: TranscriptionEnvelope, source: AudioSource, now: Date) {
        let turn = turnAssembly(for: source)
        // Reuse the batch engines' final-transcription path rather than a
        // parallel copy of it. The first version of this handler inlined a
        // simplified version and, in doing so, skipped speaker relabelling
        // and cross-source de-duplication — the two things that stop the
        // other person's voice being committed twice.
        //
        // It reaches both sockets: directly over loopback, and as bleed into
        // the microphone. The sockets end their turns independently and each
        // produces its own slightly different transcript of the same
        // sentence, so both were entered into history and both were answered.
        guard let applied = applyTranscriptionResult(TranscriptionApplication(
            text: processed,
            envelope: envelope,
            isFinal: true,
            source: source,
            turn: turn
        )) else {
            // All bleed: end the lane's turn with nothing in it.
            commitPendingTurn(source: source)
            setPartialTranscript("", for: source)
            return
        }

        // `rollbackDuplicate` inside this call unwinds the losing lane.
        guard recordFinalTranscriptionForDeduplication(applied, source: source, capturedAt: now) else { return }

        // `applyFinalTranscription` scheduled a continuation window, which
        // exists only because a batch engine cannot tell a pause from an
        // ending. Flux can, so commit now; the scheduled timer finds an empty
        // turn and no-ops.
        commitPendingTurn(source: source)

        // Attribution may still be pending. Keep these already-final words
        // visible instead of erasing them until another mic event happens.
        setPartialTranscript(turn.confirmedText, for: source)
    }

    /// Who spoke and when the lane's turn ended, recorded whatever becomes of the turn.
    private func stampStreamedTurnEnd(_ result: StreamingTurnEnd, source: AudioSource, turn: TurnFinalization, now: Date) {
        // Diarization labels other people. With the meeting's audio captured, the
        // microphone lane is the candidate themself: a provider "speaker 1" there
        // is their own voice, not a stranger, and must stay "You".
        turn.speakerIdentityID = (source == .systemAudio || !isSystemAudioServiceRunning) ? result.speakerID : nil
        if let window = result.audioWindow {
            turn.providerPauseBefore = lastStreamedTurnAudioEnd[source].map { max(0, window.lowerBound - $0) }
            lastStreamedTurnAudioEnd[source] = max(lastStreamedTurnAudioEnd[source] ?? 0, window.upperBound)
            restrainStreamedOnset(of: turn, source: source, window: window, endedAt: now)
        }
        // This lane's turn ended now, whatever becomes of it. A turn dropped as
        // the speaker's echo never reached `finishCommittedTurn`, so the reply
        // after it was stamped with the echo's burst, or with a burst that began
        // when the meeting did, and filed above the question it answered.
        // The microphone is clamped by when its words ended (above) when its
        // lane reports them; arrival time is all there is otherwise.
        if source == .systemAudio || lastStreamedWordsEndAt[source] == nil { lastStreamedCommitAt[source] = now }
        lastStreamedTurnEndAt[source] = now
    }

    private func streamedFinalEnvelope(for result: StreamingTurnEnd) -> TranscriptionEnvelope {
        let engine: TranscriptionEngine
        switch activeStreamingKind {
        case .nova3: engine = .nova3
        case .soniox: engine = .soniox
        case .assemblyAI: engine = .assemblyAI
        case .assemblyAIEnglish: engine = .assemblyAIEnglish
        case .flux: engine = .deepgramFlux
        }
        return TranscriptionEnvelope(
            result: TranscriptionResult(
                text: result.text,
                confidence: result.confidence,
                // The live engines report no language. Stamping the
                // configured one made a question asked in another language
                // arrive at the AI (and its answer-language checks) as the
                // wrong language, so identify it from the text itself.
                detectedLanguage: SpokenLanguageDetector.detect(
                    result.text,
                    fallback: WhisperModelResolver.currentLanguageCode()
                ),
                isFinal: true
            ),
            engine: engine
        )
    }

    /// Close the microphone's streaming lane because the user muted themselves
    /// in the call.
    func suspendMicrophoneLaneForCallMute() {
        commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
        endLocalDraftSession(source: .microphone)
        micPipeline.reset()
        partialTranscript = ""
        laneSuspension.suspendMicrophoneForCallMute(now: Date())
    }

    /// The relay can accept a socket and keep it alive while the provider never
    /// confirms. A live run sat like that for a whole meeting — on the slower
    /// batch path, with no retry. A lane set not live by this deadline is
    /// treated like a dropped socket.
    static let streamingHandshakeTimeout: TimeInterval = 12
    /// How long after committing a stale hypothesis the provider's own end of
    /// that turn is still the same turn.
    static let forcedEndDuplicateWindow: TimeInterval = 20

    func scheduleStreamingHandshakeDeadline() {
        let generation = streamingGeneration
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.streamingHandshakeTimeout))
            guard let self, self.streamingGeneration == generation,
                  self.isListening, !self.isPaused, !self.lanes.isLive,
                  !self.isFluxShutdownInProgress, !self.lanes.required.isEmpty else { return }
            AppLogger.stt.error("⚡ \(self.activeStreamingKind.logName, privacy: .public) not live after \(Int(Self.streamingHandshakeTimeout), privacy: .public)s — reconnecting")
            // Starting lanes took speech from the first chunk; it never came back.
            let lostSpeech = self.takeUncommittedStreamingSpeech()
            self.disconnectFluxLanes()
            for (lane, samples) in lostSpeech {
                self.recoverLostStreamingSpeech(samples, source: lane)
            }
            self.scheduleStreamingReconnect()
        }
    }

    /// A dropped or refused live socket used to leave the whole meeting on the
    /// slow batch path, silently. Retry a few times first (network blips,
    /// a worker restart); only a lasting failure is worth telling the user.
    func scheduleStreamingReconnect() {
        guard streamingReconnectAttempts < Self.streamingReconnectDelays.count else {
            let subscription = SubscriptionService.shared
            let giveUp = Self.streamingGiveUp(
                isOnline: NetworkMonitorService.shared.isOnline,
                outOfCredits: subscription.isOutOfCredits && !subscription.canStartBillableRequest,
                accountUnreachable: subscription.isAccountUnreachable
            )
            warningMessage = giveUp.warning
            if let delay = giveUp.slowRetryDelay {
                startStreamingReconnectTask(after: delay, attempt: nil)
            }
            return
        }
        let delay = Self.streamingReconnectDelays[streamingReconnectAttempts]
        streamingReconnectAttempts += 1
        startStreamingReconnectTask(after: delay, attempt: streamingReconnectAttempts)
    }

    /// What the meeting shows, and whether it tries again, once the reconnect
    /// burst is spent.
    ///
    /// Going online and adding credits each restart the lanes on their own
    /// (`handleNetworkStatusChange`, `resumeLiveCaptionsAfterTopUp`). A provider
    /// outage has no such signal, so without a slow retry the rest of the
    /// meeting stayed on batch after it ended. A failed slow retry lands back
    /// here and waits again.
    static func streamingGiveUp(
        isOnline: Bool,
        outOfCredits: Bool,
        accountUnreachable: Bool = false
    ) -> (warning: String, slowRetryDelay: TimeInterval?) {
        if !isOnline { return (offlineWarning, nil) }
        // The relay refuses a renewal the reserve can't cover.
        if outOfCredits { return (creditsStoppedWarning, nil) }
        // Our own service is down: switching models would not help.
        if accountUnreachable { return (captionServiceUnreachableWarning, streamingSlowReconnectDelay) }
        return (streamingUnavailableWarning, streamingSlowReconnectDelay)
    }

    /// - Parameter attempt: the burst attempt number, or nil for a slow retry.
    func startStreamingReconnectTask(after delay: TimeInterval, attempt: Int?) {
        streamingReconnectTask?.cancel()
        streamingReconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            while self.isFluxShutdownInProgress {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            guard self.isListening, !self.isPaused, self.lanes.required.isEmpty,
                  self.currentTranscriptionEngine().detectsEndOfTurn else { return }
            AppLogger.stt.info("⚡ Reconnecting live transcription (\(attempt.map { "attempt \($0)" } ?? "slow retry", privacy: .public))")
            await self.connectStreamingLanes(kind: self.activeStreamingKind)
        }
    }

    /// Every lane is about to be torn down, and the speech each one sent since
    /// its provider last ended a turn exists only in its engine.
    func takeUncommittedStreamingSpeech() -> [(AudioSource, [Float])] {
        let kind = activeStreamingKind
        return lanes.required.map { lane in
            let engine = Self.streamingEngine(for: lane, kind: kind)
            return (lane, lanes.starting.contains(lane)
                ? engine.takeUnheardSpeech()
                : engine.takeUncommittedSpeech())
        }
    }

    func disconnectFluxLanes(reconnectAfter: Bool = false) {
        guard !lanes.isEmpty else { return }
        isFluxShutdownInProgress = true
        streamingGeneration = UUID()
        laneSuspension.stopAudit()
        let sources = lanes.closeAll(at: Date())
        let closingKind = activeStreamingKind
        Task {
            for source in sources {
                let engine = Self.streamingEngine(for: source, kind: closingKind)
                await engine.setOnEvent(nil)
                await engine.disconnect()
            }
            // Closing the sockets completes routing teardown. Balance refresh
            // must not hold up reconnection on a slow network.
            self.isFluxShutdownInProgress = false
            // The relay finalizes each lane from server time when its socket
            // closes. Give that asynchronous finalization a brief head start
            // before refreshing the displayed balance.
            try? await Task.sleep(for: .milliseconds(750))
            await SubscriptionService.shared.refresh()
            if reconnectAfter,
               self.isListening,
               !self.isPaused,
               self.currentTranscriptionEngine().detectsEndOfTurn {
                // Reconnect with the engine the meeting was using. This used to
                // call the Flux-only connect path.
                await self.connectStreamingLanes(kind: self.activeStreamingKind)
            }
        }
    }

    /// Re-resolve whether live captions can be drafted on-device, and say so in
    /// the log either way.
    ///
    /// When this is false the user gets the billed cloud cadence, which is capped
    /// per speech segment and produces few enough hypotheses that the live row can
    /// stay empty for a whole utterance. That is a large, visible difference in
    /// behaviour, so it must never be a silent fallback.
    func refreshLocalDraftLaneAvailability() {
        guard currentTranscriptionEngine() == .nova3 else {
            isLocalDraftLaneAvailable = false
            return
        }

        let languageCode = WhisperModelResolver.currentLanguageCode()
        let available = AppleSpeechEngine.isDraftLaneAvailable(languageCode: languageCode)
        guard available != isLocalDraftLaneAvailable || !available else {
            isLocalDraftLaneAvailable = available
            return
        }

        isLocalDraftLaneAvailable = available
        guard !available else {
            AppLogger.stt.info("☁️ Nova-3 finals + on-device live drafts (\(languageCode, privacy: .public))")
            return
        }

        AppLogger.stt.warning(
            """
            ☁️ Nova-3 without an on-device draft lane for \(languageCode, privacy: .public) — \
            live captions fall back to the capped cloud cadence and will lag. \
            Speech Recognition authorization: \
            \(AppleSpeechEngine.authorizationStateDescription, privacy: .public)
            """
        )

        // Say so in the UI, not only the log. Without the on-device lane the live
        // transcript can trail a speaker by many seconds, and "the app is slow" is
        // not something a user can act on — "grant this permission" is.
        if isListening, warningMessage == nil, AppleSpeechEngine.isDeniedOrRestricted {
            warningMessage = "Live captions are delayed: Meeting Flow needs Speech Recognition access to transcribe as you speak. Grant it in System Settings › Privacy & Security › Speech Recognition."
        }
    }

    /// Authorize and point both capture lanes at the meeting's language.
    ///
    /// `announce` drives the "Preparing speech engine…" hint: it is honest when
    /// Apple Dictation *is* the transcript, and noise when it is only drafting
    /// underneath a cloud engine that will answer regardless.
    func prepareAppleSpeechLanes(announce: Bool) async {
        let languageCode = WhisperModelResolver.currentLanguageCode()
        let microphoneLoaded = await AppleSpeechEngine.microphone.isLoaded
        let systemAudioLoaded = await AppleSpeechEngine.systemAudio.isLoaded

        if !microphoneLoaded || !systemAudioLoaded {
            if announce {
                AppLogger.stt.info("⏳ Preparing independent Apple Speech capture lanes…")
                isModelLoading = true
            }
            if !microphoneLoaded {
                try? await AppleSpeechEngine.microphone.loadModel(promptIfNeeded: announce)
            }
            if !systemAudioLoaded {
                try? await AppleSpeechEngine.systemAudio.loadModel(promptIfNeeded: announce)
            }
            if announce {
                isModelLoading = false
            }
        }

        await AppleSpeechEngine.microphone.configure(languageCode: languageCode)
        await AppleSpeechEngine.systemAudio.configure(languageCode: languageCode)

        // Installed once up front rather than per segment: the continuous draft
        // session (`beginLocalDraftSession`) only needs one actor hop to start,
        // so the very first audio chunk of a segment can never race ahead of it.
        await installApplePartialCallback(on: .microphone, source: .microphone)
        await installApplePartialCallback(on: .systemAudio, source: .systemAudio)
    }

    /// Nova's live caption is drafted on-device only until the authenticated
    /// relay confirms readiness. Once Nova is live, its revisable interim
    /// result is the sole source for the row.
    func usesLocalDraftLane(for source: AudioSource) -> Bool {
        currentTranscriptionEngine(for: source) == .nova3 &&
            isLocalDraftLaneAvailable &&
            !lanes.connected.contains(source)
    }

    /// A connected Deepgram stream owns segmentation end to end: it decides when
    /// a turn starts and ends, so the local VAD hangover and batch path are
    /// bypassed for both Flux and Nova-3.
    func usesStreamingTurnDetection(for source: AudioSource) -> Bool {
        currentTranscriptionEngine(for: source).detectsEndOfTurn &&
            lanes.routesToSocket(source)
    }

    /// Deepgram's interim result is already the provider's current full
    /// hypothesis. The transcript UI must render it directly instead of
    /// waiting for three identical recognizer hypotheses.
    var usesStreamingTranscriptPresentation: Bool {
        !lanes.connected.isEmpty
    }

    func handleVADSpeechStart(pipeline: STTPipelineState, turn: TurnFinalization, source: AudioSource) {
        let srcName = source == .microphone ? "🎤 Mic" : "🔊 System"
        AppLogger.stt.debug("\(srcName): Speech START (chunk #\(pipeline.chunkCount))")
        pipeline.speechStartTime = Date()
        if source == .microphone { resetVoiceAnalysis() }
        pipeline.partialPeakLength = 0
        pipeline.beginSegment()
        turn.segmentID += 1

        if usesLocalDraftLane(for: source) {
            beginLocalDraftSession(source: source)
        }
        // Preserve the first audio timestamp across short pauses. Cloud/system
        // finals may complete out of order, but the transcript must follow when
        // each person actually spoke rather than when recognition finished.
        if turn.startedAt == nil {
            turn.startedAt = Date()
            if source == .microphone {
                // Use the narrow raw-energy window, not the longer speaker-bubble
                // hangover or cloud-processing state. Otherwise a candidate who
                // answers immediately after the speaker stops is mislabeled.
                turn.startedDuringSystemAudioActivity =
                    isSystemAudioRecentlyActiveForAttribution
            }
        }
        turn.finalState = .streaming

        guard source == .microphone else {
            speakerTurnCommitTask?.cancel()
            speakerTurnCommitTask = nil
            return
        }
        turn.speakerOverride = nil
        guard !turn.hasConfirmedText else { return }
        turnCommitTask?.cancel()
        turnCommitTask = nil
    }
}
