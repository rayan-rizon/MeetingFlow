import XCTest
@testable import MeetingFlow

/// `handleAudioChunk` on the real service, with no stream connected so every
/// chunk takes the batch path. These pin what the capture path does with a chunk
/// before it is split into named steps: nothing here reaches an engine.
@MainActor
final class AudioChunkPathTests: XCTestCase {

    private func chunk(count: Int = 1_600, amplitude: Float = 0.3) -> AudioChunk {
        AudioChunk(samples: [Float](repeating: amplitude, count: count))
    }

    private func speech(_ isSpeech: Bool) -> VADDecision {
        VADDecision(isSpeech: isSpeech, event: nil)
    }

    private func resetLanes(_ service: STTService) {
        service.micPipeline.reset()
        service.systemPipeline.reset()
        service.turnAssembly(for: .microphone).reset()
        service.turnAssembly(for: .systemAudio).reset()
        service.attribution.reset()
        service.isSpeechDetected = false
        service.liveSystemAudioLevel = 0
        service.streamingPaceStartedAt = nil
    }

    private func withQuietService(_ body: (STTService) throws -> Void) rethrows {
        let service = STTService.shared
        let wasRunning = service.isSystemAudioServiceRunning
        let wasPaused = service.isPaused
        service.isSystemAudioServiceRunning = false
        service.isPaused = false
        resetLanes(service)
        defer {
            resetLanes(service)
            service.isSystemAudioServiceRunning = wasRunning
            service.isPaused = wasPaused
        }
        try body(service)
    }

    // MARK: Admission

    /// Echo cancellation empties the mic of the speaker's sound. The room-echo
    /// judge must still read the raw mic, or it calls the room "headphones" and
    /// the echo rules stand down while the canceller is running.
    func testTheRoomEchoJudgeReadsTheRawMicNotTheEchoCancelledOne() {
        withQuietService { service in
            service.attribution.isCapturingSpeaker = true
            for index in 0..<24 {
                let speaker = 0.06 + 0.06 * Float(abs(sin(Double(index) * 2.3)))
                service.handleAudioChunk(chunk(amplitude: speaker), precomputedRMS: speaker,
                                         decision: speech(true), source: .systemAudio)
                service.handleAudioChunk(chunk(amplitude: 0.0005), precomputedRMS: 0.0005,
                                         attributionRMS: speaker / 4,
                                         decision: speech(false), source: .microphone)
            }
            XCTAssertEqual(service.attribution.roomEchoes, true)
        }
    }

    func testSmartSaverLocalMicSpeechKeepsSonioxContextWithoutOpeningAMicSocket() {
        withQuietService { service in
            let previous = service.lanes
            defer { service.lanes = previous }
            let old = Date().addingTimeInterval(-25)
            service.lanes.begin([.systemAudio], at: old)
            _ = service.lanes.confirm(.systemAudio)
            service.handleAudioChunk(chunk(), precomputedRMS: 0.3, decision: speech(true), source: .microphone)
            XCTAssertFalse(service.lanes.isIdle(.systemAudio, at: Date(), preservingConversationContext: true))
            XCTAssertFalse(service.lanes.routesToSocket(.microphone))
            XCTAssertTrue(service.lanes.isIdle(.systemAudio, at: Date(), preservingConversationContext: false))
            XCTAssertTrue(service.lanes.isIdle(.systemAudio, at: Date().addingTimeInterval(16), preservingConversationContext: true))
        }
    }

    func testPausedOrDisabledMicCannotExtendSmartSaverContext() {
        withQuietService { service in
            let previous = service.lanes
            let defaults = UserDefaults.standard
            let oldPreference = defaults.object(forKey: STTService.transcribeMicrophoneKey)
            defer {
                service.lanes = previous
                defaults.set(oldPreference, forKey: STTService.transcribeMicrophoneKey)
            }
            service.isSystemAudioServiceRunning = true
            service.lanes.begin([.systemAudio], at: Date().addingTimeInterval(-25))
            _ = service.lanes.confirm(.systemAudio)
            service.isPaused = true
            service.handleAudioChunk(chunk(), precomputedRMS: 0.3, decision: speech(true), source: .microphone)
            XCTAssertTrue(service.lanes.isIdle(.systemAudio, at: Date(), preservingConversationContext: true))
            service.isPaused = false
            defaults.set(false, forKey: STTService.transcribeMicrophoneKey)
            service.handleAudioChunk(chunk(), precomputedRMS: 0.3, decision: speech(true), source: .microphone)
            XCTAssertTrue(service.lanes.isIdle(.systemAudio, at: Date(), preservingConversationContext: true))
        }
    }

    func testEachSourceHasItsOwnPipeline() {
        let service = STTService.shared

        XCTAssertTrue(service.pipeline(for: .microphone) === service.micPipeline)
        XCTAssertTrue(service.pipeline(for: .systemAudio) === service.systemPipeline)
    }

    func testAPausedServiceTakesNoAudioIn() {
        withQuietService { service in
            service.isPaused = true

            service.handleAudioChunk(chunk(), precomputedRMS: 0.3, decision: speech(true), source: .microphone)

            XCTAssertEqual(service.micPipeline.chunkCount, 0)
            XCTAssertTrue(service.micPipeline.speechFrames.isEmpty)
        }
    }

    // MARK: Speech

    func testSpeechOnTheBatchPathIsBufferedAndMarksTheMicrophoneSpeaking() {
        withQuietService { service in
            service.handleAudioChunk(chunk(), precomputedRMS: 0.3, decision: speech(true), source: .microphone)

            let pipeline = service.micPipeline
            XCTAssertEqual(pipeline.chunkCount, 1)
            XCTAssertEqual(pipeline.speechFrames.count, 1_600)
            XCTAssertTrue(pipeline.isSpeechDetected)
            XCTAssertTrue(service.isSpeechDetected)
            XCTAssertEqual(pipeline.segmentChunkLevels.map(\.end), [1_600])
            XCTAssertNotNil(pipeline.speechStartTime, "the segment's start is stamped")
        }
    }

    func testTheSpeakersSpeechIsBufferedWithoutMarkingTheMicrophoneSpeaking() {
        withQuietService { service in
            service.handleAudioChunk(chunk(), precomputedRMS: 0.3, decision: speech(true), source: .systemAudio)

            XCTAssertEqual(service.systemPipeline.speechFrames.count, 1_600)
            XCTAssertTrue(service.systemPipeline.isSpeechDetected)
            XCTAssertFalse(service.isSpeechDetected)
        }
    }

    func testTheQuietChunkBeforeSpeechOpensTheSegment() {
        withQuietService { service in
            service.handleAudioChunk(chunk(count: 800, amplitude: 0.01), precomputedRMS: 0.01, decision: speech(false), source: .microphone)
            XCTAssertEqual(service.micPipeline.preRoll.count, 800)

            service.handleAudioChunk(chunk(count: 1_600), precomputedRMS: 0.3, decision: speech(true), source: .microphone)

            XCTAssertEqual(service.micPipeline.speechFrames.count, 800 + 1_600, "the segment starts with the quiet chunk")
            XCTAssertTrue(service.micPipeline.preRoll.isEmpty)
        }
    }

    // MARK: Silence

    func testSilenceWithNothingHeldOnlyKeepsAPreRoll() {
        withQuietService { service in
            service.handleAudioChunk(chunk(), precomputedRMS: 0.01, decision: speech(false), source: .microphone)

            let pipeline = service.micPipeline
            XCTAssertEqual(pipeline.chunkCount, 1)
            XCTAssertTrue(pipeline.speechFrames.isEmpty)
            XCTAssertFalse(pipeline.isSpeechDetected)
            XCTAssertEqual(pipeline.preRoll.count, 1_600)
        }
    }

    func testThePreRollIsBoundedToTheNewestAudio() {
        withQuietService { service in
            let limit = Int(AppConfig.speechPreRollSeconds * AppConfig.audioSampleRate)

            service.handleAudioChunk(chunk(count: limit), precomputedRMS: 0.01, decision: speech(false), source: .microphone)
            service.handleAudioChunk(chunk(count: 1_600), precomputedRMS: 0.01, decision: speech(false), source: .microphone)

            XCTAssertEqual(service.micPipeline.preRoll.count, limit)
        }
    }

    /// An answer over five seconds is cut at its last pause while the detector
    /// still calls it speech, so the segment ends with nothing left to buffer.
    func testSpeechThatEndsWithEverythingAlreadyCutStillEndsTheSegment() {
        withQuietService { service in
            let pipeline = service.micPipeline
            pipeline.isSpeechDetected = true
            service.isSpeechDetected = true

            service.handleAudioChunk(chunk(), precomputedRMS: 0.01, decision: speech(false), source: .microphone)

            XCTAssertFalse(pipeline.isSpeechDetected)
            XCTAssertFalse(service.isSpeechDetected)
            XCTAssertNil(pipeline.speechStartTime)
            XCTAssertEqual(pipeline.preRoll.count, 1_600)
        }
    }

    // MARK: Speaker bleed

    /// The detector watches every frame, suppressed or not. Skipping the
    /// suppressed ones starved it, and the microphone stayed locked out for as
    /// long as the other person kept making sound.
    func testBleedIsDroppedAfterTheDetectorHasSeenIt() {
        withQuietService { service in
            service.isSystemAudioServiceRunning = true
            service.systemPipeline.isSpeechDetected = true
            service.attribution.hearSpeakerChunk(rms: 0.5, at: Date())
            service.liveSystemAudioLevel = 0.5
            service.micPipeline.preRoll = [0.2, 0.2]

            service.handleAudioChunk(chunk(), precomputedRMS: 0.001, decision: speech(true), source: .microphone)

            let pipeline = service.micPipeline
            XCTAssertEqual(pipeline.chunkCount, 1, "the detector still observed the frame")
            XCTAssertTrue(pipeline.speechFrames.isEmpty, "but the audio was not kept")
            XCTAssertTrue(pipeline.preRoll.isEmpty)
        }
    }

    func testTheCandidateTalkingOverTheSpeakerIsNotDropped() {
        withQuietService { service in
            service.isSystemAudioServiceRunning = true
            service.systemPipeline.isSpeechDetected = true
            service.attribution.hearSpeakerChunk(rms: 0.05, at: Date())
            service.liveSystemAudioLevel = 0.05

            service.handleAudioChunk(chunk(), precomputedRMS: 0.3, decision: speech(true), source: .microphone)

            XCTAssertEqual(service.micPipeline.speechFrames.count, 1_600)
        }
    }

    // MARK: Streamed speech

    func testStreamedSpeechOpensTheLaneAndTracksTheLoudestFrame() {
        withQuietService { service in
            let pipeline = service.micPipeline
            let turn = service.turnAssembly(for: .microphone)

            service.noteStreamingSpeech(level: 0.2, pipeline: pipeline, turn: turn, source: .microphone)
            service.noteStreamingSpeech(level: 0.5, pipeline: pipeline, turn: turn, source: .microphone)
            service.noteStreamingSpeech(level: 0.3, pipeline: pipeline, turn: turn, source: .microphone)

            XCTAssertEqual(turn.lastSegmentRMS, 0.5, "the loudest speech frame of the turn")
            XCTAssertTrue(pipeline.isSpeechDetected)
            XCTAssertTrue(service.isSpeechDetected)
        }
    }

    func testStreamedSpeakerSpeechDoesNotMarkTheMicrophoneSpeaking() {
        withQuietService { service in
            let pipeline = service.systemPipeline
            let turn = service.turnAssembly(for: .systemAudio)

            service.noteStreamingSpeech(level: 0.4, pipeline: pipeline, turn: turn, source: .systemAudio)

            XCTAssertTrue(pipeline.isSpeechDetected)
            XCTAssertFalse(service.isSpeechDetected)
            XCTAssertEqual(turn.lastSegmentRMS, 0.4)
        }
    }

    // MARK: Finals

    /// A final that is cancelled before it begins never reaches an engine, but
    /// its place in the queue is still retired, or the lane would look busy for
    /// good.
    func testAFinalCancelledBeforeItStartsNeverTranscribesButStillRetiresItsPlace() async {
        let service = STTService.shared
        resetLanes(service)
        defer { resetLanes(service) }
        let pipeline = service.micPipeline
        let generation = pipeline.beginFinalGeneration()

        service.startFinalTranscriptionTask(
            FinalSegment(samples: [0.1, 0.1], generation: generation, fallbackText: "hello", capturedAt: Date()),
            pipeline: pipeline,
            source: .microphone
        )

        let task = pipeline.finalization.tasks[generation]
        XCTAssertNotNil(task, "it is queued")
        XCTAssertEqual(pipeline.finalization.pendingCount, 1)
        XCTAssertTrue(service.isMicTranscribing)

        task?.cancel()
        await task?.value

        XCTAssertNil(pipeline.finalization.tasks[generation], "it is retired")
        XCTAssertEqual(pipeline.finalization.pendingCount, 0)
        XCTAssertFalse(service.isMicTranscribing)
    }
}
