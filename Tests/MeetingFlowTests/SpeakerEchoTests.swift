import XCTest
@testable import MeetingFlow

/// A loudspeaker playing "What's your name? And where are you from?" reaches
/// the mic as well as the system lane. Live lanes file it as two sentences;
/// the mic's copy arrives as one line, a second or so late.
final class SpeakerEchoTests: XCTestCase {
    private let question = "What's your name? And where are you from?"

    func testMicCopyOfTwoSpeakerSentencesIsWhollyBleed() {
        let speaker = ["What's your name?", "And where are you from?"]
        XCTAssertTrue(STTService.isWhollySpeakerBleed(question, speakerTexts: speaker))
        // The second sentence still live on the speaker lane counts too.
        XCTAssertTrue(STTService.isWhollySpeakerBleed(question, speakerTexts: ["What's your name?", "And where are you from"]))
        // Before the fix this read as "nothing to remove", i.e. the candidate's.
        XCTAssertNil(STTService.textWithoutSpeakerBleed(question, speakerTexts: speaker))
    }

    func testCandidatesOwnSentenceIsNotWhollyBleed() {
        let speaker = ["What's your name?", "And where are you from?"]
        XCTAssertFalse(STTService.isWhollySpeakerBleed("What's your name? I'm Rayan and I'm from Dhaka.", speakerTexts: speaker))
        XCTAssertEqual(
            STTService.textWithoutSpeakerBleed("What's your name? I'm Rayan and I'm from Dhaka.", speakerTexts: speaker),
            "I'm Rayan and I'm from Dhaka."
        )
        // One sentence is the whole-line checks' call, not this one's.
        XCTAssertFalse(STTService.isWhollySpeakerBleed("What's your name?", speakerTexts: speaker))
        XCTAssertFalse(STTService.isWhollySpeakerBleed(question, speakerTexts: []))
    }

    func testShortEchoFragmentIsTheSpeakers() {
        let speaker = ["What's your name?", "And where are you from?"]
        XCTAssertTrue(STTService.isSpeakerEchoFragment("from.", speakerTexts: speaker))
        XCTAssertTrue(STTService.isSpeakerEchoFragment("are you from", speakerTexts: speaker))
        // Words out of order, or not theirs, are the candidate's.
        XCTAssertFalse(STTService.isSpeakerEchoFragment("from where", speakerTexts: speaker))
        XCTAssertFalse(STTService.isSpeakerEchoFragment("Dhaka.", speakerTexts: speaker))
        XCTAssertFalse(STTService.isSpeakerEchoFragment("Yes, I can hear you.", speakerTexts: ["Can you hear me okay?"]))
        // Longer lines are the sentence checks' call.
        XCTAssertFalse(STTService.isSpeakerEchoFragment("And where are you from?", speakerTexts: speaker))
    }

    func testMicTurnOverlapsSpeakerOnlyWhenTheOverlapIsInsideTheTurn() {
        let start = Date()
        XCTAssertFalse(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: nil))
        XCTAssertFalse(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: nil, overlapAt: start))
        // A live lane opens its turn after the first words: one chunk of slack.
        XCTAssertTrue(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: start.addingTimeInterval(-0.2)))
        XCTAssertTrue(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: start.addingTimeInterval(2)))
        // Echo of the question before this turn does not make the reply bleed.
        XCTAssertFalse(AttributionArbiter.micTurnOverlappedSpeaker(turnStartedAt: start, overlapAt: start.addingTimeInterval(-1)))
    }

    func testEchoWaitsForTheLaggingSpeakerLane() {
        func context(elapsed: TimeInterval, echo: Bool, dominant: Bool = false) -> STTService.CandidateAttributionDeferralContext {
            .init(
                systemAudioEnabled: true,
                hasSpeakerOverride: false,
                micClearlyDominant: dominant,
                systemSpeechActive: false,
                systemFinalPending: false,
                systemTranscribing: false,
                recentSystemActivity: false,
                elapsed: elapsed,
                // No speaker words yet, so nothing on the mic matches them.
                textDistinctFromSpeaker: true,
                systemSpeechOverlapsTurn: true,
                hasCurrentSpeakerText: false,
                echoAwaitsSpeakerText: echo
            )
        }
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(context(elapsed: 0.2, echo: true)))
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(context(elapsed: 5, echo: true)))
        // Bounded: a lane that never answers cannot hold the candidate forever.
        XCTAssertFalse(STTService.shouldDeferCandidateAttribution(context(elapsed: AppConfig.speakerAttributionOverlapWindow, echo: true)))
        // A loud echo still waits: room echo can out-read the tap.
        XCTAssertTrue(STTService.shouldDeferCandidateAttribution(context(elapsed: 0.2, echo: true, dominant: true)))
        // Unchanged without echo.
        XCTAssertFalse(STTService.shouldDeferCandidateAttribution(context(elapsed: 0.2, echo: false)))
    }

    // MARK: - Speaker final after the mic line has committed

    /// Commits `micLine` as the user's turn, then delivers the speaker's copy of
    /// it, as a lagging speaker lane does. Returns what the mic turn holds after.
    @MainActor
    private func micTurnAfterLateSpeakerFinal(_ micLine: String, speaker: String, nextLine: String = "") -> String {
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        defer {
            service.cancelTurnCommitTimers()
            service.micTurn.reset()
            service.systemTurn.reset()
            service.attribution.reset()
            service.partialTranscript = ""
            service.speakerPartialTranscript = ""
            service.isSystemAudioServiceRunning = wasRunning
        }
        service.attribution.reset()
        service.micTurn.reset()
        service.attribution.isCapturingSpeaker = true
        service.isSystemAudioServiceRunning = true

        let spoken = Date()
        XCTAssertEqual(service.attribution.recordMicFinal(micLine, capturedAt: spoken, couldBeBleed: true), .kept)
        service.micTurn.appendConfirmedText(micLine)
        service.micTurn.startedAt = spoken
        service.commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
        XCTAssertEqual(service.micTurn.confirmedText, "", "the line should have left the open turn")
        XCTAssertEqual(service.attribution.lastMicFinal?.text, micLine, "the arbiter still remembers it")

        service.micTurn.appendConfirmedText(nextLine)
        service.recordSystemFinalTranscription(speaker, capturedAt: spoken)
        return service.micTurn.confirmedText
    }

    @MainActor
    func testLateSpeakerFinalDoesNotReopenACommittedLine() {
        let cases = [
            ("Can you walk me through the design? Okay, thank you.", "Can you walk me through the design?"),
            ("Can you walk me through the design of this system? Sure.", "Can you walk me through the design of this system?"),
            ("Can you walk me through the design?", "Can you walk me through the design?"),
        ]
        for (micLine, speaker) in cases {
            XCTAssertEqual(micTurnAfterLateSpeakerFinal(micLine, speaker: speaker), "", micLine)
        }
    }

    @MainActor
    func testLateSpeakerFinalLeavesTheNextTurnAlone() {
        XCTAssertEqual(
            micTurnAfterLateSpeakerFinal(
                "Can you walk me through the design? Okay, thank you.",
                speaker: "Can you walk me through the design?",
                nextLine: "We use a queue for that."
            ),
            "We use a queue for that."
        )
    }

    /// Still open, the same line gives up the speaker's sentence and keeps the
    /// user's reply.
    @MainActor
    func testRollbackOfAnOpenLineKeepsTheUsersWords() {
        let service = STTService.shared
        defer {
            service.micTurn.reset()
            service.partialTranscript = ""
        }
        service.micTurn.reset()
        let line = "Can you walk me through the design? Okay, thank you."
        service.micTurn.appendConfirmedText(line)
        service.rollBackMicLine(line, comparedWith: ["Can you walk me through the design?"])
        XCTAssertEqual(service.micTurn.confirmedText, "Okay, thank you.")
    }

    @MainActor
    func testRemoveTrailingSegmentReportsWhetherTheTextWasThere() {
        let turn = TurnFinalization(source: .microphone)
        XCTAssertFalse(turn.removeTrailingSegment("Already committed."))
        turn.appendConfirmedText("First line. Second line.")
        XCTAssertFalse(turn.removeTrailingSegment("Already committed."))
        XCTAssertEqual(turn.confirmedText, "First line. Second line.")
        XCTAssertTrue(turn.removeTrailingSegment("Second line."))
        XCTAssertEqual(turn.confirmedText, "First line.")
    }

    // MARK: - Order and the live row on lanes that stream

    private final class CommittedTurns: @unchecked Sendable {
        private let lock = NSLock()
        private var turns: [ConversationTurn] = []
        func add(_ turn: ConversationTurn) { lock.lock(); turns.append(turn); lock.unlock() }
        var all: [ConversationTurn] { lock.lock(); defer { lock.unlock() }; return turns }
    }

    @MainActor
    private func resetEchoState(_ service: STTService) {
        service.cancelTurnCommitTimers()
        service.micTurn.reset()
        service.systemTurn.reset()
        service.attribution.reset()
        service.lastStreamedWordsEndAt.removeAll()
        service.partialTranscript = ""
        service.speakerPartialTranscript = ""
    }

    /// The mic's turn began with the speaker's echo and held it until their
    /// words arrived. What was left was the user's reply, and it kept the
    /// echo's start: filed above the question it answered.
    @MainActor
    func testReplyThatFollowedAnEchoIsFiledAfterTheSpeakersLine() async throws {
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        defer {
            resetEchoState(service)
            service.isSystemAudioServiceRunning = wasRunning
        }
        resetEchoState(service)
        service.isSystemAudioServiceRunning = true
        service.attribution.isCapturingSpeaker = true

        let question = "What's your name? What are you doing right now?"
        let began = Date().addingTimeInterval(-20)
        var t: TimeInterval = 1
        while t < 7 {
            service.attribution.hearSpeakerChunk(rms: 0.05, at: began.addingTimeInterval(t))
            t += AppConfig.audioChunkDuration
        }
        _ = service.attribution.recordSpeakerFinal(question, capturedAt: began.addingTimeInterval(7), at: Date())

        let committed = CommittedTurns()
        let subscription = EventBus.shared.subscribe(
            on: .main,
            filter: { if case .transcriptionFinal = $0 { return true } else { return false } }
        ) { event in
            if case .transcriptionFinal(let turn) = event { committed.add(turn) }
        }
        defer { subscription.cancel() }

        service.micTurn.startedAt = began.addingTimeInterval(1)
        service.micTurn.holdsPossibleEcho = true
        service.micTurn.appendConfirmedText("\(question) Okay, I will do that.")
        service.commitPendingTurn(source: .microphone, allowAttributionDeferral: false)
        try await Task.sleep(for: .milliseconds(100))

        let turn = try XCTUnwrap(committed.all.last)
        XCTAssertEqual(turn.text, "Okay, I will do that.")
        XCTAssertGreaterThanOrEqual(turn.timestamp, began.addingTimeInterval(6.5), "after the speaker stopped, not when the echo began")
    }

    @MainActor
    func testAMicTurnStampedLongBeforeItsWordsIsMovedUpToThem() {
        let service = STTService.shared
        defer { resetEchoState(service) }
        resetEchoState(service)
        let now = Date()
        service.micTurn.startedAt = now.addingTimeInterval(-120)
        service.restrainStreamedOnset(of: service.micTurn, source: .microphone, window: 10...13, endedAt: now)
        XCTAssertEqual(try XCTUnwrap(service.micTurn.startedAt).timeIntervalSince(now), -(3 + StreamClock.typicalLag), accuracy: 0.001)

        // Keep a plausible microphone onset; correct a stale speaker onset from its words too.
        service.micTurn.startedAt = now.addingTimeInterval(-4)
        service.restrainStreamedOnset(of: service.micTurn, source: .microphone, window: 10...13, endedAt: now)
        XCTAssertEqual(try XCTUnwrap(service.micTurn.startedAt).timeIntervalSince(now), -4, accuracy: 0.001)
        service.systemTurn.startedAt = now.addingTimeInterval(-120)
        service.restrainStreamedOnset(of: service.systemTurn, source: .systemAudio, window: 10...13, endedAt: now)
        XCTAssertEqual(try XCTUnwrap(service.systemTurn.startedAt).timeIntervalSince(now), -4.2, accuracy: 0.001)
    }

    /// AssemblyAI Universal reported "Are you sure?" from ~1s before its audio, and
    /// the clock's typical lag moved it 3.3s ahead of where the speaker's own sound
    /// began: it sorted above the user's earlier "No." (live replay 2026-11-13).
    @MainActor
    func testASpeakerTurnKeepsTheOnsetItsOwnSoundGaveIt() throws {
        let service = STTService.shared
        defer { resetEchoState(service); service.streamClocks.removeAll(); service.lastStreamedCommitAt.removeAll() }
        resetEchoState(service)
        service.streamClocks.removeAll()
        service.lastStreamedCommitAt.removeAll()
        let now = Date()
        let soundBegan = now.addingTimeInterval(-1.5)
        service.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: soundBegan)
        service.handleStreamingEvent(.turnStarted, source: .systemAudio, now: now)
        service.restrainStreamedOnset(of: service.systemTurn, source: .systemAudio, window: 10...13, endedAt: now)
        XCTAssertEqual(try XCTUnwrap(service.systemTurn.startedAt).timeIntervalSince(soundBegan), 0, accuracy: 0.05,
                       "the provider's clock does not override the lane's own sound")

        // Sound that began before the previous commit belongs to that turn: the clock decides.
        resetEchoState(service)
        service.attribution.hearVoiceDecision(on: .systemAudio, isSpeech: true, at: soundBegan)
        service.lastStreamedCommitAt[.systemAudio] = now.addingTimeInterval(-1)
        service.handleStreamingEvent(.turnStarted, source: .systemAudio, now: now)
        service.restrainStreamedOnset(of: service.systemTurn, source: .systemAudio, window: 10...13, endedAt: now)
        XCTAssertEqual(try XCTUnwrap(service.systemTurn.startedAt).timeIntervalSince(now), -4.2, accuracy: 0.05)
    }

    /// After a few turns the lane's clock is known, and a start stamped from a
    /// burst held open since long before is put where the words really began.
    @MainActor
    func testAMicTurnStartIsTakenFromTheLanesClockOnceItIsKnown() throws {
        let service = STTService.shared
        defer { resetEchoState(service); service.streamClocks.removeAll() }
        resetEchoState(service)
        service.streamClocks.removeAll()
        let laneBegan = Date().addingTimeInterval(-300)
        for turn in 0..<3 {
            let ends = 13.0 + 12 * Double(turn)
            service.micTurn.startedAt = nil
            service.restrainStreamedOnset(
                of: service.micTurn, source: .microphone,
                window: (ends - 3)...ends, endedAt: laneBegan.addingTimeInterval(ends + 0.8)
            )
        }
        service.micTurn.startedAt = laneBegan.addingTimeInterval(-3_000)
        service.restrainStreamedOnset(
            of: service.micTurn, source: .microphone,
            window: 49...52, endedAt: laneBegan.addingTimeInterval(52.8)
        )
        let moved = try XCTUnwrap(service.micTurn.startedAt)
        XCTAssertEqual(moved.timeIntervalSince(laneBegan), 49, accuracy: 1.5, "where the words began, not 6s earlier")
    }

    /// A lane that reports a turn's end late must not push the next turn's start
    /// past audio that was already playing: the echo then looked as if it began
    /// after the speaker stopped, and was cut from nothing.
    @MainActor
    func testTheNextTurnCannotStartBeforeThePreviousOnesWordsButMayStartBeforeItsLateEnd() throws {
        let service = STTService.shared
        defer { resetEchoState(service); service.streamClocks.removeAll(); service.lastStreamedTurnEndAt.removeAll(); service.lastStreamedCommitAt.removeAll() }
        resetEchoState(service)
        service.streamClocks.removeAll()
        service.lastStreamedCommitAt.removeAll()
        let laneBegan = Date().addingTimeInterval(-300)
        for turn in 0..<3 {
            let ends = 13.0 + 12 * Double(turn)
            service.handleStreamingEvent(
                .turnEnded(text: "", confidence: 1, audioWindow: (ends - 3)...ends),
                source: .microphone, now: laneBegan.addingTimeInterval(ends + 0.8)
            )
        }
        // The next turn's words end at 40s but the provider says so at 46s.
        service.handleStreamingEvent(
            .turnEnded(text: "", confidence: 1, audioWindow: 37...40),
            source: .microphone, now: laneBegan.addingTimeInterval(46)
        )
        // The mic's burst for the following turn began at 41s.
        service.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: laneBegan.addingTimeInterval(41))
        service.micTurn.startedAt = nil
        service.handleStreamingEvent(.turnStarted, source: .microphone, now: laneBegan.addingTimeInterval(47))
        let started = try XCTUnwrap(service.micTurn.startedAt)
        XCTAssertEqual(started.timeIntervalSince(laneBegan), 41, accuracy: 1.5)
    }

    /// The echo of the speaker's question stayed on the user's row, under
    /// LISTENING, long after the speaker had finished.
    @MainActor
    func testLiveMicLineGivesBackTheSpeakersEchoOnceTheMicHeardThem() {
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        defer {
            resetEchoState(service)
            service.isSystemAudioServiceRunning = wasRunning
        }
        resetEchoState(service)
        service.isSystemAudioServiceRunning = true
        service.attribution.isCapturingSpeaker = true

        let question = "What's your name? What are you doing right now?"
        let line = "\(question) Okay, I will do that."
        _ = service.attribution.recordSpeakerFinal(question, capturedAt: Date(), at: Date())

        // The mic has not heard them yet: nothing is known to be echo.
        service.micTurn.startedAt = Date().addingTimeInterval(-2)
        XCTAssertEqual(service.micPartialWithoutSpeakerEcho(line), line)

        let began = Date().addingTimeInterval(-2)
        for (source, offset) in [(AudioSource.systemAudio, 0.0), (.microphone, 0.1), (.systemAudio, 0.3), (.microphone, 0.4)] {
            // The mic runs over the speaker's sound, not only their voice detector.
            if source == .systemAudio {
                service.attribution.hearSpeakerChunk(rms: 0.05, at: began.addingTimeInterval(offset))
            }
            service.attribution.hearVoiceDecision(on: source, isSpeech: true, at: began.addingTimeInterval(offset))
        }
        XCTAssertTrue(service.micTurnHeardSpeakerEcho)
        // Overlap alone cannot erase the independent reply, even before the
        // energy heuristic recognizes a louder local voice.
        XCTAssertEqual(service.micPartialWithoutSpeakerEcho(line), "Okay, I will do that.")
        // The user spoke after the speaker stopped: their words stay, the echo goes.
        service.attribution.hearMicChunk(rms: 0.08, isSpeech: true, at: Date())
        XCTAssertEqual(service.micPartialWithoutSpeakerEcho(line), "Okay, I will do that.")
        XCTAssertEqual(service.micPartialWithoutSpeakerEcho(question), "")
        XCTAssertEqual(service.micPartialWithoutSpeakerEcho("Okay, I will"), "Okay, I will")
    }
}
