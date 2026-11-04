import XCTest
@testable import MeetingFlow

final class StreamingTranscriptRegressionTests: XCTestCase {
    @MainActor
    private func withCleanService(_ body: (STTService) async -> Void) async {
        ProfileManager.shared.debugOverrideActiveProfile(UserProfile())
        defer { ProfileManager.shared.debugOverrideActiveProfile(nil) }
        let s = STTService.shared
        let running = s.isSystemAudioServiceRunning
        let kind = s.activeStreamingKind
        s.cancelTurnCommitTimers()
        s.micPipeline.reset(); s.systemPipeline.reset()
        s.micTurn.reset(); s.systemTurn.reset(); s.attribution.reset()
        s.partialTranscript = ""; s.speakerPartialTranscript = ""
        s.isCandidateAttributionPending = false
        s.isSystemAudioServiceRunning = false
        s.lastStreamedCommitAt.removeAll(); s.lastStreamedTurnAudioEnd.removeAll()
        s.streamClocks.removeAll(); s.lastStreamedWordsEndAt.removeAll()
        s.streamedFinalLedgers.removeAll()
        s.draftWatchdogs.removeAll(); s.forcedStreamEnds.removeAll()
        defer {
            s.cancelTurnCommitTimers(); s.staleDraftTask?.cancel()
            s.micPipeline.reset(); s.systemPipeline.reset()
            s.micTurn.reset(); s.systemTurn.reset(); s.attribution.reset()
            s.partialTranscript = ""; s.speakerPartialTranscript = ""
            s.isCandidateAttributionPending = false
            s.isSystemAudioServiceRunning = running; s.activeStreamingKind = kind
            s.draftWatchdogs.removeAll(); s.forcedStreamEnds.removeAll()
            s.streamedFinalLedgers.removeAll(); s.streamClocks.removeAll()
            s.lastStreamedTurnAudioEnd.removeAll(); s.lastStreamedWordsEndAt.removeAll()
            s.lastStreamedCommitAt.removeAll(); s.lastStreamedTurnEndAt.removeAll()
        }
        await body(s)
    }

    // Missing retirement on the late-provider-end early return leaves the old draft live.
    @MainActor
    func testLateProviderEndRetiresRevisedDraftOfWatchdogCommittedTurn() async {
        await withCleanService { s in
            let t = Date()
            let line = "I gave you a task but you did not finish it in time."
            s.activeStreamingKind = .soniox
            s.handleStreamingEvent(.turnStarted, source: .microphone, now: t)
            s.handleStreamingEvent(.draft(line), source: .microphone, now: t)
            s.commitStaleMicDraftIfNeeded(now: t.addingTimeInterval(4.5))
            XCTAssertEqual(s.partialTranscript, "")
            let revised = "I gave you a task but you didn't finish it in time."
            s.handleStreamingEvent(.draft(revised), source: .microphone, now: t.addingTimeInterval(5))
            XCTAssertEqual(s.partialTranscript, revised)
            s.handleStreamingEvent(.turnEnded(text: line, confidence: 0.95), source: .microphone, now: t.addingTimeInterval(6))
            XCTAssertTrue(s.micTurn.confirmedText.isEmpty)
            XCTAssertTrue(s.draftWatchdogs[.microphone]?.staleDraft(at: t.addingTimeInterval(30)) == nil)
            XCTAssertEqual(s.partialTranscript, "", "Late EndOfTurn must retire the already committed turn's live draft")
        }
    }

    // Removing blanket speaker priority, or replaying cached own words on release, fixes this failure.
    @MainActor
    func testCandidateWordsStayVisibleAcrossSpeakerCompletionWithoutAnotherMicEvent() async {
        await withCleanService { s in
            s.activeStreamingKind = .nova3
            s.isSystemAudioServiceRunning = true
            s.systemPipeline.isSpeechDetected = true
            s.speakerPartialTranscript = "Tell me about your work."
            s.micTurn.startedAt = Date()
            s.attribution.hearMicChunk(rms: 0.9, isSpeech: true, at: Date())
            let own = "Yes, I developed an accounting system."
            s.handleStreamingEvent(.draft(own), source: .microphone)
            XCTAssertEqual(s.micPipeline.lastPartialText, own, "Recognizer has already delivered candidate speech")
            XCTAssertEqual(s.partialTranscript, own, "Independent microphone words stay visible during double-talk")
            s.systemPipeline.isSpeechDetected = false
            s.setPartialTranscript("", for: .systemAudio)
            s.reconcileCandidateLiveTranscriptSuppression()
            XCTAssertEqual(s.partialTranscript, own, "Speaker stopping must reveal saved own words without waiting for the next mic draft")
            s.handleStreamingEvent(.draft(own + " My next sentence."), source: .microphone)
            XCTAssertEqual(s.partialTranscript, own + " My next sentence.", "A new mic event finally exposes the withheld earlier words")
        }
    }

    // Control: a normal provider final already retires the raw live row in current source.
    @MainActor
    func testNormalProviderFinalClearsLiveRow() async {
        await withCleanService { s in
            s.handleStreamingEvent(.draft("Hello there"), source: .microphone)
            s.handleStreamingEvent(.turnEnded(text: "Hello there.", confidence: 0.95), source: .microphone)
            XCTAssertEqual(s.partialTranscript, "")
            XCTAssertTrue(s.micTurn.confirmedText.isEmpty)
        }
    }

    private final class Captured: @unchecked Sendable {
        private let lock = NSLock()
        private var turns: [ConversationTurn] = []
        func add(_ turn: ConversationTurn) { lock.lock(); turns.append(turn); lock.unlock() }
        var all: [ConversationTurn] { lock.lock(); defer { lock.unlock() }; return turns }
    }

    @MainActor
    private func withCapturedFinals(_ body: (STTService, Captured) async -> Void) async {
        await withCleanService { s in
            let captured = Captured()
            let subscription = EventBus.shared.subscribe(on: .main, filter: {
                if case .transcriptionFinal = $0 { return true }; return false
            }) { event in
                if case .transcriptionFinal(let turn) = event { captured.add(turn) }
            }
            defer { subscription.cancel() }
            await body(s, captured)
        }
    }

    // Same stream audio span, delivered twice: arrival/VAD times must not turn it into two speeches.
    @MainActor
    func testReplayedSystemAudioSpanIsNotANewSpeechWithANewerTimestamp() async {
        await withCapturedFinals { s, captured in
            s.activeStreamingKind = .soniox
            let t = Date()
            s.lastStreamedCommitAt.removeAll()
            s.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: t.addingTimeInterval(-30))
            let text = "Hi, what's your name? What are you doing right now? I think you should quit now. You need to think before answer."
            for voice in ["same-socket:1", "same-socket:3"] {
                s.handleStreamingEvent(.turnStarted, source: .systemAudio)
                s.handleStreamingEvent(.turnEnded(text: text, confidence: 0.95, speakerID: voice, audioWindow: 1...10), source: .systemAudio)
            }
            try? await Task.sleep(for: .milliseconds(100))
            let turns = captured.all
            XCTAssertEqual(turns.count, 1, "One captured audio span must emit only one final")
            guard let first = turns.first else { return XCTFail("Missing first final") }
            XCTAssertEqual(first.timestamp.timeIntervalSince(t), -10.2, accuracy: 2,
                           "Speaker timestamps must follow word timing, not a stale VAD burst")
            let c = ConversationContextManager.shared
            c.clear(); defer { c.clear() }
            for turn in turns { c.addTurn(turn, now: t) }
            XCTAssertEqual(c.history.count, 1, "The same captured audio must remain one speech despite delayed/relabelled delivery")
            XCTAssertEqual(c.history.first?.text, text, "Continuation must not concatenate the same provider audio span twice")
        }
    }

    // A boundary for old audio must not close a newer Nova segment.
    func testStaleNovaUtteranceEndDoesNotFinalizeNewerSpeech() async {
        let e = StreamingLaneEngine.novaMicrophone
        await e.disconnect()
        let stable = #"{"type":"Results","is_final":true,"speech_final":false,"channel":{"alternatives":[{"transcript":"My next answer.","words":[{"word":"answer","start":10,"end":11}]}]}}"#
        _ = await e.parseNovaStream(Data(stable.utf8))
        let stale = await e.parseNovaStream(Data(#"{"type":"UtteranceEnd","last_word_end":-1}"#.utf8))
        XCTAssertNil(stale, "Deepgram documents last_word_end=-1 as an already finalized boundary to ignore")
        await e.disconnect()
    }
    @MainActor
    func testRetiringAnOldWatchdogTurnPreservesDifferentNewLiveWords() async {
        await withCleanService { s in
            let t = Date()
            s.handleStreamingEvent(.draft("I finished the accounting task."), source: .microphone, now: t)
            s.commitStaleMicDraftIfNeeded(now: t.addingTimeInterval(5))
            s.handleStreamingEvent(.draft("My next answer is different."), source: .microphone, now: t.addingTimeInterval(6))
            s.handleStreamingEvent(.turnEnded(text: "I finished the accounting task.", confidence: 0.9), source: .microphone, now: t.addingTimeInterval(7))
            XCTAssertEqual(s.partialTranscript, "My next answer is different.")
            XCTAssertEqual(s.draftWatchdogs[.microphone]?.staleDraft(at: t.addingTimeInterval(12)), "My next answer is different.", "An old final must not disarm the newer draft's watchdog")
        }
    }

    @MainActor
    func testFinalizedHiddenCandidateWordsDoNotReturnWhenSpeakerStops() async {
        await withCleanService { s in
            s.isSystemAudioServiceRunning = true
            s.systemPipeline.isSpeechDetected = true
            s.handleStreamingEvent(.draft("Yes, I developed accounting software."), source: .microphone)
            s.setPartialTranscript("", for: .microphone)
            s.systemPipeline.isSpeechDetected = false
            s.reconcileCandidateLiveTranscriptSuppression()
            XCTAssertEqual(s.partialTranscript, "")
        }
    }

    @MainActor
    func testTheSameWordsInLaterAudioAreNotDiscardedAsAReplay() async {
        await withCapturedFinals { s, captured in
            for window in [1.0...3.0, 10.0...12.0] {
                s.handleStreamingEvent(.turnStarted, source: .systemAudio)
                s.handleStreamingEvent(.turnEnded(text: "Please repeat the question.", confidence: 0.95, speakerID: "voice:1", audioWindow: window), source: .systemAudio)
            }
            try? await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(captured.all.map(\.text), ["Please repeat the question.", "Please repeat the question."])
        }
    }

    func testOlderPositiveNovaBoundaryDoesNotCloseANewerStableSegment() async {
        let e = StreamingLaneEngine.novaMicrophone
        await e.disconnect()
        let stable = #"{"type":"Results","is_final":true,"speech_final":false,"channel":{"alternatives":[{"transcript":"The newer reply.","words":[{"word":"reply","start":10,"end":11}]}]}}"#
        _ = await e.parseNovaStream(Data(stable.utf8))
        let stale = await e.parseNovaStream(Data(#"{"type":"UtteranceEnd","last_word_end":8}"#.utf8))
        XCTAssertNil(stale)
        let valid = await e.parseNovaStream(Data(#"{"type":"UtteranceEnd","last_word_end":11}"#.utf8))
        guard case .turnEnded(let text, _, _, _)? = valid else { return XCTFail("Valid boundary lost its words") }
        XCTAssertEqual(text, "The newer reply.")
        await e.disconnect()
    }

    @MainActor
    func testProviderReadinessKeepsTheRelaySocketsAcceptedAudioClock() async {
        await withCleanService { s in
            let saved = s.lanes
            defer { s.lanes = saved }
            s.lanes.begin([.systemAudio], at: Date())
            _ = s.lanes.confirm(.systemAudio)
            s.lastStreamedTurnAudioEnd[.systemAudio] = 12
            var clock = StreamClock()
            clock.observe(arrivedAt: Date(), streamEnd: 12)
            s.streamClocks[.systemAudio] = clock
            s.handleStreamingEvent(.connected(.provider), source: .systemAudio)
            XCTAssertEqual(s.lastStreamedTurnAudioEnd[.systemAudio], 12)
            XCTAssertNotNil(s.streamClocks[.systemAudio]?.bestGuess(ofStreamSecond: 10))
            s.handleStreamingEvent(.connected(.relay), source: .systemAudio)
            XCTAssertNil(s.lastStreamedTurnAudioEnd[.systemAudio], "A genuinely new socket restarts its audio clock")
        }
    }

    @MainActor
    func testDifferentSpeakersOverlappingAudioKeepsBothLines() async {
        await withCapturedFinals { s, captured in
            s.handleStreamingEvent(.turnEnded(text: "I support this proposal.", confidence: 0.95, speakerID: "voice:1", audioWindow: 1...5), source: .systemAudio)
            s.handleStreamingEvent(.turnEnded(text: "I do not support it.", confidence: 0.95, speakerID: "voice:2", audioWindow: 2...5), source: .systemAudio)
            try? await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(captured.all.map(\.text), ["I support this proposal.", "I do not support it."])
        }
    }

    @MainActor
    func testGoogleTranslateSystemFinalReplacesAnEchoAlreadyLabelledAsSpeaker() {
        let c = ConversationContextManager.shared
        c.clear(); defer { c.clear() }
        let t = Date()
        let partial = "Hi, what's your name? What are you doing right now? You need to think before you answer."
        let full = "Hi, what's your name? What are you doing right now? I think you should quit now. You need to think before you answer. Oh my God, do you really think like that?"
        c.addTurn(ConversationTurn(speaker: .interviewer, text: partial, timestamp: t.addingTimeInterval(8.3), confidence: 0.9, transcriptSource: .microphone), now: t.addingTimeInterval(10))
        c.addTurn(ConversationTurn(speaker: .interviewer, text: full, timestamp: t, confidence: 0.95, transcriptSource: .systemAudio, speakerIdentityID: "soniox:1"), now: t.addingTimeInterval(11.34))
        XCTAssertEqual(c.history.map(\.text), [full])
        XCTAssertEqual(c.history.first?.transcriptSource, .systemAudio)
    }

    @MainActor
    func testLaterMicSegmentsDoNotMoveTheStartOfWordsAlreadyConfirmed() async {
        await withCleanService { s in
            let t = Date()
            s.micTurn.startedAt = t.addingTimeInterval(-120)
            s.restrainStreamedOnset(of: s.micTurn, source: .microphone, window: 10...13, endedAt: t)
            let start = s.micTurn.startedAt
            let firstAudio = s.micTurn.providerAudioSpan
            s.micTurn.appendConfirmedText("The opening words belong to this turn.")
            s.restrainStreamedOnset(of: s.micTurn, source: .microphone, window: 20...23, endedAt: t.addingTimeInterval(10))
            XCTAssertEqual(s.micTurn.startedAt, start, "A later final cannot make earlier confirmed speech appear newer")
            XCTAssertEqual(s.micTurn.providerAudioSpan?.lowerBound, firstAudio?.lowerBound)
        }
    }

}
