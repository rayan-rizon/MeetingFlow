import XCTest
@testable import MeetingFlow

/// Regression cover for the live speaker transcript freezing mid-sentence:
/// a few words appeared, then the row stopped updating, and the rest of the
/// sentence only arrived as one block when the speaker stopped talking.
final class LiveTranscriptStreamingTests: XCTestCase {

    @MainActor
    func testProviderStreamingHypothesesRenderWithoutThreeAgreementGate() {
        let presence = LiveTranscriptPresence()
        let startedAt = Date()

        presence.update(
            .speaker,
            hasActivity: true,
            text: "Tell me how you would",
            turnStartedAt: startedAt,
            usesStreamingHypothesis: true
        )
        XCTAssertEqual(presence.speaker.text, "Tell me how you would")

        presence.update(
            .speaker,
            hasActivity: true,
            text: "Tell me how you would design a reliable service",
            turnStartedAt: startedAt,
            usesStreamingHypothesis: true
        )
        XCTAssertEqual(presence.speaker.text, "Tell me how you would design a reliable service")
    }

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

    @MainActor
    func testLocalSpeakerDraftKeepsAdvancingWhenEveryAudioWindowMovesForward() {
        let presence = LiveTranscriptPresence()
        let startedAt = Date()
        let opening = "You have a job interview coming up soon and you don't have much time to prepare for it"
        for _ in 0..<3 {
            presence.update(.speaker, hasActivity: true, text: opening, turnStartedAt: startedAt)
        }
        let firstCaption = presence.speaker.text
        XCTAssertFalse(firstCaption.isEmpty)

        // Whisper's bounded window loses opening words on every pass once
        // speech exceeds eight seconds. These are consecutive overlapping
        // hypotheses, not repeated windows with identical first words.
        for hypothesis in [
            "coming up soon and you don't have much time to prepare for it make sure you stay tuned",
            "up soon and you don't have much time to prepare for it make sure you stay tuned because",
            "soon and you don't have much time to prepare for it make sure you stay tuned because I'm going",
        ] {
            presence.update(.speaker, hasActivity: true, text: hypothesis, turnStartedAt: startedAt)
        }

        XCTAssertTrue(presence.speaker.text.hasPrefix(firstCaption))
        XCTAssertTrue(presence.speaker.text.contains("make sure you stay"),
                      "Newly agreed words must appear before speech ends")
        XCTAssertEqual(presence.speaker.startedAt, startedAt)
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

    /// The cloud cadence is the fallback for languages with no on-device
    /// recognizer. It stays bounded because every pass is a billed request.
    func testNovaCloudFallbackCaptionPolicyIsBoundedPerSpeechSegment() {
        let policy = STTService.streamingPartialPolicy(for: .nova3)

        XCTAssertEqual(policy.minimumAudioSeconds, AppConfig.onlineNovaPartialMinimumAudioSeconds)
        XCTAssertEqual(policy.intervalSeconds, AppConfig.onlineNovaPartialIntervalSeconds)
        XCTAssertEqual(policy.windowSeconds, AppConfig.onlineNovaPartialWindowSeconds)
        XCTAssertEqual(
            policy.maximumRequestsPerSegment,
            AppConfig.onlineNovaMaximumPartialRequestsPerSegment
        )
    }

    /// The bug behind "Nova shows nothing until I stop talking".
    ///
    /// `TranscriptDraftStabilizer` reveals words only once several hypotheses
    /// agree, and Nova's cloud budget allowed two per speech segment — one short
    /// of the threshold. Every hypothesis was therefore discarded and the live row
    /// stayed empty for the whole turn, however long someone spoke.
    func testTwoHypothesesPerSegmentRevealNoLiveWordsAtAll() {
        var draft = TranscriptDraftStabilizer()

        XCTAssertEqual(draft.ingest("tell me about the migration"), "")
        XCTAssertEqual(draft.ingest("tell me about the migration plan"), "")
        XCTAssertTrue(draft.text.isEmpty)
    }

    /// So the lane that drafts Nova's live captions must not carry a per-segment
    /// budget at all — it is on-device and free, and it has to out-produce the
    /// stabilizer's agreement threshold to put words on screen.
    func testNovaLiveDraftLaneHasNoPerSegmentBudget() {
        let draftEngine = STTService.executionEngine(
            selectedEngine: .nova3,
            isFinal: false,
            isLocalDraftLaneAvailable: true
        )
        let policy = STTService.streamingPartialPolicy(for: draftEngine)

        XCTAssertNil(policy.maximumRequestsPerSegment)
        XCTAssertEqual(policy.intervalSeconds, AppConfig.streamingInterval)
    }

    /// `intervalSeconds` is the spacing *between* passes. Charging it to the very
    /// first pass too meant the opening caption waited for the longer of the two
    /// gates — 2.4s of speech under Nova, when 1.0s was already transcribable.
    @MainActor
    func testFirstPassOfASegmentWaitsOnlyForTheMinimumAudio() {
        let pipeline = makePipeline(speechSeconds: 1.2)

        XCTAssertTrue(pipeline.hasEnoughNewAudioForStreamingPartial(
            minTotalSeconds: 1.0,
            minNewSeconds: 2.4,
            sampleRate: AppConfig.audioSampleRate
        ))

        XCTAssertFalse(
            pipeline.hasEnoughNewAudioForStreamingPartial(
                minTotalSeconds: 2.0,
                minNewSeconds: 2.4,
                sampleRate: AppConfig.audioSampleRate
            ),
            "The minimum-audio gate still applies to the first pass"
        )
    }

    /// Later passes keep the spacing, so a fast local lane cannot spin.
    @MainActor
    func testLaterPassesStillWaitForTheIntervalOfNewAudio() {
        let pipeline = makePipeline(speechSeconds: 4)
        pipeline.lastTranscribedFrameCount = Int(3.5 * AppConfig.audioSampleRate)

        XCTAssertFalse(pipeline.hasEnoughNewAudioForStreamingPartial(
            minTotalSeconds: 1.0,
            minNewSeconds: 2.4,
            sampleRate: AppConfig.audioSampleRate
        ))

        pipeline.lastTranscribedFrameCount = Int(1.0 * AppConfig.audioSampleRate)

        XCTAssertTrue(pipeline.hasEnoughNewAudioForStreamingPartial(
            minTotalSeconds: 1.0,
            minNewSeconds: 2.4,
            sampleRate: AppConfig.audioSampleRate
        ))
    }

    @MainActor
    func testTrimmingOldAudioKeepsTheBufferBounded() {
        let pipeline = makePipeline(speechSeconds: 30)
        let keep = Int(20 * AppConfig.audioSampleRate)

        pipeline.trimSpeechFrames(maxSamples: keep)

        XCTAssertEqual(pipeline.speechFrames.count, keep)
        XCTAssertLessThanOrEqual(pipeline.lastTranscribedFrameCount, pipeline.speechFrames.count)
    }

    @MainActor
    func testPartialCadenceCountsNewAudioAfterTheBufferReachesItsLimit() {
        let pipeline = makePipeline(speechSeconds: 30)
        let limit = pipeline.speechFrames.count
        pipeline.lastTranscribedFrameCount = limit
        // Sub-cadence arrivals must accumulate even while old samples leave.
        for _ in 0..<4 {
            pipeline.speechFrames.append(contentsOf: [Float](repeating: 0.02, count: 1_600))
            pipeline.trimSpeechFrames(maxSamples: limit)
        }
        XCTAssertTrue(pipeline.hasEnoughNewAudioForStreamingPartial(
            minTotalSeconds: AppConfig.minPartialAudioSeconds,
            minNewSeconds: AppConfig.streamingInterval,
            sampleRate: AppConfig.audioSampleRate
        ), "A full buffer must keep scheduling live captions during continuing speech")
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

    // The distance-based follow tracker used to live here. It stopped
    // auto-scrolling once the content sat more than 120pt from the bottom, on the
    // theory that the user was reading back, and offered a "Jump to latest"
    // button to return.
    //
    // In a live meeting that read as a bug: a growing live row crosses 120pt on
    // its own, so the transcript quietly stopped following and the newest line —
    // the only one that matters mid-conversation — ended up below the fold behind
    // a button the user had to notice and press. The tracker, its per-frame
    // geometry plumbing and the button are gone; the panel now always follows the
    // tail while a meeting is live, and only the search and pinned views opt out
    // (they are read stationary, and gate on `autoScrollEnabled`).
    //
    // The trade-off is deliberate: scrolling up mid-meeting will be overridden by
    // the next incoming line. Reading back is what search and pinning are for.

    @MainActor
    func testContinuationCommitRetiresTheLiveRow() {
        let presence = LiveTranscriptPresence()
        let startedAt = Date()
        presence.update(.speaker, hasActivity: true, text: "And where are you from",
                        turnStartedAt: startedAt, usesStreamingHypothesis: true)
        // The fragment was merged into the turn before it.
        let merged = "What's your name? And where are you from?"
        XCTAssertTrue(presence.isShowing(.speaker, committedText: merged, committedAt: startedAt.addingTimeInterval(-1)))
        presence.commit(.speaker, committedText: merged)
        XCTAssertFalse(presence.speaker.isVisible)
    }

    @MainActor
    func testUnrelatedCommitKeepsTheLiveRow() {
        let presence = LiveTranscriptPresence()
        let startedAt = Date()
        presence.update(.speaker, hasActivity: true, text: "Tell me about your last project",
                        turnStartedAt: startedAt, usesStreamingHypothesis: true)
        presence.commit(.speaker, committedText: "What's your name? And where are you from?")
        XCTAssertTrue(presence.speaker.isVisible)
    }

    @MainActor
    func testRewrittenFinalStillRetiresTheLiveRowItStartedWith() {
        let presence = LiveTranscriptPresence()
        let startedAt = Date()
        presence.update(.candidate, hasActivity: true, text: "So basically I led the migration",
                        turnStartedAt: startedAt, usesStreamingHypothesis: true)
        // Whisper's final rewrote the opening; the turn started at the same moment.
        let final = "Basically, I led a migration of our payments service."
        XCTAssertTrue(presence.isShowing(.candidate, committedText: final, committedAt: startedAt.addingTimeInterval(0.2)))
        presence.commit(.candidate, committedText: final, committedAt: startedAt.addingTimeInterval(0.2))
        XCTAssertFalse(presence.candidate.isVisible)
    }

    @MainActor
    func testEarlierTurnDoesNotRetireANewLiveRow() {
        let presence = LiveTranscriptPresence()
        let startedAt = Date()
        presence.update(.candidate, hasActivity: true, text: "And then we moved to Kafka",
                        turnStartedAt: startedAt, usesStreamingHypothesis: true)
        presence.commit(.candidate, committedText: "Yes, I can hear you.", committedAt: startedAt.addingTimeInterval(-6))
        XCTAssertTrue(presence.candidate.isVisible)
    }
}
