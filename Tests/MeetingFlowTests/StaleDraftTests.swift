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
