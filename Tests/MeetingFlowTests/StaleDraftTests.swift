import XCTest
@testable import MeetingFlow

/// Fan noise left a one-word live line ("Weekend?") under LISTENING that never
/// committed: the provider heard noise, showed a hypothesis, and never ended
/// the turn.
final class StaleDraftTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 50_000)

    func testADraftThatStopsChangingGoesStale() {
        var watchdog = StreamedDraftWatchdog()
        watchdog.hear("Weekend?", at: t0)
        XCTAssertNil(watchdog.staleDraft(at: t0.addingTimeInterval(StreamedDraftWatchdog.staleAfter - 0.1)))
        XCTAssertEqual(watchdog.staleDraft(at: t0.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.1)), "Weekend?")
    }

    func testADraftThatKeepsGrowingIsNeverStale() {
        var watchdog = StreamedDraftWatchdog()
        watchdog.hear("Can you", at: t0)
        watchdog.hear("Can you hear", at: t0.addingTimeInterval(3))
        XCTAssertNil(watchdog.staleDraft(at: t0.addingTimeInterval(3 + StreamedDraftWatchdog.staleAfter - 0.1)))
    }

    func testRepeatingTheSameDraftDoesNotRestartTheClock() {
        var watchdog = StreamedDraftWatchdog()
        watchdog.hear("Weekend?", at: t0)
        watchdog.hear("Weekend?", at: t0.addingTimeInterval(3))
        XCTAssertEqual(watchdog.staleDraft(at: t0.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.1)), "Weekend?")
    }

    func testAClearedOrEmptyDraftHasNothingToCommit() {
        var watchdog = StreamedDraftWatchdog()
        watchdog.hear("Weekend?", at: t0)
        watchdog.clear()
        XCTAssertNil(watchdog.staleDraft(at: t0.addingTimeInterval(60)))
        watchdog.hear("   ", at: t0)
        XCTAssertNil(watchdog.staleDraft(at: t0.addingTimeInterval(60)))
    }

    // MARK: On the service

    private final class Committed: @unchecked Sendable {
        private let lock = NSLock()
        private var turns: [ConversationTurn] = []
        func add(_ turn: ConversationTurn) { lock.lock(); turns.append(turn); lock.unlock() }
        var all: [ConversationTurn] { lock.lock(); defer { lock.unlock() }; return turns }
    }

    @MainActor
    private func withMicLane(_ body: (STTService, Committed) async throws -> Void) async rethrows {
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        service.cancelTurnCommitTimers()
        service.micTurn.reset()
        service.attribution.reset()
        service.partialTranscript = ""
        service.isSystemAudioServiceRunning = false
        service.lastStreamedCommitAt.removeAll()
        service.lastStreamedWordsEndAt.removeAll()
        let committed = Committed()
        let subscription = EventBus.shared.subscribe(
            on: .main,
            filter: { if case .transcriptionFinal = $0 { return true } else { return false } }
        ) { event in
            if case .transcriptionFinal(let turn) = event { committed.add(turn) }
        }
        defer {
            subscription.cancel()
            service.cancelTurnCommitTimers()
            service.micTurn.reset()
            service.partialTranscript = ""
            service.draftWatchdogs.removeAll()
            service.forcedStreamEnds.removeAll()
            service.staleDraftTask?.cancel()
            service.streamClocks.removeAll()
            service.streamedFinalLedgers.removeAll()
            service.isSystemAudioServiceRunning = wasRunning
        }
        try await body(service, committed)
    }

    @MainActor
    func testAMicDraftTheProviderNeverEndsIsCommittedOnceItGoesStale() async throws {
        try await withMicLane { service, committed in
            let start = Date()
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: start)
            service.handleStreamingEvent(.draft("Weekend?"), source: .microphone, now: start)

            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(1))
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertTrue(committed.all.isEmpty, "still fresh")

            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.5))
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(committed.all.map(\.text), ["Weekend?"])
            XCTAssertEqual(service.partialTranscript, "", "the live row is retired")
        }
    }

    @MainActor
    func testTheProvidersLateEndOfTheSameTurnIsNotCommittedTwice() async throws {
        try await withMicLane { service, committed in
            let start = Date()
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: start)
            service.handleStreamingEvent(.draft("Weekend?"), source: .microphone, now: start)
            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.5))
            try await Task.sleep(for: .milliseconds(150))

            service.handleStreamingEvent(.turnEnded(text: "Weekend?", confidence: 0.9), source: .microphone, now: Date())
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(committed.all.map(\.text), ["Weekend?"])
        }
    }

    // MARK: Two identical short replies (live replay 2026-11-13: Flux sent the
    // first "No." as drafts for 6s and never ended it; each identical draft
    // restarted the stale check, so it never fired and the reply was lost)

    @MainActor
    func testAnIdenticalRepeatedDraftDoesNotPostponeTheStaleCommit() async throws {
        try await withMicLane { service, committed in
            service.handleStreamingEvent(.turnStarted, source: .microphone)
            service.handleStreamingEvent(.draft("no"), source: .microphone)
            try await Task.sleep(for: .seconds(2.5))
            service.handleStreamingEvent(.draft("no"), source: .microphone)
            try await Task.sleep(for: .seconds(StreamedDraftWatchdog.staleAfter - 2.5 + 0.9))
            XCTAssertEqual(committed.all.map(\.text), ["no"], "due 4s after the text last changed")
        }
    }

    @MainActor
    func testASecondIdenticalReplyAfterAForcedDraftStillCommits() async throws {
        try await withMicLane { service, committed in
            let start = Date()
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: start)
            service.handleStreamingEvent(.draft("no", audioWindow: 30.5...30.8), source: .microphone, now: start)
            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.5))
            try await Task.sleep(for: .milliseconds(150))

            // No StartOfTurn in between: the provider kept one turn open across both.
            service.handleStreamingEvent(.turnEnded(text: "no", confidence: 0.9, audioWindow: 36.0...36.32),
                                         source: .microphone, now: Date())
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(committed.all.map(\.text), ["no", "no"], "later words are a new reply")
        }
    }

    @MainActor
    func testAFinalCoveringTheForcedDraftsAudioCommitsOnce() async throws {
        try await withMicLane { service, committed in
            let start = Date()
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: start)
            service.handleStreamingEvent(.draft("no", audioWindow: 30.5...30.8), source: .microphone, now: start)
            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.5))
            try await Task.sleep(for: .milliseconds(150))

            service.handleStreamingEvent(.turnEnded(text: "no", confidence: 0.9, audioWindow: 30.5...30.9),
                                         source: .microphone, now: Date())
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(committed.all.map(\.text), ["no"])
        }
    }

    /// Relayed providers send drafts without word times. The lane's clock then
    /// places the final: words that began after the draft was heard are new.
    @MainActor
    func testWithoutDraftWordTimesTheLaneClockSeparatesALaterReply() async throws {
        try await withMicLane { service, committed in
            let start = Date()
            var clock = StreamClock()
            for _ in 0..<StreamClock.settledAfter { clock.observe(arrivedAt: start, streamEnd: 30.0) }
            service.streamClocks[.microphone] = clock
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: start)
            service.handleStreamingEvent(.draft("no"), source: .microphone, now: start)
            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.5))
            try await Task.sleep(for: .milliseconds(150))

            // Same audio: words began before the draft showed them.
            service.handleStreamingEvent(.turnEnded(text: "no", confidence: 0.9, audioWindow: 29.7...30.0),
                                         source: .microphone, now: Date())
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(committed.all.map(\.text), ["no"])

            service.handleStreamingEvent(.turnStarted, source: .microphone, now: Date())
            service.handleStreamingEvent(.draft("no"), source: .microphone, now: start.addingTimeInterval(1))
            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 1.5))
            try await Task.sleep(for: .milliseconds(150))
            // Words 6s later on the stream than anything the draft could have shown.
            service.handleStreamingEvent(.turnEnded(text: "no", confidence: 0.9, audioWindow: 37.0...37.3),
                                         source: .microphone, now: Date())
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(committed.all.map(\.text), ["no", "no", "no"])
        }
    }

    /// Flux opened the first "No." with drafts and no StartOfTurn (live replay
    /// 2026-11-13). The turn had no onset, so its stale commit was stamped when
    /// committed and filed after the speaker's next question.
    @MainActor
    func testADraftWithoutStartOfTurnIsStampedWhereItsSoundBegan() async throws {
        try await withMicLane { service, committed in
            let start = Date()
            let spoke = start.addingTimeInterval(-1)
            service.attribution.hearVoiceDecision(on: .microphone, isSpeech: true, at: spoke)
            service.handleStreamingEvent(.draft("no", audioWindow: 30.5...30.8), source: .microphone, now: start)
            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(StreamedDraftWatchdog.staleAfter + 0.5))
            try await Task.sleep(for: .milliseconds(150))
            let turn = try XCTUnwrap(committed.all.first)
            XCTAssertEqual(turn.text, "no")
            XCTAssertEqual(turn.timestamp.timeIntervalSince(spoke), 0, accuracy: 0.3, "where it was said, not when committed")
        }
    }

    @MainActor
    func testAnEndedTurnLeavesNothingForTheWatchdog() async throws {
        try await withMicLane { service, committed in
            let start = Date()
            service.handleStreamingEvent(.turnStarted, source: .microphone, now: start)
            service.handleStreamingEvent(.draft("Hello there"), source: .microphone, now: start)
            service.handleStreamingEvent(.turnEnded(text: "Hello there.", confidence: 0.9), source: .microphone, now: start.addingTimeInterval(1))
            try await Task.sleep(for: .milliseconds(150))
            let before = committed.all.count

            service.commitStaleMicDraftIfNeeded(now: start.addingTimeInterval(30))
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(committed.all.count, before)
        }
    }
}
