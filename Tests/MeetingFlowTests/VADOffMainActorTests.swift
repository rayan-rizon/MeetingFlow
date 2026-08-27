import XCTest
@testable import MeetingFlow

/// Voice-activity detection now runs on each source's serial capture queue
/// instead of on the main actor.
///
/// The detector is a state machine, so the property that has to survive that
/// move is **ordering**, not isolation. These tests pin the two things the move
/// depends on: that a serial off-main caller produces the same verdicts as a
/// main-actor caller, and that the detector the capture queue drives is the
/// same instance `STTPipelineState.reset()` resets.
final class VADOffMainActorTests: XCTestCase {

    // MARK: - Helpers

    /// A chunk of voiced-looking audio, well above the detection threshold.
    ///
    /// ~760Hz. The detector weighs zero-crossing rate as well as energy, so it
    /// correctly rejects both a very low tone and broadband noise at the same
    /// amplitude — neither is a usable stand-in for speech here.
    private func speech(seed: Float = 0.3) -> AudioChunk {
        var samples = [Float](repeating: 0, count: 4_800)
        for i in 0..<samples.count {
            samples[i] = sin(Float(i) * seed) * 0.35
        }
        return AudioChunk(samples: samples)
    }

    private func silence() -> AudioChunk {
        AudioChunk(samples: [Float](repeating: 0, count: 4_800))
    }

    // MARK: - Ordering

    func testSerialOffMainProcessingMatchesInlineProcessing() {
        // The same frame sequence through two detectors: one driven inline,
        // one driven from a serial background queue. A state machine that
        // depended on main-actor isolation would diverge here.
        let sequence = [silence(), speech(), speech(), speech(), silence(), silence(), speech()]

        let reference = VADProcessor()
        let expected = sequence.map { reference.process($0).isSpeech }

        let queue = DispatchQueue(label: "test.capture.serial")
        let subject = VADProcessor()
        var actual: [Bool] = []
        let done = expectation(description: "serial queue drained")

        for chunk in sequence {
            queue.async { actual.append(subject.process(chunk).isSpeech) }
        }
        queue.async { done.fulfill() }
        wait(for: [done], timeout: 5)

        XCTAssertEqual(actual, expected, "off-main serial processing changed the verdict sequence")
    }

    func testConcurrentSourcesDoNotShareDetectorState() {
        // Mic and system audio run on independent queues. Their detectors must
        // be independent too — a shared one would let one source's silence end
        // the other source's speech segment.
        let vads = STTService.SourceVADProcessors()
        let iterations = 200

        let micDone = expectation(description: "mic")
        let systemDone = expectation(description: "system")

        DispatchQueue.global().async {
            for _ in 0..<iterations { _ = vads.microphone.process(self.speech()) }
            micDone.fulfill()
        }
        DispatchQueue.global().async {
            for _ in 0..<iterations { _ = vads.systemAudio.process(self.silence()) }
            systemDone.fulfill()
        }

        wait(for: [micDone, systemDone], timeout: 10)

        // Sustained speech on one lane and sustained silence on the other must
        // still read as speech and silence respectively.
        XCTAssertTrue(vads.microphone.process(speech()).isSpeech)
        XCTAssertFalse(vads.systemAudio.process(silence()).isSpeech)
    }

    func testProcessorsAreDistinctPerSource() {
        let vads = STTService.SourceVADProcessors()

        XCTAssertTrue(vads.processor(for: .microphone) === vads.microphone)
        XCTAssertTrue(vads.processor(for: .systemAudio) === vads.systemAudio)
        XCTAssertFalse(
            vads.processor(for: .microphone) === vads.processor(for: .systemAudio),
            "the two lanes must not share one state machine"
        )
    }

    // MARK: - Shared-instance invariant

    @MainActor
    func testPipelineResetsTheDetectorTheCaptureQueueDrives() {
        // The whole scheme depends on `STTPipelineState` holding the *same*
        // object the capture queue calls `process()` on. If these ever became
        // separate instances, `reset()` would silently stop working: the queue
        // would keep driving a detector nobody resets.
        let shared = VADProcessor()
        let pipeline = STTPipelineState(vad: shared)

        XCTAssertTrue(pipeline.vad === shared)

        // Drive it into the speech state from "the capture queue". The 800ms
        // silence hangover is what makes this observable: while the detector
        // holds segment state, a quiet frame still reads as speech.
        for _ in 0..<10 { _ = shared.process(speech()) }
        XCTAssertTrue(
            shared.process(silence()).isSpeech,
            "precondition: detector should still be in hangover after speech"
        )

        pipeline.reset()

        // Reset clears the segment, so the hangover is gone and the very next
        // quiet frame reads as silence. If `reset()` had landed on a different
        // instance, the hangover above would still be in effect here.
        XCTAssertFalse(
            shared.process(silence()).isSpeech,
            "reset() through the pipeline did not reach the detector the queue drives"
        )
    }

    @MainActor
    func testServiceHandsTheSameDetectorsToBothSides() {
        let service = STTService.shared

        XCTAssertTrue(
            service.micPipeline.vad === service.vads.microphone,
            "mic pipeline and capture queue must share one detector"
        )
        XCTAssertTrue(
            service.systemPipeline.vad === service.vads.systemAudio,
            "system pipeline and capture queue must share one detector"
        )
    }
}
