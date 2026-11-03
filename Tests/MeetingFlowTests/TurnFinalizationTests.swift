import XCTest
@testable import MeetingFlow

@MainActor
final class TurnFinalizationTests: XCTestCase {
    @MainActor private final class Gate {
        var waiting: CheckedContinuation<Void, Never>?
        func wait() async { await withCheckedContinuation { waiting = $0 } }
        func open() { waiting?.resume(); waiting = nil }
    }

    // Starting final two before final one finishes would reorder attribution and
    // detach the still-visible head from the audio to which it belongs.
    func testHeadsStayVisibleAndFinalWorkRunsInCaptureOrder() async {
        let finals = TurnFinalization()
        let gate = Gate()
        var observed: [String] = []
        let first = finals.submit(id: 1, head: "first head", operation: { _ in
            observed.append("first started")
            await gate.wait()
            observed.append("first applied")
        }, completed: { observed.append("first retired") })
        let second = finals.submit(id: 2, head: "second head", operation: { _ in
            observed.append("second applied")
        }, completed: {})
        while gate.waiting == nil { await Task.yield() }
        XCTAssertEqual(finals.pendingCount, 2)
        XCTAssertEqual(finals.pendingHeads, ["first head", "second head"])
        XCTAssertEqual(observed, ["first started"])
        gate.open()
        await first.value
        await second.value
        XCTAssertEqual(observed, ["first started", "first applied", "first retired", "second applied"])
        XCTAssertEqual(finals.pendingCount, 0)
        XCTAssertTrue(finals.pendingHeads.isEmpty)
    }

    // A decoder can ignore cancellation. Its ticket must still fail after reset,
    // even when the next listening session reuses the same local generation.
    func testResetRejectsLateWorkWithoutBlockingOrRetiringTheNewFinal() async {
        let finals = TurnFinalization()
        let gate = Gate()
        var delivered: [String] = []
        let old = finals.submit(id: 1, head: "old", operation: { ticket in
            await gate.wait()
            if finals.isCurrent(ticket) { delivered.append("old") }
        }, completed: { delivered.append("old retired") })
        while gate.waiting == nil { await Task.yield() }
        finals.reset()
        let newGate = Gate()
        let new = finals.submit(id: 1, head: "new", operation: { ticket in
            if finals.isCurrent(ticket) { delivered.append("new") }
            await newGate.wait()
        }, completed: { delivered.append("new retired") })
        while newGate.waiting == nil { await Task.yield() }
        gate.open()
        await old.value
        XCTAssertEqual(finals.pendingCount, 1)
        XCTAssertEqual(finals.pendingHeads, ["new"])
        newGate.open()
        await new.value
        XCTAssertEqual(delivered, ["new", "new retired"])
        XCTAssertEqual(finals.pendingCount, 0)
    }

    func testCancelledQueuedWorkRetiresOnceAndDoesNotBlockTheFollowingFinal() async {
        let finals = TurnFinalization()
        var applied: [Int] = [], retired: [Int] = []
        let cancelled = finals.submit(id: 1, head: "cancelled", operation: { _ in applied.append(1) },
                                      completed: { retired.append(1) })
        cancelled.cancel()
        let next = finals.submit(id: 2, operation: { _ in applied.append(2) }, completed: { retired.append(2) })
        await cancelled.value
        await next.value
        XCTAssertEqual(applied, [2])
        XCTAssertEqual(retired, [1, 2])
        XCTAssertTrue(finals.pendingHeads.isEmpty)
    }

    func testOtherLaneContinuesWhileMicrophoneFinalWaits() async {
        let mic = TurnFinalization(), speaker = TurnFinalization(), gate = Gate()
        var heardSpeaker = false
        let held = mic.submit(id: 1, operation: { _ in await gate.wait() }, completed: {})
        while gate.waiting == nil { await Task.yield() }
        let other = speaker.submit(id: 1, operation: { _ in heardSpeaker = true }, completed: {})
        await other.value
        XCTAssertTrue(heardSpeaker)
        XCTAssertEqual(mic.pendingCount, 1)
        gate.open()
        await held.value
    }

    func testAttributionWaitStartsOnlyWhenReadyAndDoesNotDrainTheVisibleText() {
        let turn = TurnFinalization()
        turn.appendConfirmedText("I built the service.")
        let now = Date(timeIntervalSince1970: 100)
        var observed: [Double] = []
        let attribution: (TimeInterval) -> STTService.CandidateAttributionDeferralContext? = { elapsed in
            observed.append(elapsed)
            return .init(systemAudioEnabled: true, hasSpeakerOverride: false, micClearlyDominant: false,
                         systemSpeechActive: false, systemFinalPending: true, systemTranscribing: true,
                         recentSystemActivity: true, elapsed: elapsed)
        }
        let waiting = TurnCommitFacts(isSpeechActive: false, pendingFinalCount: 1, hasConfirmedText: true)
        let ready = TurnCommitFacts(isSpeechActive: false, pendingFinalCount: 0, hasConfirmedText: true)
        XCTAssertEqual(turn.requestCommit(waiting, now: now, attribution: attribution), .waitForSpeechToSettle)
        XCTAssertTrue(observed.isEmpty)
        XCTAssertEqual(turn.requestCommit(ready, now: now.addingTimeInterval(5), attribution: attribution), .holdForSpeakerWords)
        XCTAssertEqual(turn.confirmedText, "I built the service.")
        XCTAssertEqual(turn.requestCommit(ready, now: now.addingTimeInterval(15), attribution: attribution), .commit(asSpeaker: true))
        XCTAssertEqual(observed, [0, 10])
    }

    func testProviderEndWaitingForBatchCannotLandAfterItsLaneWasReset() async {
        let service = STTService.shared
        service.systemTurn.reset()
        service.cancelTurnCommitTimers()
        defer { service.systemTurn.reset(); service.cancelTurnCommitTimers() }
        let gate = Gate()
        let old = service.systemTurn.submit(id: -100, operation: { _ in await gate.wait() }, completed: {})
        while gate.waiting == nil { await Task.yield() }
        service.handleStreamingEvent(.turnEnded(text: "Old question from before reset?", confidence: 0.9), source: .systemAudio)
        service.systemTurn.reset()
        service.systemTurn.appendConfirmedText("New session words.")
        gate.open()
        await old.value
        // The production provider-end handler resumes in a separate main-actor task.
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(service.systemTurn.confirmedText, "New session words.")
    }
}
