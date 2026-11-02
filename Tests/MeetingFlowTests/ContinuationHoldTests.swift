import XCTest
@testable import MeetingFlow

/// The decision itself: given what the speaker's lane is doing and how long it
/// has been since the question committed, wait or answer.
final class ContinuationHoldDecisionTests: XCTestCase {
    private func decide(words: Bool = false, sound: Bool = false, sounding: Bool = false,
                        at elapsed: TimeInterval) -> ContinuationHold.Decision {
        ContinuationHold.decision(newWords: words, soundSinceCommit: sound || sounding,
                                  soundingNow: sounding, elapsed: elapsed)
    }

    /// Measured on live replays (Soniox returned a sentence's first words 1.5s
    /// after the commit), and mirrored in the Windows policy. A change here is
    /// a decision, not an accident.
    func testTheTunedWindowsAreTheMeasuredOnes() {
        XCTAssertEqual(ContinuationHold.grace, 0.6)
        XCTAssertEqual(ContinuationHold.wordsDeadline, 1.2)
        XCTAssertEqual(ContinuationHold.soundDeadline, 2.5)
        XCTAssertEqual(ContinuationHold.limit, 4)
    }

    func testAQuestionOnItsOwnWaitsOnlyTheGrace() {
        XCTAssertEqual(decide(at: 0.2), .wait)
        XCTAssertEqual(decide(at: ContinuationHold.grace), .answer)
    }

    func testNextSentenceHoldsTheAnswer() {
        XCTAssertEqual(decide(sound: true, at: 0.9), .wait)
        XCTAssertEqual(decide(words: true, sound: true, at: 2.5), .wait)
        // A long monologue does not hold the answer forever.
        XCTAssertEqual(decide(words: true, at: ContinuationHold.limit), .answer)
    }

    func testSoundWithoutWordsIsNotSpeech() {
        XCTAssertEqual(decide(sound: true, at: ContinuationHold.wordsDeadline), .answer)
    }

    func testOngoingSpeechWaitsForItsLateWords() {
        // Soniox: sound from 0.9s, first words 1.5s after the commit.
        XCTAssertEqual(decide(sounding: true, at: 1.5), .wait)
        XCTAssertEqual(decide(sounding: true, at: ContinuationHold.soundDeadline), .answer)
    }

    // MARK: A question left mid-sentence

    private func decideUnfinished(words: Bool = false, sound: Bool = false, quietFor: TimeInterval,
                                  at elapsed: TimeInterval) -> ContinuationHold.Decision {
        ContinuationHold.decision(newWords: words, soundSinceCommit: sound, elapsed: elapsed,
                                  unfinished: true, quietFor: quietFor)
    }

    func testAnUnfinishedQuestionWaitsForAThinkingPauseToEnd() {
        // Flux ends a turn at 1.8s of silence: 0.2s into the hold the speaker
        // has been quiet for 2s, which a finished question would not wait for.
        XCTAssertEqual(decide(at: 1.0), .answer)
        XCTAssertEqual(decideUnfinished(quietFor: 2.0, at: 0.2), .wait)
        // Live Flux replay: 2.5s of quiet came 0.1s before the speaker went on.
        XCTAssertEqual(decideUnfinished(quietFor: 2.6, at: 0.8), .wait)
        XCTAssertEqual(decideUnfinished(quietFor: ContinuationHold.unfinishedPause, at: 1.2), .answer)
    }

    func testAnUnfinishedQuestionAlreadyHeldByItsLaneWaitsOnlyTheRest() {
        // The Soniox relay held the fragment for its own 2.5s from 0.3s into
        // the pause: about 0.2s of the quiet is left to wait.
        XCTAssertEqual(decideUnfinished(quietFor: 2.8, at: 0), .wait)
        XCTAssertEqual(decideUnfinished(quietFor: 3.0, at: 0.2), .answer)
    }

    func testTheRestOfAnUnfinishedQuestionIsWaitedForPastTheUsualLimit() {
        // The rest is a long sentence that commits 4.4s after the fragment.
        XCTAssertEqual(decideUnfinished(words: true, sound: true, quietFor: 0, at: 4.4), .wait)
        XCTAssertEqual(decideUnfinished(words: true, sound: true, quietFor: 0, at: ContinuationHold.unfinishedLimit), .answer)
    }

    func testNoiseWithoutWordsReleasesAnUnfinishedQuestionAtTheUsualLimit() {
        XCTAssertEqual(decideUnfinished(sound: true, quietFor: 0, at: 3.9), .wait)
        XCTAssertEqual(decideUnfinished(sound: true, quietFor: 0, at: ContinuationHold.limit), .answer)
    }
}

/// The wait itself: a question that committed while the speaker may still be
/// finishing it is held, then either answered on its own, answered whole with
/// the sentence that joined it, or dropped because the generation was superseded.
///
/// Time is fake: every poll advances the clock by 100ms, so a hold that would
/// take seconds runs instantly and exactly.
@MainActor
final class ContinuationHoldTests: XCTestCase {

    @MainActor
    private final class Clock {
        var now = Date(timeIntervalSince1970: 5_000)
        func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    /// What the test controls: the speaker's lane over time, and the conversation's copy of the turn.
    @MainActor
    private final class Scene {
        let clock = Clock()
        let committedAt: Date
        var activity: (_ elapsed: TimeInterval) -> ContinuationHold.Activity = { _ in .quiet }
        var storedText: (_ elapsed: TimeInterval) -> String?
        var onPause: () -> Void = {}
        private(set) var polls = 0

        init(storedText: @escaping (_ elapsed: TimeInterval) -> String?) {
            committedAt = clock.now
            self.storedText = storedText
        }

        var elapsed: TimeInterval { clock.now.timeIntervalSince(committedAt) }

        func makeHold() -> ContinuationHold {
            ContinuationHold(environment: .init(
                speakerActivity: { [unowned self] _ in activity(elapsed) },
                storedText: { [unowned self] _ in storedText(elapsed) },
                now: { [unowned self] in clock.now },
                pause: { [unowned self] in
                    polls += 1
                    onPause()
                    clock.advance(0.1)
                }
            ))
        }
    }

    private let turn = ConversationTurn(
        speaker: .interviewer,
        text: "What's your name?",
        confidence: 0.9,
        transcriptSource: .systemAudio
    )

    private func scene(storedText: @escaping (TimeInterval) -> String? = { _ in "What's your name?" }) -> Scene {
        Scene(storedText: storedText)
    }

    // MARK: Answering on its own

    func testAQuestionOnItsOwnIsAnsweredOnceTheGraceHasPassed() async {
        let scene = scene()
        let hold = scene.makeHold()

        let superseded = await hold.hold(turn, committedAt: scene.committedAt)

        XCTAssertFalse(superseded, "nothing joined it: answer it now")
        XCTAssertEqual(scene.elapsed, ContinuationHold.grace, accuracy: 0.11, "it waited the grace, no longer")
        XCTAssertFalse(hold.isHolding(turn), "the hold is released")
    }

    func testTheTurnIsHeldWhileItWaits() async {
        let scene = scene()
        let hold = scene.makeHold()
        var heldWhileWaiting: [Bool] = []
        scene.onPause = { heldWhileWaiting.append(hold.isHolding(self.turn)) }

        _ = await hold.hold(turn, committedAt: scene.committedAt)

        XCTAssertFalse(heldWhileWaiting.isEmpty)
        XCTAssertTrue(heldWhileWaiting.allSatisfy { $0 }, "the continuation's own call can see it is being held")
    }

    func testASpeakerWhoKeepsTalkingHoldsTheAnswerUntilTheLimit() async {
        let scene = scene()
        scene.activity = { _ in .init(newWords: true, sound: true, soundingNow: true) }
        let hold = scene.makeHold()

        let superseded = await hold.hold(turn, committedAt: scene.committedAt)

        XCTAssertFalse(superseded)
        XCTAssertEqual(scene.elapsed, ContinuationHold.limit, accuracy: 0.11, "a monologue does not hold it forever")
        XCTAssertFalse(hold.isHolding(turn))
    }

    func testSoundThatNeverBecomesWordsIsAnsweredAtTheWordsDeadline() async {
        let scene = scene()
        scene.activity = { _ in .init(newWords: false, sound: true, soundingNow: false) }
        let hold = scene.makeHold()

        _ = await hold.hold(turn, committedAt: scene.committedAt)

        XCTAssertEqual(scene.elapsed, ContinuationHold.wordsDeadline, accuracy: 0.11, "a cough is not a sentence")
    }

    // MARK: A continuation

    func testASentenceThatJoinsTheTurnMakesTheAnswerWaitForTheWholeQuestion() async {
        let scene = scene(storedText: { $0 >= 0.3 ? "What's your name? And where are you from?" : "What's your name?" })
        let hold = scene.makeHold()

        let superseded = await hold.hold(turn, committedAt: scene.committedAt)

        XCTAssertTrue(superseded, "the answer now belongs to the longer turn")
        XCTAssertEqual(scene.elapsed, 0.3, accuracy: 0.11)
        XCTAssertTrue(hold.isHolding(turn), "left set: the continuation's own call reads it to answer at once")
    }

    func testAnUnfinishedQuestionIsAnsweredWholeWhenItsRestJoinsAfterAThinkingPause() async {
        let fragment = ConversationTurn(speaker: .interviewer, text: "Tell me about your experience with",
                                        confidence: 0.9, transcriptSource: .systemAudio)
        // Live replay on Flux: a 2.2s pause, which Flux ends the turn 1.8s into.
        // The rest starts 0.4s after the commit, its words show from 1s and it
        // joins when it commits, 4.4s after the fragment.
        let scene = scene(storedText: { $0 >= 4.4 ? "Tell me about your experience with distributed systems and Kafka."
                                                   : "Tell me about your experience with" })
        scene.activity = { elapsed in
            elapsed < 0.4
                ? .init(newWords: false, sound: false, soundingNow: false, quietFor: 1.8 + elapsed)
                : .init(newWords: elapsed >= 1.0, sound: true, soundingNow: true, quietFor: 0)
        }
        let hold = scene.makeHold()

        let superseded = await hold.hold(fragment, committedAt: scene.committedAt)

        XCTAssertTrue(superseded, "the fragment was not answered on its own")
        XCTAssertEqual(scene.elapsed, 4.4, accuracy: 0.11)
    }

    func testATurnThatIsNoLongerInTheConversationIsNotAnswered() async {
        let scene = scene(storedText: { _ in nil })
        let hold = scene.makeHold()

        let superseded = await hold.hold(turn, committedAt: scene.committedAt)

        XCTAssertTrue(superseded)
        XCTAssertEqual(scene.polls, 0, "decided on the first look")
    }

    // MARK: Superseded

    func testACancelledWaitCountsAsSupersededAndLeavesTheHoldForTheNewerCall() async {
        let scene = scene()
        scene.activity = { _ in .init(newWords: true, sound: true, soundingNow: true) }
        let hold = scene.makeHold()

        let waiting = Task { await hold.hold(turn, committedAt: scene.committedAt) }
        waiting.cancel()
        let superseded = await waiting.value

        XCTAssertTrue(superseded)
        XCTAssertTrue(hold.isHolding(turn))
    }

    // MARK: Releasing

    func testReleasingOnlyClearsTheTurnThatIsHeld() async {
        let scene = scene(storedText: { _ in nil })
        let hold = scene.makeHold()
        _ = await hold.hold(turn, committedAt: scene.committedAt)
        XCTAssertTrue(hold.isHolding(turn))

        hold.release(ConversationTurn(speaker: .interviewer, text: "Another", confidence: 0.9))
        XCTAssertTrue(hold.isHolding(turn), "another turn's release does not touch it")

        hold.release(turn)
        XCTAssertFalse(hold.isHolding(turn))
    }

    func testNothingIsHeldBeforeAnyWait() {
        let hold = scene().makeHold()

        XCTAssertFalse(hold.isHolding(turn))
    }
}

/// The same wait inside the real manager: it must read the conversation's copy of
/// the turn and the speaker's real lane, not only behave when handed fakes. Real
/// time, so each test waits about as long as the grace or a little more.
@MainActor
final class ContinuationHoldWiringTests: XCTestCase {
    private let question = ConversationTurn(
        speaker: .interviewer,
        text: "What's your name?",
        confidence: 0.9,
        transcriptSource: .systemAudio
    )

    override func setUp() async throws {
        ConversationContextManager.shared.clear()
        STTService.shared.speakerPartialTranscript = ""
    }

    override func tearDown() async throws {
        ConversationContextManager.shared.clear()
        STTService.shared.speakerPartialTranscript = ""
    }

    /// The hold reads the conversation through a weak reference to its manager,
    /// so a test has to keep the manager alive for as long as it waits.
    private func manager() -> ResponseManager {
        ResponseManager(transport: ScriptedAnswerTransport(streams: []))
    }

    /// An unrelated line that comes first in the conversation, so the hold has to
    /// find its own turn by id instead of taking whatever is at the front.
    private func addEarlierLine() {
        ConversationContextManager.shared.addTurn(
            ConversationTurn(
                speaker: .candidate,
                text: "Thanks for having me.",
                timestamp: question.timestamp.addingTimeInterval(-10),
                confidence: 0.9
            )
        )
    }

    func testTheManagerHoldsAnUncontinuedQuestionForTheGraceThenAnswersIt() async {
        addEarlierLine()
        ConversationContextManager.shared.addTurn(question)
        let manager = manager()
        let hold = manager.continuationHold
        let started = Date()

        let superseded = await hold.hold(question, committedAt: started)
        let waited = Date().timeIntervalSince(started)

        XCTAssertFalse(superseded, "the conversation still holds the question as asked")
        XCTAssertGreaterThanOrEqual(waited, ContinuationHold.grace - 0.05)
        XCTAssertLessThan(waited, 2, "and nobody was talking, so it did not wait long")
        withExtendedLifetime(manager) {}
    }

    func testTheManagerSeesThatTheConversationNowHoldsALongerQuestion() async {
        let longer = ConversationTurn(
            id: question.id,
            speaker: .interviewer,
            text: "What's your name? And where are you from?",
            confidence: 0.9,
            transcriptSource: .systemAudio
        )
        addEarlierLine()
        ConversationContextManager.shared.addTurn(longer)
        let manager = manager()
        let hold = manager.continuationHold
        let started = Date()

        let superseded = await hold.hold(question, committedAt: started)

        XCTAssertTrue(superseded)
        XCTAssertLessThan(Date().timeIntervalSince(started), ContinuationHold.grace, "decided at once, without waiting")
        withExtendedLifetime(manager) {}
    }

    func testTheManagerSeesWordsArrivingOnTheSpeakersLane() async throws {
        ConversationContextManager.shared.addTurn(question)
        STTService.shared.speakerPartialTranscript = "and where are"
        let manager = manager()
        let waiting = Task { await manager.continuationHold.hold(question, committedAt: Date()) }

        try await Task.sleep(for: .seconds(ContinuationHold.wordsDeadline + 0.3))
        waiting.cancel()
        let superseded = await waiting.value

        // Had the manager not seen the words, the grace (0.6s) would have released it long ago.
        XCTAssertTrue(superseded, "still waiting past the grace, until cancelled")
    }
}
