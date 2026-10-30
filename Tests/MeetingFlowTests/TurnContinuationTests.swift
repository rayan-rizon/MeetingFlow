import XCTest
@testable import MeetingFlow

final class TurnContinuationTests: XCTestCase {
    private let committedAt = Date(timeIntervalSince1970: 1_000)

    private func turn(
        _ text: String,
        at offset: TimeInterval,
        speaker: SpeakerLabel = .interviewer,
        source: TranscriptSource = .systemAudio,
        voice: String? = "soniox:1",
        pause: TimeInterval? = nil
    ) -> ConversationTurn {
        var turn = ConversationTurn(speaker: speaker, text: text,
                                    timestamp: committedAt.addingTimeInterval(offset), confidence: 0.9,
                                    transcriptSource: source, speakerIdentityID: voice)
        turn.pauseBefore = pause
        return turn
    }

    func testFragmentResumedWithinWindowJoinsThePreviousTurn() {
        let previous = turn("Recently?", at: -1)
        let continued = ConversationContextManager.continuedTurn(
            previous: previous, incoming: turn("The Jamuna River?", at: 0.8), previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2))
        XCTAssertEqual(continued?.text, "Recently? The Jamuna River?")
        XCTAssertEqual(continued?.id, previous.id)
        XCTAssertEqual(continued?.timestamp, previous.timestamp)
    }

    func testSpeechStartedBeforeTheCommitStillJoins() {
        let continued = ConversationContextManager.continuedTurn(
            previous: turn("Have you visited", at: -2), incoming: turn("the river at night?", at: -0.2),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2))
        XCTAssertEqual(continued?.text, "Have you visited the river at night?")
    }

    func testLaterSpeechIsATurnOfItsOwn() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Next question.", at: 2),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testAnotherVoiceNeverJoins() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Yes.", at: 0.5, voice: "soniox:2"),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Yes.", at: 0.5, speaker: .candidate),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testFollowUpQuestionJoinsDespiteAVoiceFlip() {
        // Soniox labelled the second half of one reading as another voice.
        let previous = turn("What's your name?", at: -1)
        let continued = ConversationContextManager.continuedTurn(
            previous: previous, incoming: turn("And where are you from?", at: 0.5, voice: "soniox:2", pause: 0.66),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(1))
        XCTAssertEqual(continued?.text, "What's your name? And where are you from?")
        XCTAssertEqual(continued?.speakerIdentityID, "soniox:1")
        // Not after a longer pause, nor without a provider clock to measure it.
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: previous, incoming: turn("And where are you from?", at: 0.5, voice: "soniox:2", pause: 1.3),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(1)))
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: previous, incoming: turn("And where are you from?", at: 0.5, voice: "soniox:2"),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(1)))
        // A reply from another voice is its own turn, however quick.
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: previous, incoming: turn("Yes, it's Rayan.", at: 0.5, voice: "soniox:2", pause: 0.3),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(1)))
    }

    func testStatementJoinsTheQuestionDespiteAVoiceFlip() {
        // Soniox: "What's your name? What's your plan for tomorrow?" as voice 1,
        // then "I think you should quit…" as voice 2 after 0.48s.
        let previous = turn("What's your name? What's your plan for tomorrow?", at: -2.4)
        let continued = ConversationContextManager.continuedTurn(
            previous: previous,
            incoming: turn("I think you should quit this as soon as possible.", at: 0.5, voice: "soniox:2", pause: 0.48),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2.4))
        XCTAssertEqual(continued?.text,
                       "What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible.")
        XCTAssertEqual(continued?.id, previous.id)
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: previous, incoming: turn("Sure, go ahead.", at: 0.5, voice: "soniox:2", pause: 0.3),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(1)))
    }

    @MainActor
    func testTheSameSpeechCapturedTwiceIsARepeat() {
        let full = "What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible."
        XCTAssertTrue(ConversationContextManager.isRepeatedCapture(
            full, "What's your plan for tomorrow? I think you quit this as soon as possible."))
        // Repeating an earlier line and going on adds words: it stands.
        XCTAssertFalse(ConversationContextManager.isRepeatedCapture("What's your plan for tomorrow?", full))
        // A new question that shares the opening words stands.
        XCTAssertFalse(ConversationContextManager.isRepeatedCapture(
            "What's your plan for tomorrow?", "What's your plan for next week?"))
        XCTAssertFalse(ConversationContextManager.isRepeatedCapture(
            "You should quit this as soon as possible.", "You should not quit this as soon as possible."))
        XCTAssertFalse(ConversationContextManager.isRepeatedCapture(
            "How many people were on the team?", "How many people were on the team? 12?"))
        XCTAssertFalse(ConversationContextManager.isRepeatedCapture("Why?", "Why?"))
    }

    @MainActor
    func testRepeatOfTheSpeakersLineIsDropped() {
        let context = ConversationContextManager.shared
        context.clear()
        let full = turn("What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible.", at: -10)
        context.addTurn(full, now: committedAt.addingTimeInterval(-4))
        let repeated = turn("What's your plan for tomorrow? I think you quit this as soon as possible.", at: 0, voice: "soniox:2")
        let stored = context.addTurn(repeated, now: committedAt)
        XCTAssertFalse(context.history.contains { $0.id == stored.id })
        XCTAssertEqual(context.history.map(\.text), [full.text])
        // Asked again after the candidate answered: a new turn.
        context.addTurn(turn("I'm not sure, let me think.", at: 2, speaker: .candidate, source: .microphone, voice: nil),
                        now: committedAt.addingTimeInterval(3))
        context.addTurn(turn("What's your plan for tomorrow? I think you should quit.", at: 5), now: committedAt.addingTimeInterval(6))
        XCTAssertEqual(context.history.filter { $0.speaker == .interviewer }.count, 2)
        context.clear()
        context.addTurn(full, now: committedAt.addingTimeInterval(-4))
        // The same words asked again much later are a new turn.
        context.addTurn(turn("What's your plan for tomorrow? I think you should quit.", at: 60), now: committedAt.addingTimeInterval(60))
        XCTAssertEqual(context.history.count, 2)
        context.clear()
    }

    @MainActor
    func testMicEchoOfAJoinedPartIsDroppedAndTheAnswerKept() {
        // Live replay, 2026-10-30: the echo of the question's second part came
        // 9.5s after the joined turn began, past the 8s bleed window, and was
        // filed as the candidate's own line.
        let context = ConversationContextManager.shared
        context.clear()
        let first = turn("Can you tell me about the time you had to handle a difficult stakeholder?", at: 0)
        context.addTurn(first, now: committedAt.addingTimeInterval(5.3))
        let second = turn("The project that was running late,", at: 5.24, pause: 0.53)
        let joined = context.addTurn(second, now: committedAt.addingTimeInterval(8.3))
        XCTAssertEqual(joined.id, first.id)
        XCTAssertEqual(joined.latestFragment, "The project that was running late,")

        let echo = turn("The project that was running late,", at: 9.51, speaker: .candidate, source: .microphone, voice: nil)
        context.addTurn(echo, now: committedAt.addingTimeInterval(9.52))
        let answer = turn("Sure. Last year our launch slipped by two weeks.", at: 12.97,
                          speaker: .candidate, source: .microphone, voice: nil)
        context.addTurn(answer, now: committedAt.addingTimeInterval(20.6))

        XCTAssertEqual(context.history.map(\.speaker), [.interviewer, .candidate])
        XCTAssertEqual(context.history.last?.text, answer.text)
        context.clear()
    }

    func testCandidateLineBegunEarlierDoesNotSplitTheQuestion() {
        let question = turn("What's your name?", at: -1)
        // Begun before the question, committed between its halves.
        let earlier = turn("We were talking about the launch.", at: -20, speaker: .candidate, source: .microphone, voice: nil)
        XCTAssertFalse(ConversationContextManager.someoneElseSpokeSince(question, in: [earlier, question]))
        // Begun after it: the next words answer the candidate.
        let reply = turn("Rayan.", at: -0.5, speaker: .candidate, source: .microphone, voice: nil)
        XCTAssertTrue(ConversationContextManager.someoneElseSpokeSince(question, in: [question, reply]))
        let answer = ConversationTurn(speaker: .ai, text: "I'm «your name».",
                                      timestamp: committedAt, confidence: 1, transcriptSource: .systemAudio)
        XCTAssertFalse(ConversationContextManager.someoneElseSpokeSince(question, in: [question, answer]))
    }

    func testMicrophoneTurnsBesideSystemAudioNeverJoin() {
        // `.microphone` turns can still be reclaimed whole as speaker bleed.
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("I worked on", at: -1, speaker: .candidate, source: .microphone, voice: nil),
            incoming: turn("the payments team.", at: 0.5, speaker: .candidate, source: .microphone, voice: nil),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testMicrophoneOnlyMeetingJoins() {
        let continued = ConversationContextManager.continuedTurn(
            previous: turn("Tell me about", at: -1, source: .microphoneOnly),
            incoming: turn("your last project.", at: 0.4, source: .microphoneOnly),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2))
        XCTAssertEqual(continued?.text, "Tell me about your last project.")
    }

    func testWordLimitStopsAMonologueBecomingOneTurn() {
        let long = Array(repeating: "word", count: ConversationContextManager.continuationWordLimit).joined(separator: " ")
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn(long, at: -1), incoming: turn("And more?", at: 0.3),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(2)))
    }

    func testNoPreviousCommitNoJoin() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Recently?", at: -1), incoming: turn("Right?", at: 0.3), previousAddedAt: nil, now: committedAt))
    }

    func testProviderPauseDecidesOnALaggingLane() {
        // Ten seconds behind: the local onset is clamped to the previous commit
        // and the commit lands late, but the provider clock still sees the pause.
        let lagging = committedAt.addingTimeInterval(12)
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Why?", at: -1), incoming: turn("Okay. What would you do next time?", at: 0, pause: 5.4),
            previousAddedAt: committedAt, now: lagging))
        XCTAssertEqual(ConversationContextManager.continuedTurn(
            previous: turn("So tell me, how", at: -1), incoming: turn("did you handle it?", at: 0, pause: 0.6),
            previousAddedAt: committedAt, now: lagging)?.text, "So tell me, how did you handle it?")
    }

    func testWithoutProviderClockLateCommitsStayApart() {
        XCTAssertNil(ConversationContextManager.continuedTurn(
            previous: turn("Why?", at: -1), incoming: turn("Okay.", at: 0),
            previousAddedAt: committedAt, now: committedAt.addingTimeInterval(12)))
    }

    func testRelayFrameCarriesItsSpeechTiming() {
        let frame = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Recently?","speech_start":4.0,"speech_end":4.6}"#
        guard case .turnEnded(_, _, _, let window)? = StreamingLaneEngine.parse(Data(frame.utf8)) else {
            return XCTFail("Final frame lost")
        }
        XCTAssertEqual(window, 4.0...4.6)
    }

    func testFluxAudioWindowIsNotSpeechTiming() {
        // Flux windows include the silence: every turn starts where the last ended.
        let frame = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Why?","audio_window_start":8.2,"audio_window_end":9.9}"#
        guard case .turnEnded(_, _, _, let window)? = StreamingLaneEngine.parse(Data(frame.utf8)) else {
            return XCTFail("Final frame lost")
        }
        XCTAssertNil(window)
    }

    func testWordRepeatedAcrossTheSeamIsKeptOnce() {
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Hi. Thanks.", "Thanks for joining."),
                       "Hi. Thanks for joining.")
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Thanks.", "Thanks for joining."),
                       "Thanks for joining.")
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Recently?", "The Jamuna River?"),
                       "Recently? The Jamuna River?")
        // Two repeated words go together; an unrelated shared word stays.
        XCTAssertEqual(ConversationContextManager.joinedContinuation("Tell me about", "me about yourself."),
                       "Tell me about yourself.")
        XCTAssertEqual(ConversationContextManager.joinedContinuation("I said no.", "Really, no."),
                       "I said no. Really, no.")
    }
}

final class ContinuedAnswerTests: XCTestCase {
    func testAnswerToTheContinuedTurnReplacesTheHalfAnswer() {
        let turnID = UUID(), half = UUID()
        let last = (turnID: turnID, turnText: "What's your name?", responseID: half)
        XCTAssertEqual(ResponseManager.supersededAnswer(
            lastDelivered: last, turnID: turnID, turnText: "What's your name? And where are you from?"), half)
        // The same line answered again (regenerate) keeps its earlier answer.
        XCTAssertNil(ResponseManager.supersededAnswer(
            lastDelivered: last, turnID: turnID, turnText: "What's your name?"))
        // Another question never replaces an earlier answer.
        XCTAssertNil(ResponseManager.supersededAnswer(
            lastDelivered: last, turnID: UUID(), turnText: "Why this company?"))
        XCTAssertNil(ResponseManager.supersededAnswer(lastDelivered: nil, turnID: turnID, turnText: "x"))
    }

    @MainActor
    func testRemovingTheHalfAnswerLeavesTheQuestion() {
        let context = ConversationContextManager.shared
        context.clear()
        let question = ConversationTurn(speaker: .interviewer, text: "What's your name?", confidence: 0.9,
                                        transcriptSource: .systemAudio)
        context.addTurn(question)
        let answer = ConversationTurn(id: UUID(), speaker: .ai, text: "I'm «your name».", confidence: 0.9)
        context.addTurn(answer)
        context.removeAnswer(id: answer.id)
        // Only an AI answer can be removed this way.
        context.removeAnswer(id: question.id)
        XCTAssertEqual(context.history.map(\.text), ["What's your name?"])
        context.clear()
    }
}

final class ContinuationHoldTests: XCTestCase {
    private func decide(words: Bool = false, sound: Bool = false, sounding: Bool = false,
                        at elapsed: TimeInterval) -> ResponseManager.ContinuationHold {
        ResponseManager.continuationHoldDecision(newWords: words, soundSinceCommit: sound || sounding,
                                                 soundingNow: sounding, elapsed: elapsed)
    }

    func testAQuestionOnItsOwnWaitsOnlyTheGrace() {
        XCTAssertEqual(decide(at: 0.2), .wait)
        XCTAssertEqual(decide(at: ResponseManager.continuationGrace), .answer)
    }

    func testNextSentenceHoldsTheAnswer() {
        XCTAssertEqual(decide(sound: true, at: 0.9), .wait)
        XCTAssertEqual(decide(words: true, sound: true, at: 2.5), .wait)
        // A long monologue does not hold the answer forever.
        XCTAssertEqual(decide(words: true, at: ResponseManager.continuationHoldLimit), .answer)
    }

    func testSoundWithoutWordsIsNotSpeech() {
        XCTAssertEqual(decide(sound: true, at: ResponseManager.continuationWordsDeadline), .answer)
    }

    func testOngoingSpeechWaitsForItsLateWords() {
        // Soniox: sound from 0.9s, first words 1.5s after the commit.
        XCTAssertEqual(decide(sounding: true, at: 1.5), .wait)
        XCTAssertEqual(decide(sounding: true, at: ResponseManager.continuationSoundDeadline), .answer)
    }
}
