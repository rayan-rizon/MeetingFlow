import Foundation
import MeetingFlowCore

/// The wait before a committed question is answered, in case the speaker is
/// still finishing it.
///
/// The speaker's live lane ends a turn at a question mark after a 0.6s pause, so
/// "What's your name? And where are you from?" commits as two turns. Answering
/// the first at once paid for an answer that the second replaced a second later.
/// If they are already talking again, wait for the rest: the continuation joins
/// this turn and is answered once.
///
/// A question asked on its own waits only `grace` for the next sentence to
/// start. What the speaker's lane is doing, what the conversation holds for the
/// turn, the clock and the pause between looks are all handed in, so the wait
/// can be run in fake time.
@MainActor
final class ContinuationHold {
    enum Decision: Equatable { case wait, answer }

    /// What the speaker's lane has done since the question committed.
    struct Activity {
        let newWords: Bool
        let sound: Bool
        let soundingNow: Bool
        /// Seconds since the speaker's lane last made a sound.
        var quietFor: TimeInterval = .infinity

        var isTalking: Bool { newWords || sound }

        static let quiet = Activity(newWords: false, sound: false, soundingNow: false)
    }

    struct Environment {
        /// The speaker's lane since `committedAt`.
        var speakerActivity: @MainActor (_ committedAt: Date) -> Activity
        /// The text the conversation holds for a turn now; `nil` when it is gone.
        var storedText: @MainActor (_ turnID: UUID) -> String?
        var now: @MainActor () -> Date = { Date() }
        /// The pause between two looks at the speaker.
        var pause: @MainActor () async -> Void = { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// How long a question on its own waits for the next sentence to start.
    nonisolated static let grace: TimeInterval = 0.6
    /// Sound that stopped without words by then is not speech (a cough).
    nonisolated static let wordsDeadline: TimeInterval = 1.2
    /// Sound still going: Soniox returned the next sentence's first words
    /// 1.5s after the commit, and the half question was answered meanwhile.
    nonisolated static let soundDeadline: TimeInterval = 2.5
    /// A long monologue does not hold the answer forever.
    nonisolated static let limit: TimeInterval = 4
    /// A question left mid-sentence ("Tell me about your experience with")
    /// waits for this much quiet before it is answered as it stands. The
    /// engines end a turn at 0.5–1.8s of silence, so a thinking pause used to
    /// get the fragment answered. Finished questions never wait for it.
    /// Quiet runs from the last loud chunk, which a fading last word reaches
    /// early and a soft next word leaves late: at 2.5s a 2.2s pause released
    /// the fragment 0.1s before the speaker went on (live Flux replay,
    /// 2026-11-02). It matches the 3s the turn join allows.
    nonisolated static let unfinishedPause: TimeInterval = 3.0
    /// While the rest of an unfinished question is still arriving, it is waited
    /// for this long at most: it joins this turn when it commits.
    nonisolated static let unfinishedLimit: TimeInterval = 10

    private let environment: Environment
    /// A committed question whose answer is waiting for the speaker to finish.
    private var heldTurnID: UUID?

    init(environment: Environment) {
        self.environment = environment
    }

    func isHolding(_ turn: ConversationTurn) -> Bool { heldTurnID == turn.id }

    /// Stop holding `turn`; another turn's hold is not touched.
    func release(_ turn: ConversationTurn) {
        if heldTurnID == turn.id { heldTurnID = nil }
    }

    /// Wait while the speaker may still be finishing `turn`. Returns true when the
    /// turn was continued (its answer now belongs to the longer turn) or the
    /// generation was superseded; false when it should be answered now.
    func hold(_ turn: ConversationTurn, committedAt: Date) async -> Bool {
        heldTurnID = turn.id
        var loggedHold = false
        while !Task.isCancelled {
            switch step(for: turn, committedAt: committedAt, loggedHold: &loggedHold) {
            case .answerWhole: return true
            case .release:
                release(turn)
                return false
            case .keepWaiting: await environment.pause()
            }
        }
        return true
    }

    private enum Step { case answerWhole, release, keepWaiting }

    private func step(for turn: ConversationTurn, committedAt: Date, loggedHold: inout Bool) -> Step {
        // Left set: the continuation's own call reads it to answer at once.
        if wasContinued(turn) {
            AppLogger.ai.info("Answer held: the question continued and is answered whole")
            return .answerWhole
        }
        let activity = environment.speakerActivity(committedAt)
        if activity.isTalking, !loggedHold {
            loggedHold = true
            AppLogger.ai.info("Answer held: the speaker is still talking")
        }
        let decision = Self.decision(
            newWords: activity.newWords, soundSinceCommit: activity.sound, soundingNow: activity.soundingNow,
            elapsed: environment.now().timeIntervalSince(committedAt),
            unfinished: MeetingFlowCore.turnTextIsUnfinished(text: turn.text), quietFor: activity.quietFor)
        return decision == .answer ? .release : .keepWaiting
    }

    /// The conversation now holds a longer text for this turn than the one being held.
    private func wasContinued(_ turn: ConversationTurn) -> Bool {
        environment.storedText(turn.id) != turn.text
    }

    nonisolated static func decision(
        newWords: Bool,
        soundSinceCommit: Bool,
        soundingNow: Bool = false,
        elapsed: TimeInterval,
        unfinished: Bool = false,
        quietFor: TimeInterval = .infinity
    ) -> Decision {
        if unfinished {
            if elapsed >= unfinishedLimit { return .answer }
            if newWords { return .wait }
            // Sound that never turns into words (a noisy line) still releases
            // the answer at `limit`.
            return elapsed < limit && quietFor < unfinishedPause ? .wait : .answer
        }
        if elapsed >= limit { return .answer }
        // Words on the lane: the next sentence is coming. It joins this turn,
        // or commits as one of its own (and the words clear).
        if newWords { return .wait }
        if soundingNow, elapsed < soundDeadline { return .wait }
        if soundSinceCommit { return elapsed < wordsDeadline ? .wait : .answer }
        return elapsed < grace ? .wait : .answer
    }
}
