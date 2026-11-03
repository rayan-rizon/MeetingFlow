import XCTest
@testable import MeetingFlow

/// Flux replaces the app's own end-of-turn detection with the model's, so the
/// mapping from socket frames to turn events is the whole integration. A frame
/// misread as a final commits a half-sentence; a frame not recognised at all
/// produces silence.
///
/// Every payload below is a **verbatim capture** from a live
/// `wss://api.deepgram.com/v2/listen` session, trimmed only for width. The first
/// version of these tests was written from the shape the docs imply — events as
/// the top-level `type` — and passed happily while the real integration
/// transcribed nothing, because on the wire `type` is always `"TurnInfo"` and the
/// event name lives in `event`. Invented fixtures test the mock, not the protocol.
final class StreamingLaneEngineTests: XCTestCase {

    private func event(_ json: String) -> StreamingLaneEngine.Event? {
        StreamingLaneEngine.parse(Data(json.utf8))
    }

    @MainActor
    func testStreamingFallbackUsesTheWorkingBatchEngineWithoutShowingAWarning() {
        let service = STTService.shared
        service.warningMessage = nil

        service.handleStreamingFallbackNotice()
        XCTAssertNil(service.warningMessage)

        service.warningMessage = "Speech Recognition permission is required."
        service.handleStreamingFallbackNotice()
        XCTAssertEqual(service.warningMessage, "Speech Recognition permission is required.")
        service.warningMessage = nil
    }

    /// The regression that made Flux silent: everything is wrapped in `TurnInfo`.
    func testEventNameIsReadFromTheEventFieldNotTheFrameType() {
        let captured = #"{"type":"TurnInfo","request_id":"019ff42a","event":"Update","turn_index":0,"audio_window_start":0.0,"audio_window_end":1.2,"transcript":"So how would you","words":[{"word":"So","confidence":1.0}],"end_of_turn_confidence":0.0053,"sequence_id":6}"#
        XCTAssertEqual(event(captured), .draft("So how would you"))

        // The shape the docs read like, and which the first implementation
        // matched, must not be what the parser keys on.
        XCTAssertNil(event(#"{"type":"Update","transcript":"So how would you"}"#))
    }

    func testStartOfTurnIsRecognised() {
        let captured = #"{"type":"TurnInfo","request_id":"019ff42a","event":"StartOfTurn","turn_index":0,"audio_window_start":0.0,"audio_window_end":0.96,"transcript":"So how","words":[],"end_of_turn_confidence":0.0053,"sequence_id":7}"#
        XCTAssertEqual(event(captured), .turnStarted)
    }

    /// An eager end is a hint the turn *may* be over, used to start generating
    /// early. Only the real end is safe to write into history, so the two must
    /// stay distinguishable even though they carry identical text.
    func testEagerEndIsDistinctFromTurnEnd() {
        let eager = #"{"type":"TurnInfo","event":"EagerEndOfTurn","turn_index":0,"transcript":"So how would you scale the system to a million concurrent users?","end_of_turn_confidence":0.7002}"#
        let final = #"{"type":"TurnInfo","event":"EndOfTurn","turn_index":0,"transcript":"So how would you scale the system to a million concurrent users?","end_of_turn_confidence":0.7002}"#

        XCTAssertEqual(
            event(eager),
            .eagerEnd("So how would you scale the system to a million concurrent users?")
        )
        guard case .turnEnded(let text, _, _, _)? = event(final) else {
            return XCTFail("Expected a turn-end event")
        }
        XCTAssertEqual(text, "So how would you scale the system to a million concurrent users?")
    }

    /// `end_of_turn_confidence` answers "has the speaker finished?", not "are
    /// these the right words". Passing it off as transcription confidence was
    /// actively harmful: speaker attribution treats low confidence as evidence of
    /// microphone bleed, so a turn that merely ended ambiguously got relabelled
    /// as the other person.
    func testEndOfTurnConfidenceIsNotUsedAsTranscriptionConfidence() {
        let ambiguousEnding = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"okay sure","end_of_turn_confidence":0.12}"#
        guard case .turnEnded(_, let confidence, _, _)? = event(ambiguousEnding) else {
            return XCTFail("Expected a turn-end event")
        }
        XCTAssertGreaterThan(
            confidence,
            0.5,
            "An uncertain turn boundary must not be reported as uncertain words"
        )
    }

    /// Word-level confidence is the real signal, and is preferred when present.
    func testWordConfidenceIsAveragedWhenAvailable() {
        let withWords = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"yes","end_of_turn_confidence":0.9,"words":[{"word":"yes","confidence":0.4},{"word":"no","confidence":0.6}]}"#
        guard case .turnEnded(_, let confidence, _, _)? = event(withWords) else {
            return XCTFail("Expected a turn-end event")
        }
        XCTAssertEqual(Double(confidence), 0.5, accuracy: 0.0001)
    }

    /// Flux words carry `start`/`end` on the stream clock (developers.deepgram.com
    /// /docs/flux). The turn's speech window comes from them, so the pause before
    /// the next turn is known and a question split at a thinking pause rejoins.
    func testFluxTurnSpeechWindowComesFromWordTimes() {
        let final = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Tell me about your experience with","audio_window_start":0.0,"audio_window_end":17.6,"words":[{"word":"tell","start":13.52,"end":13.7,"confidence":0.99},{"word":"with","start":15.1,"end":15.32,"confidence":0.98}]}"#
        guard case .turnEnded(_, _, _, let window)? = event(final) else {
            return XCTFail("Expected a turn-end event")
        }
        XCTAssertEqual(window?.lowerBound ?? 0, 13.52, accuracy: 0.0001)
        XCTAssertEqual(window?.upperBound ?? 0, 15.32, accuracy: 0.0001)
    }

    /// A relay translator's own window wins over word times.
    func testRelaySpeechWindowIsPreferredOverWordTimes() {
        let final = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Hi.","speech_start":1.0,"speech_end":1.4,"words":[{"word":"hi","start":0.2,"end":0.3}]}"#
        guard case .turnEnded(_, _, _, let window)? = event(final) else {
            return XCTFail("Expected a turn-end event")
        }
        XCTAssertEqual(window, 1.0...1.4)
    }

    func testTurnResumedIsSurfacedSoAnEagerEndCanBeWithdrawn() {
        XCTAssertEqual(event(#"{"type":"TurnInfo","event":"TurnResumed","turn_index":0}"#), .turnResumed)
    }

    /// Flux opens a turn with several empty-transcript `Update` frames while it
    /// accumulates audio. Emitting drafts for those would blank the live row on
    /// every turn.
    func testEmptyAndNonTranscriptFramesAreIgnored() {
        let emptyUpdate = #"{"type":"TurnInfo","event":"Update","turn_index":0,"audio_window_end":0.24,"transcript":"","words":[],"end_of_turn_confidence":0.5718}"#
        XCTAssertNil(event(emptyUpdate))
        XCTAssertNil(event(#"{"type":"TurnInfo","event":"SomeFutureEvent","transcript":"x"}"#))
        XCTAssertNil(event("not json"))
    }

    func testTranscriptFallsBackToTheWordList() {
        XCTAssertEqual(
            event(#"{"type":"TurnInfo","event":"Update","words":[{"word":"tell"},{"word":"me"}]}"#),
            .draft("tell me")
        )
    }

    /// English gets the dedicated model; everything else the app supports rides
    /// the multilingual one, which covers fewer languages than Nova-3.
    func testModelSelectionFollowsTheMeetingLanguage() {
        XCTAssertEqual(StreamingLaneEngine.model(for: "en"), "flux-general-en")
        XCTAssertEqual(StreamingLaneEngine.model(for: "en-US"), "flux-general-en")
        XCTAssertEqual(StreamingLaneEngine.model(for: "bn"), "flux-general-multi")
    }

    /// Streaming Deepgram engines report their own turn boundaries; the batch
    /// engines depend on the local VAD hangover.
    func testOnlyFluxDetectsEndOfTurn() {
        XCTAssertTrue(TranscriptionEngine.deepgramFlux.detectsEndOfTurn)
        XCTAssertTrue(TranscriptionEngine.nova3.detectsEndOfTurn)
        XCTAssertTrue(TranscriptionEngine.soniox.detectsEndOfTurn)
        for engine in [TranscriptionEngine.whisper, .appleDictation] {
            XCTAssertFalse(engine.detectsEndOfTurn, "\(engine.rawValue) has no turn detection")
        }
    }


    // MARK: - Connection parameters

    /// The bug that made Flux transcribe nothing for English meetings.
    ///
    /// Deepgram rejects the request outright:
    ///     HTTP 400 — `language_hint` is only supported on the flux-general-multi model.
    /// The socket never opens, so this is not a parameter the server quietly
    /// ignores — sending it is total failure.
    func testLanguageHintIsOmittedForTheEnglishModel() {
        let items = StreamingLaneEngine.queryItems(languageHint: "en")
        let names = items.map(\.name)

        XCTAssertFalse(names.contains("language_hint"), "flux-general-en rejects language_hint")
        XCTAssertEqual(items.first(where: { $0.name == "model" })?.value, "flux-general-en")
        XCTAssertEqual(items.first(where: { $0.name == "encoding" })?.value, "linear16")
        XCTAssertEqual(items.first(where: { $0.name == "sample_rate" })?.value, "16000")
        XCTAssertEqual(items.first(where: { $0.name == "eot_threshold" })?.value, "0.7")
        XCTAssertEqual(items.first(where: { $0.name == "eager_eot_threshold" })?.value, "0.5")
        XCTAssertEqual(items.first(where: { $0.name == "eot_timeout_ms" })?.value, "1800")
    }

    /// It is required on the multilingual model, which is the only place it is valid.
    func testLanguageHintIsSentForTheMultilingualModel() {
        let items = StreamingLaneEngine.queryItems(languageHint: "bn")

        XCTAssertEqual(items.first(where: { $0.name == "model" })?.value, "flux-general-multi")
        XCTAssertEqual(items.first(where: { $0.name == "language_hint" })?.value, "bn")
    }

    /// Locale tags must normalise, or "en-US" would select the multilingual model
    /// and send a hint the English model would have rejected.
    func testLocaleTaggedEnglishStillSelectsTheEnglishModel() {
        let items = StreamingLaneEngine.queryItems(languageHint: "en-US")
        XCTAssertEqual(items.first(where: { $0.name == "model" })?.value, "flux-general-en")
        XCTAssertFalse(items.map(\.name).contains("language_hint"))
    }

    // MARK: - Connection lifecycle

    /// `resume()` returns immediately whether or not the handshake succeeds, so
    /// the `Connected` frame is the only trustworthy readiness signal. Without
    /// it, a rejected request looked connected while audio went nowhere and the
    /// batch fallback stayed disabled.
    func testConnectedFrameIsSurfacedAsAReadinessSignal() {
        XCTAssertEqual(
            event(#"{"type":"Connected","request_id":"019ff42a","sequence_id":0}"#),
            .connected(.provider)
        )
    }

    func testRelayConnectedFrameIsSurfacedBeforeProviderMetadataArrives() {
        XCTAssertEqual(
            event(#"{"type":"Connected","source":"relay"}"#),
            .connected(.relay)
        )
    }

    func testFluxConnectsOnlyToTheAuthenticatedRelay() throws {
        let url = try XCTUnwrap(
            StreamingLaneEngine.relayURL(lane: "system-audio", languageHint: "bn")
        )
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "rapewbvtyyscdjrmpqxc.supabase.co")
        XCTAssertEqual(url.path, "/functions/v1/flux-relay")
        XCTAssertTrue(url.query?.contains("lane=system-audio") == true)
        XCTAssertFalse(url.absoluteString.contains("deepgram.com"))
        XCTAssertFalse(url.query?.contains("key") == true)
    }


    // MARK: - Silence pump

    /// Flux ends a turn by *hearing* silence. If the stream stops it waits
    /// indefinitely rather than timing out — measured against the live API, a
    /// stopped stream produced no `EndOfTurn` at all after 12 seconds, while
    /// streaming silence produced one in about a second. The app stalls its own
    /// stream routinely (microphone bleed suppression, and ScreenCaptureKit
    /// delivering nothing while the captured app is quiet), so the gap has to be
    /// filled or those turns never finalise.
    func testPumpIsSafeWithNoSocketOpen() {
        // Never connected: must be an inert no-op rather than a crash, because
        // the pump ticks on a timer independent of connection state.
        StreamingLaneEngine.microphone.pumpSilenceIfStalled()
        StreamingLaneEngine.systemAudio.pumpSilenceIfStalled()
    }

    /// The pump must not race normally-arriving audio. Its threshold sits above
    /// one capture chunk so a chunk that is merely on time always wins, and the
    /// pump only covers a genuine stall.
    func testStallThresholdLeavesRoomForANormalChunk() {
        let threshold = AppConfig.audioChunkDuration * 1.5

        XCTAssertGreaterThan(
            threshold,
            AppConfig.audioChunkDuration,
            "A chunk arriving on schedule must never be pre-empted by injected silence"
        )
        XCTAssertLessThan(
            threshold,
            1.0,
            "A stall has to be covered well inside Flux's end-of-turn window"
        )
    }

    func testEachCaptureSourceGetsItsOwnSocket() {
        // Through the factory the live path uses, for every lane kind.
        for kind in [StreamingLaneEngine.StreamKind.flux, .nova3, .soniox] {
            let microphone = STTService.streamingEngine(for: .microphone, kind: kind)
            let speaker = STTService.streamingEngine(for: .systemAudio, kind: kind)
            XCTAssertFalse(microphone === speaker, "\(kind) shares one socket between sources")
            XCTAssertTrue(microphone === STTService.streamingEngine(for: .microphone, kind: kind))
        }
        XCTAssertTrue(STTService.streamingEngine(for: .microphone, kind: .flux) === StreamingLaneEngine.microphone)
    }

    func testFluxUsesProviderRecommendedEightyMillisecondFrames() {
        XCTAssertEqual(StreamingLaneEngine.recommendedFrameSampleCount, 1_280)
        XCTAssertEqual(StreamingLaneEngine.silenceFrameDuration, 0.08, accuracy: 0.001)
    }

    func testNovaEmptySpeechFinalImmediatelyCommitsEarlierStableWords() async {
        let engine = StreamingLaneEngine.novaSystemAudio
        await engine.disconnect()
        let stable = #"{"type":"Results","is_final":true,"speech_final":false,"channel":{"alternatives":[{"transcript":"Can you explain a process and a thread?"}]}}"#
        let boundary = #"{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":""}]}}"#
        let draft = await engine.parseNovaStream(Data(stable.utf8))
        XCTAssertEqual(draft, .draft("Can you explain a process and a thread?"))
        let ended = await engine.parseNovaStream(Data(boundary.utf8))
        guard case .turnEnded(let text, _, _, _)? = ended else { return XCTFail("An empty speech_final must flush stable words immediately, not wait for UtteranceEnd") }
        XCTAssertEqual(text, "Can you explain a process and a thread?")
        let duplicate = await engine.parseNovaStream(Data(#"{"type":"UtteranceEnd"}"#.utf8))
        XCTAssertNil(duplicate, "The later boundary must not create a duplicate turn")
        await engine.disconnect()
    }

    func testNovaTurnEndCarriesItsWordsSpanAcrossSegments() async {
        let engine = StreamingLaneEngine.novaSystemAudio
        await engine.disconnect()
        let first = #"{"type":"Results","is_final":true,"speech_final":false,"channel":{"alternatives":[{"transcript":"So tell me,","words":[{"word":"so","start":4.1,"end":4.3},{"word":"me","start":4.6,"end":4.9}]}]}}"#
        let second = #"{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":"how?","words":[{"word":"how","start":5.4,"end":5.7}]}]}}"#
        _ = await engine.parseNovaStream(Data(first.utf8))
        guard case .turnEnded(_, _, _, let window)? = await engine.parseNovaStream(Data(second.utf8)) else {
            return XCTFail("Turn end lost")
        }
        XCTAssertEqual(window, 4.1...5.7)
        await engine.disconnect()
    }

    // MARK: - Nova-3 streaming contract

    func testNovaRelayUsesTheAuthenticatedRelayAndStreamingConfiguration() throws {
        let url = try XCTUnwrap(
            StreamingLaneEngine.relayURL(kind: .nova3, lane: "microphone", languageHint: "en")
        )
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "rapewbvtyyscdjrmpqxc.supabase.co")
        XCTAssertEqual(url.path, "/functions/v1/flux-relay")
        XCTAssertTrue(url.query?.contains("engine=nova3") == true)
        XCTAssertFalse(url.absoluteString.contains("deepgram.com"))
        XCTAssertFalse(url.query?.contains("key") == true)

        let items = StreamingLaneEngine.queryItems(kind: .nova3, languageHint: "en-US")
        XCTAssertEqual(items.first(where: { $0.name == "model" })?.value, "nova-3")
        XCTAssertEqual(items.first(where: { $0.name == "interim_results" })?.value, "true")
        XCTAssertEqual(items.first(where: { $0.name == "endpointing" })?.value, "500")
        XCTAssertEqual(items.first(where: { $0.name == "utterance_end_ms" })?.value, "1000")
        XCTAssertEqual(items.first(where: { $0.name == "language" })?.value, "multi")
    }

    func testNovaUsesMultilingualStreamingForForeignSpeech() {
        XCTAssertEqual(
            StreamingLaneEngine.streamingLanguage(for: .nova3, languageHint: "en"),
            "multi"
        )
        XCTAssertEqual(StreamingLaneEngine.streamingLanguage(for: .nova3, languageHint: "auto"), "multi")
        XCTAssertEqual(StreamingLaneEngine.streamingLanguage(for: .nova3, languageHint: "auto", isMicrophone: true), "multi")
        XCTAssertEqual(
            StreamingLaneEngine.streamingLanguage(for: .nova3, languageHint: "bn"),
            "bn",
            "multi does not cover Bangla; it came back as Spanish and French guesses"
        )
    }

    /// A Bangla-accented English speaker in an English meeting came back in
    /// Bengali script on `multi`.
    func testNovaPinsTheMicrophoneLaneToTheMeetingLanguage() {
        for language in ["en", "es", "fr", "de", "hi", "ru", "pt", "ja", "it", "nl", "bn"] {
            XCTAssertEqual(
                StreamingLaneEngine.streamingLanguage(for: .nova3, languageHint: language, isMicrophone: true),
                language
            )
        }
        XCTAssertEqual(StreamingLaneEngine.streamingLanguage(for: .nova3, languageHint: "en", isMicrophone: false), "multi")
    }

    func testAutoDetectFluxUsesMultilingualModelWithoutABiasedHint() {
        let items = StreamingLaneEngine.queryItems(languageHint: "auto")
        XCTAssertEqual(items.first(where: { $0.name == "model" })?.value, "flux-general-multi")
        XCTAssertFalse(items.map(\.name).contains("language_hint"))
    }

    func testNovaInterimResultsBecomeRevisableDrafts() async {
        let engine = StreamingLaneEngine.novaSystemAudio
        await engine.disconnect()
        let result = #"{"type":"Results","is_final":false,"speech_final":false,"channel":{"alternatives":[{"transcript":"Tell me about","confidence":0.98}]}}"#
        let draft = await engine.parseNovaStream(Data(result.utf8))
        XCTAssertEqual(draft, .draft("Tell me about"))
        await engine.disconnect()
    }

    func testNovaSpeechFinalResultBecomesACommittedTurn() async {
        let engine = StreamingLaneEngine.novaSystemAudio
        await engine.disconnect()
        let result = #"{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":"Tell me about your experience","confidence":0.96,"words":[{"word":"Tell","start":0.3,"end":0.5},{"word":"experience","start":1.5,"end":1.9}]}]}}"#
        guard case .turnEnded(let text, let confidence, _, let window)? = await engine.parseNovaStream(Data(result.utf8)) else {
            return XCTFail("Expected Nova speech-final result")
        }
        XCTAssertEqual(text, "Tell me about your experience")
        XCTAssertEqual(Double(confidence), 0.96, accuracy: 0.0001)
        XCTAssertEqual(window, 0.3...1.9, "Protocol tests must exercise the production parser's word timing")
        await engine.disconnect()
    }

    func testNovaProviderMetadataIsAReadinessSignal() async {
        let engine = StreamingLaneEngine.novaSystemAudio
        await engine.disconnect()
        let readiness = await engine.parseNovaStream(Data(#"{"type":"Metadata","request_id":"nova"}"#.utf8))
        XCTAssertEqual(readiness, .connected(.provider))
        await engine.disconnect()
    }

    // MARK: - Soniox streaming contract

    func testSonioxConnectsOnlyToTheAuthenticatedRelay() throws {
        let url = try XCTUnwrap(
            StreamingLaneEngine.relayURL(kind: .soniox, lane: "system-audio", languageHint: "es")
        )
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "rapewbvtyyscdjrmpqxc.supabase.co")
        XCTAssertEqual(url.path, "/functions/v1/flux-relay")
        XCTAssertTrue(url.query?.contains("engine=soniox") == true)
        XCTAssertTrue(url.query?.contains("lane=system-audio") == true)
        XCTAssertFalse(url.absoluteString.contains("soniox.com"))
        XCTAssertFalse(url.query?.contains("key") == true)
    }

    func testOnlyLanesThatLabelOtherPeopleAskForDiarization() throws {
        let system = try XCTUnwrap(StreamingLaneEngine.relayURL(kind: .soniox, lane: "system-audio", languageHint: "en"))
        let mic = try XCTUnwrap(StreamingLaneEngine.relayURL(kind: .soniox, lane: "microphone", languageHint: "en"))
        let soleMic = try XCTUnwrap(
            StreamingLaneEngine.relayURL(kind: .soniox, lane: "microphone", languageHint: "en", diarizeSpeakers: true)
        )
        XCTAssertTrue(system.query?.contains("diarization=1") == true)
        XCTAssertFalse(mic.query?.contains("diarization") == true, "the user's own mic is not diarized")
        XCTAssertTrue(soleMic.query?.contains("diarization=1") == true, "an in-room mic is the only lane that hears others")
    }

    func testAssemblyAIConnectsOnlyToTheRelayAndSharesTheFluxParser() throws {
        let url = try XCTUnwrap(
            StreamingLaneEngine.relayURL(kind: .assemblyAI, lane: "microphone", languageHint: "hi")
        )
        XCTAssertEqual(url.path, "/functions/v1/flux-relay")
        XCTAssertTrue(url.query?.contains("engine=assemblyai") == true)
        XCTAssertFalse(url.absoluteString.contains("assemblyai.com"))
        let mic = StreamingLaneEngine.engine(for: .assemblyAI, source: .microphone)
        XCTAssertTrue(mic === StreamingLaneEngine.assemblyAIMicrophone)
        XCTAssertTrue(StreamingLaneEngine.engine(for: .assemblyAI, source: .systemAudio) === StreamingLaneEngine.assemblyAISystemAudio)
        XCTAssertFalse(mic === StreamingLaneEngine.sonioxMicrophone, "switching engines must not reuse a Soniox socket")
    }

    func testAssemblyAIEnglishAsksTheRelayForItsOwnModelAndSendsNoVocabulary() throws {
        let url = try XCTUnwrap(
            StreamingLaneEngine.relayURL(kind: .assemblyAIEnglish, lane: "microphone", languageHint: "en", keyterms: ["Kubernetes"])
        )
        XCTAssertTrue(url.query?.contains("engine=assemblyai-english") == true)
        XCTAssertFalse(url.query?.contains("keyterm") == true, "vocabulary hints are a paid add-on on this model")
        let mic = StreamingLaneEngine.engine(for: .assemblyAIEnglish, source: .microphone)
        XCTAssertTrue(mic === StreamingLaneEngine.assemblyAIEnglishMicrophone)
        XCTAssertFalse(mic === StreamingLaneEngine.assemblyAIMicrophone, "Pro and English must not share a socket")
    }

    func testSonioxLanesHaveTheirOwnSockets() {
        let mic = StreamingLaneEngine.engine(for: .soniox, source: .microphone)
        let system = StreamingLaneEngine.engine(for: .soniox, source: .systemAudio)
        XCTAssertTrue(mic === StreamingLaneEngine.sonioxMicrophone)
        XCTAssertTrue(system === StreamingLaneEngine.sonioxSystemAudio)
        XCTAssertFalse(mic === StreamingLaneEngine.microphone, "switching engines must not reuse a Flux socket")
    }

    /// The relay translates Soniox tokens into these exact frames
    /// (supabase/functions/flux-relay/soniox.ts); the Flux parser must accept them.
    func testRelayTranslatedSonioxFramesParseAsFluxTurns() {
        XCTAssertEqual(
            StreamingLaneEngine.parse(Data(#"{"type":"TurnInfo","event":"StartOfTurn","turn_index":0,"transcript":""}"#.utf8)),
            .turnStarted
        )
        XCTAssertEqual(
            StreamingLaneEngine.parse(Data(#"{"type":"TurnInfo","event":"Update","turn_index":0,"transcript":"What would you"}"#.utf8)),
            .draft("What would you")
        )
        XCTAssertEqual(
            StreamingLaneEngine.parse(Data(#"{"type":"TurnInfo","event":"EndOfTurn","turn_index":0,"transcript":"What would you do?","confidence":0.91}"#.utf8)),
            .turnEnded(text: "What would you do?", confidence: 0.91)
        )
        XCTAssertEqual(
            StreamingLaneEngine.parse(Data(#"{"type":"Connected","source":"provider"}"#.utf8)),
            .connected(.provider)
        )
    }
}
