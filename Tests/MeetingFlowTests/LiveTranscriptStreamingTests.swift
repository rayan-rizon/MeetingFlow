import XCTest
@testable import MeetingFlow

/// Regression cover for the live speaker transcript freezing mid-sentence:
/// a few words appeared, then the row stopped updating, and the rest of the
/// sentence only arrived as one block when the speaker stopped talking.
final class LiveTranscriptStreamingTests: XCTestCase {

    // MARK: - Stable draft presentation

    func testDraftWaitsForAgreementBeforeShowingWords() {
        var draft = TranscriptDraftStabilizer()

        XCTAssertEqual(draft.ingest("I screen the plan"), "")
        XCTAssertEqual(draft.ingest("I explain the plan"), "")
        XCTAssertEqual(draft.ingest("I explain the plan clearly"), "")
        XCTAssertEqual(draft.ingest("I explain the plan clearly today"), "I explain the")
        XCTAssertEqual(draft.ingest("I explain the plan clearly today"), "I explain the plan")
    }

    func testDraftIsAppendOnlyWhenRecognizerRevisesItsTail() {
        var draft = TranscriptDraftStabilizer()
        for _ in 0..<3 { _ = draft.ingest("We should review the release") }
        let stable = draft.text

        _ = draft.ingest("We should replace the release")
        _ = draft.ingest("We should rethink the release")

        XCTAssertEqual(stable, "We should review the")
        XCTAssertEqual(draft.text, stable, "Visible words must never be replaced by a later hypothesis")
    }

    func testDraftJoinsAForwardSlidingAudioWindowAcrossVerifiedOverlap() {
        var draft = TranscriptDraftStabilizer(agreementCount: 2, guardedTrailingWords: 0)
        _ = draft.ingest("one two three four")
        _ = draft.ingest("one two three four")
        XCTAssertEqual(draft.text, "one two three four")

        _ = draft.ingest("three four five six")
        _ = draft.ingest("three four five six")

        XCTAssertEqual(draft.text, "one two three four five six")
    }

    func testResetStartsAnIndependentDraft() {
        var draft = TranscriptDraftStabilizer(agreementCount: 2, guardedTrailingWords: 0)
        _ = draft.ingest("old turn")
        _ = draft.ingest("old turn")
        draft.reset()

        XCTAssertEqual(draft.text, "")
        XCTAssertEqual(draft.ingest("new turn"), "")
    }

    // MARK: - Per-source inference lanes

    /// The two capture pipelines run at the same time and both stream partials.
    /// They shared one supersede slot in the Whisper actor, so every microphone
    /// partial cancelled the speaker's in-flight partial (and the other way
    /// round) — the speaker's live text stopped advancing for the rest of the
    /// turn. Sources must map to distinct lanes.
    func testMicrophoneAndSystemAudioUseSeparateInferenceLanes() {
        XCTAssertEqual(STTService.whisperLane(for: .microphone), .microphone)
        XCTAssertEqual(STTService.whisperLane(for: .systemAudio), .systemAudio)
        XCTAssertNotEqual(
            STTService.whisperLane(for: .microphone),
            STTService.whisperLane(for: .systemAudio)
        )
    }

    // MARK: - Streaming partial window

    @MainActor
    private func makePipeline(speechSeconds: Double) -> STTPipelineState {
        let pipeline = STTPipelineState()
        pipeline.speechFrames = [Float](
            repeating: 0.02,
            count: Int(speechSeconds * AppConfig.audioSampleRate)
        )
        return pipeline
    }

    @MainActor
    func testShortSegmentTranscribesTheWholeSegment() {
        let pipeline = makePipeline(speechSeconds: 3)
        let maxSamples = Int(AppConfig.maxPartialAudioSeconds * AppConfig.audioSampleRate)

        let window = pipeline.partialWindowSamples(maxSamples: maxSamples)

        XCTAssertEqual(window.count, pipeline.speechFrames.count)
    }

    @MainActor
    func testPartialWindowIsBoundedSoLateUpdatesAreNotSlowerThanEarlyOnes() {
        let maxSamples = Int(AppConfig.maxPartialAudioSeconds * AppConfig.audioSampleRate)
        let pipeline = makePipeline(speechSeconds: AppConfig.maxPartialAudioSeconds * 3)

        let window = pipeline.partialWindowSamples(maxSamples: maxSamples)

        XCTAssertLessThanOrEqual(
            window.count,
            maxSamples,
            "A partial must never re-transcribe an unbounded buffer"
        )
    }

    @MainActor
    func testTheWindowIsAlwaysOneCoherentSpanOfAudio() {
        let maxSamples = Int(AppConfig.maxPartialAudioSeconds * AppConfig.audioSampleRate)
        let pipeline = makePipeline(speechSeconds: AppConfig.maxPartialAudioSeconds + 4)

        // An earlier version froze the text of an outgrown window and started a
        // fresh one so the live row could keep its opening words. The recognizer
        // has no idea where the previous window's text ended, so the seam landed
        // mid-word and spliced fragments together ("'d e   plan for ."). The
        // window is a plain suffix now: always a real, contiguous span.
        let window = pipeline.partialWindowSamples(maxSamples: maxSamples)
        let expected = Array(pipeline.speechFrames.suffix(maxSamples))

        XCTAssertEqual(window.count, expected.count)
        XCTAssertEqual(window.last, pipeline.speechFrames.last, "The window must end at the newest audio")
    }

    @MainActor
    func testRepeatedWindowsAreStableForTheSameBuffer() {
        let maxSamples = Int(AppConfig.maxPartialAudioSeconds * AppConfig.audioSampleRate)
        let pipeline = makePipeline(speechSeconds: AppConfig.maxPartialAudioSeconds * 2)

        let first = pipeline.partialWindowSamples(maxSamples: maxSamples)
        let second = pipeline.partialWindowSamples(maxSamples: maxSamples)

        XCTAssertEqual(first.count, second.count, "Asking twice must not advance any hidden anchor")
    }

    @MainActor
    func testStartingANewSegmentClearsTheLastPartial() {
        let pipeline = STTPipelineState()
        pipeline.lastPartialText = "trailing words"

        pipeline.beginSegment()

        XCTAssertTrue(pipeline.lastPartialText.isEmpty)
    }

    @MainActor
    func testInFlightPartialQueuesANewerPassInsteadOfBeingCancelled() {
        let pipeline = STTPipelineState()
        let inFlight = Task<Void, Never> {
            try? await Task.sleep(for: .seconds(10))
        }
        pipeline.partialProcessingTask = inFlight

        XCTAssertTrue(pipeline.queueStreamingPartialRefreshIfInFlight())
        XCTAssertTrue(pipeline.partialRefreshQueued)
        XCTAssertFalse(inFlight.isCancelled)

        inFlight.cancel()
    }

    func testNovaOnlineCaptionPolicyIsBoundedPerSpeechSegment() {
        let policy = STTService.streamingPartialPolicy(for: .nova3)

        XCTAssertEqual(policy.minimumAudioSeconds, AppConfig.onlineNovaPartialMinimumAudioSeconds)
        XCTAssertEqual(policy.intervalSeconds, AppConfig.onlineNovaPartialIntervalSeconds)
        XCTAssertEqual(policy.windowSeconds, AppConfig.onlineNovaPartialWindowSeconds)
        XCTAssertEqual(
            policy.maximumRequestsPerSegment,
            AppConfig.onlineNovaMaximumPartialRequestsPerSegment
        )
    }

    @MainActor
    func testTrimmingOldAudioKeepsTheBufferBounded() {
        let pipeline = makePipeline(speechSeconds: 30)
        let keep = Int(20 * AppConfig.audioSampleRate)

        pipeline.trimSpeechFrames(maxSamples: keep)

        XCTAssertEqual(pipeline.speechFrames.count, keep)
        XCTAssertLessThanOrEqual(pipeline.lastTranscribedFrameCount, pipeline.speechFrames.count)
    }

    // MARK: - Row ordering

    private func turn(_ text: String, speaker: SpeakerLabel, at seconds: TimeInterval) -> ConversationTurn {
        ConversationTurn(
            speaker: speaker,
            text: text,
            timestamp: Date(timeIntervalSince1970: seconds),
            confidence: 0.9
        )
    }

    /// A live row's `startedAt` is re-stamped whenever its lane re-opens, so
    /// sorting live rows in among committed ones made rows swap places
    /// mid-sentence. A line still being spoken belongs at the bottom.
    func testLiveRowsAlwaysSitBelowCommittedRows() {
        let committed: [TranscriptTimelineItem] = [
            .committed(turn("later question", speaker: .interviewer, at: 500))
        ]
        let live: [TranscriptTimelineItem] = [
            // Started well before the committed turn — it still goes last.
            .liveCandidate(startedAt: Date(timeIntervalSince1970: 100))
        ]

        let ordered = TranscriptTimelineItem.ordered(committed: committed, live: live)

        XCTAssertEqual(ordered.map(\.id).last, "live-candidate")
        XCTAssertEqual(ordered.count, 2)
    }

    func testCommittedRowsKeepSpeechTimeOrder() {
        let a = turn("first", speaker: .candidate, at: 100)
        let b = turn("second", speaker: .interviewer, at: 200)

        let ordered = TranscriptTimelineItem.ordered(
            committed: [.committed(b), .committed(a)],
            live: []
        )

        XCTAssertEqual(ordered.map(\.id), ["committed-\(a.id)", "committed-\(b.id)"])
    }

    func testARestampedLiveRowDoesNotMoveAboveCommittedRows() {
        let committed: [TranscriptTimelineItem] = [
            .committed(turn("a finalised line", speaker: .interviewer, at: 300))
        ]

        // The same lane, re-opened with a much later start time.
        let early = TranscriptTimelineItem.ordered(
            committed: committed,
            live: [.liveCandidate(startedAt: Date(timeIntervalSince1970: 50))]
        )
        let late = TranscriptTimelineItem.ordered(
            committed: committed,
            live: [.liveCandidate(startedAt: Date(timeIntervalSince1970: 900))]
        )

        XCTAssertEqual(early.map(\.id), late.map(\.id), "Re-stamping a live turn must not reorder the list")
    }

    func testBothLiveLanesKeepAStableRelativeOrder() {
        let speakerFirst = TranscriptTimelineItem.ordered(
            committed: [],
            live: [
                .liveInterviewer(startedAt: Date(timeIntervalSince1970: 100)),
                .liveCandidate(startedAt: Date(timeIntervalSince1970: 200))
            ]
        )
        // Same two lanes, supplied in the other order.
        let candidateFirst = TranscriptTimelineItem.ordered(
            committed: [],
            live: [
                .liveCandidate(startedAt: Date(timeIntervalSince1970: 200)),
                .liveInterviewer(startedAt: Date(timeIntervalSince1970: 100))
            ]
        )

        XCTAssertEqual(speakerFirst.map(\.id), candidateFirst.map(\.id))
    }

    func testACommittedItemPassedAsLiveIsIgnored() {
        // Guards the filter that keeps the two groups from double-counting.
        let committedTurn = turn("hello", speaker: .interviewer, at: 100)

        let ordered = TranscriptTimelineItem.ordered(
            committed: [.committed(committedTurn)],
            live: [.committed(committedTurn)]
        )

        XCTAssertEqual(ordered.count, 1)
    }

    // MARK: - Follow-the-conversation scrolling

    @MainActor
    private func makeTracker(viewportHeight: CGFloat = 400) -> TranscriptScrollTracker {
        let tracker = TranscriptScrollTracker()
        tracker.updateViewport(height: viewportHeight)
        // Programmatic-scroll suppression is time based; start from a clean slate.
        return tracker
    }

    @MainActor
    func testFollowsLiveWhenParkedAtTheBottom() {
        let tracker = makeTracker()

        // 1000pt of content in a 400pt viewport, scrolled fully down.
        tracker.updateContent(height: 1_000, top: -600)

        XCTAssertEqual(tracker.distanceFromBottom, 0)
        XCTAssertTrue(tracker.isFollowingLive)
    }

    @MainActor
    func testScrollingUpToReadBackStopsTheAutoScroll() {
        let tracker = makeTracker()

        tracker.updateContent(height: 1_000, top: -100)

        XCTAssertTrue(tracker.distanceFromBottom > TranscriptScrollTracker.followThreshold)
        XCTAssertFalse(tracker.isFollowingLive, "Live text must not yank the page while reading history")
    }

    @MainActor
    func testManualVerticalScrollStopsLiveAutoFollowImmediately() {
        let tracker = makeTracker()
        tracker.updateContent(height: 1_000, top: -600)
        XCTAssertTrue(tracker.isFollowingLive)

        tracker.pauseFollowingForManualScroll()

        XCTAssertFalse(tracker.isFollowingLive)
    }

    @MainActor
    func testASmallGapStillCountsAsFollowing() {
        let tracker = makeTracker()

        // A partial that just grew by a line leaves a small gap — that is not a
        // deliberate scroll away, and treating it as one would strand the user
        // one line above the newest words.
        tracker.updateContent(height: 1_000, top: -560)

        XCTAssertTrue(tracker.isFollowingLive)
    }

    @MainActor
    func testScrollingBackToTheBottomResumesFollowing() {
        let tracker = makeTracker()

        tracker.updateContent(height: 1_000, top: -100)
        XCTAssertFalse(tracker.isFollowingLive)

        tracker.updateContent(height: 1_000, top: -600)
        XCTAssertTrue(tracker.isFollowingLive)
    }

    @MainActor
    func testProgrammaticScrollsDoNotUnpinTheView() {
        let tracker = makeTracker()
        tracker.beginProgrammaticScroll(settleSeconds: 5)

        // Mid-animation geometry can look exactly like a scroll away.
        tracker.updateContent(height: 1_000, top: -100)

        XCTAssertTrue(tracker.isFollowingLive)
    }

    @MainActor
    func testContentShorterThanTheViewportAlwaysFollows() {
        let tracker = makeTracker(viewportHeight: 400)

        tracker.updateContent(height: 120, top: 0)

        XCTAssertEqual(tracker.distanceFromBottom, 0)
        XCTAssertTrue(tracker.isFollowingLive)
    }

    @MainActor
    func testSearchModeFreezesTheFollowDecision() {
        let tracker = makeTracker()
        tracker.isEnabled = false

        tracker.updateContent(height: 1_000, top: -100)

        XCTAssertTrue(tracker.isFollowingLive, "Search results are read stationary, not tracked")
    }

    @MainActor
    func testLeavingSearchReturnsToTheLiveTail() {
        let tracker = makeTracker()
        tracker.updateContent(height: 1_000, top: -100)
        XCTAssertFalse(tracker.isFollowingLive)

        tracker.isEnabled = false
        tracker.isEnabled = true

        XCTAssertTrue(tracker.isFollowingLive)
    }

}
