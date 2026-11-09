import AVFoundation
import XCTest
@testable import MeetingFlow

/// Lets main-actor tasks run until they next wait on the clock.
@MainActor
private func settle() async {
    for _ in 0..<50 { await Task.yield() }
}

@MainActor
final class MeetingPipelineTests: XCTestCase {

    private struct CaptureFailure: LocalizedError {
        var errorDescription: String? { "no capture device" }
    }

    private final class FakeMicrophone: MicrophoneCapturing {
        var isCapturing = false
        var startError: Error?
        var startCount = 0
        var stopCount = 0
        func requestMicrophonePermission() async -> Bool { true }
        func startCapture() async throws {
            startCount += 1
            if let startError { throw startError }
            isCapturing = true
        }
        func stopCapture() {
            stopCount += 1
            isCapturing = false
        }
    }

    private final class FakeTap: SpeakerAudioTap {
        var isCapturing = false
        var captureStartedAt: Date?
        var lastAudioOutputAt: Date?
        var startError: Error?
        var stopCount = 0
        let startedAt: Date
        let onUnexpectedStop: @MainActor @Sendable (Error) -> Void

        init(startedAt: Date, startError: Error?, onUnexpectedStop: @escaping @MainActor @Sendable (Error) -> Void) {
            self.startedAt = startedAt
            self.startError = startError
            self.onUnexpectedStop = onUnexpectedStop
        }

        func startCapture() async throws {
            if let startError { throw startError }
            isCapturing = true
            captureStartedAt = startedAt
        }
        func stopCapture() {
            stopCount += 1
            isCapturing = false
            captureStartedAt = nil
        }
    }

    private final class FakeTranscription: MeetingTranscription {
        var isListening = false
        var errorMessage: String?
        var warningMessage: String?
        var activations: [String?] = []
        var deactivations = 0
        func startListening() { isListening = true }
        func stopListening() { isListening = false }
        func activateSystemAudioMode(error: String?) { activations.append(error) }
        func deactivateSystemAudioMode() { deactivations += 1 }
        func clearSystemAudioWarning() { warningMessage = nil }
    }

    /// Time moves only when a test says so. A cancelled sleeper wakes at once,
    /// as `Task.sleep` does.
    @MainActor
    private final class ManualClock {
        private struct Sleeper {
            let id: UUID
            let wakeAt: Date
            let continuation: CheckedContinuation<Void, Never>
        }

        var now = Date(timeIntervalSinceReferenceDate: 1_000)
        private var sleepers: [Sleeper] = []

        var pendingDelays: [TimeInterval] { sleepers.map { $0.wakeAt.timeIntervalSince(now) } }

        func sleep(for duration: Duration) async {
            let id = UUID()
            let seconds = Double(duration.components.seconds)
                + Double(duration.components.attoseconds) / 1e18
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if Task.isCancelled {
                        continuation.resume()
                    } else {
                        sleepers.append(Sleeper(id: id, wakeAt: now.addingTimeInterval(seconds), continuation: continuation))
                    }
                }
            } onCancel: {
                Task { @MainActor in self.wake(id: id) }
            }
        }

        func advance(by seconds: TimeInterval) async {
            now = now.addingTimeInterval(seconds)
            let due = sleepers.filter { $0.wakeAt <= now }
            sleepers.removeAll { $0.wakeAt <= now }
            due.forEach { $0.continuation.resume() }
            await settle()
        }

        private func wake(id: UUID) {
            guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return }
            sleepers.remove(at: index).continuation.resume()
        }
    }

    private var clock: ManualClock!
    private var transcription: FakeTranscription!
    private var status: SystemAudioStatus!
    private var defaults: UserDefaults!
    private var defaultsSuite: String!
    private var microphones: [FakeMicrophone] = []
    private var taps: [FakeTap] = []
    private var micAuthorization = AVAuthorizationStatus.authorized
    private var screenRecordingGranted = true
    private var systemAudioGranted = true
    private var nextMicrophoneStartError: Error?
    private var nextTapStartError: Error?
    private var events: [String] = []
    private var reportWarning: String?
    private var retainedPipeline: MeetingPipeline?

    override func setUp() async throws {
        clock = ManualClock()
        transcription = FakeTranscription()
        status = SystemAudioStatus(screenRecordingGranted: { [unowned self] in self.screenRecordingGranted },
                                   systemAudioGranted: { [unowned self] in self.systemAudioGranted })
        defaultsSuite = "MeetingPipelineTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuite)
    }

    override func tearDown() async throws {
        retainedPipeline = nil
        defaults.removePersistentDomain(forName: defaultsSuite)
    }

    private func makePipeline() -> MeetingPipeline {
        let pipeline = MeetingPipeline(dependencies: .init(
            transcription: transcription,
            status: status,
            defaults: defaults,
            microphoneAuthorization: { [unowned self] in self.micAuthorization },
            screenRecordingGranted: { [unowned self] in self.screenRecordingGranted },
            systemAudioGranted: { [unowned self] in self.systemAudioGranted },
            makeMicrophone: { [unowned self] in
                let microphone = FakeMicrophone()
                microphone.startError = self.nextMicrophoneStartError
                self.microphones.append(microphone)
                return microphone
            },
            makeSpeakerTap: { [unowned self] onUnexpectedStop in
                let tap = FakeTap(
                    startedAt: self.clock.now,
                    startError: self.nextTapStartError,
                    onUnexpectedStop: onUnexpectedStop
                )
                self.taps.append(tap)
                return tap
            },
            now: { [unowned self] in self.clock.now },
            sleep: { [clock] in await clock!.sleep(for: $0) },
            prepareMeeting: { [unowned self] in self.events.append("prepare") },
            meetingDidStart: { [unowned self] in self.events.append("didStart") },
            meetingDidStop: { [unowned self] in self.events.append("didStop") },
            publishReport: { [unowned self] in
                self.events.append("report")
                return self.reportWarning
            },
            presentMeetingEnd: { [unowned self] in self.events.append("presentEnd") }
        ))
        // The health loop and recovery hold the pipeline weakly, as the live ones do.
        retainedPipeline = pipeline
        return pipeline
    }

    private func startedPipeline() async -> MeetingPipeline {
        let pipeline = makePipeline()
        let started = await pipeline.start()
        XCTAssertTrue(started)
        events.removeAll()
        await settle()
        return pipeline
    }

    // MARK: - Start

    func testStartBringsUpMicrophoneThenTapThenTranscription() async {
        let pipeline = makePipeline()

        let started = await pipeline.start()

        XCTAssertTrue(started)
        XCTAssertEqual(microphones.first?.startCount, 1)
        XCTAssertEqual(taps.count, 1)
        XCTAssertTrue(transcription.isListening)
        XCTAssertEqual(status.state, .active)
        XCTAssertEqual(transcription.activations, [nil])
        XCTAssertEqual(events, ["prepare", "didStart"])
    }

    func testStartIsBlockedWithoutScreenRecordingAndTouchesNoHardware() async {
        screenRecordingGranted = false
        transcription.errorMessage = "stale"
        transcription.warningMessage = "stale"
        let pipeline = makePipeline()

        let started = await pipeline.start()

        XCTAssertFalse(started)
        XCTAssertEqual(status.state, .permissionRequired)
        XCTAssertNil(transcription.errorMessage)
        XCTAssertNil(transcription.warningMessage)
        XCTAssertTrue(microphones.isEmpty)
        XCTAssertTrue(taps.isEmpty)
    }

    /// The reported bug: Screen Recording on, System Audio Recording off. Starting
    /// must name the missing grant and keep saying so until it is on.
    func testStartIsBlockedWhenOnlySystemAudioRecordingIsOffAndSaysSo() async {
        systemAudioGranted = false
        let pipeline = makePipeline()

        let started = await pipeline.start()

        XCTAssertFalse(started)
        XCTAssertEqual(status.state, .permissionRequired)
        XCTAssertEqual(status.missingAccess, .systemAudio)
        XCTAssertTrue(status.permissionMessage.contains("System Audio Recording"))
        XCTAssertTrue(microphones.isEmpty)
        XCTAssertTrue(taps.isEmpty)
    }

    func testRetryWaitsForSystemAudioNotJustScreenRecording() async {
        systemAudioGranted = false
        let pipeline = makePipeline()
        _ = await pipeline.start()

        pipeline.retrySpeakerCaptureIfPermissionGranted()
        XCTAssertEqual(status.state, .permissionRequired, "screen alone must not clear the block")
    }

    func testMissingScreenRecordingIsNamedBeforeSystemAudio() async {
        screenRecordingGranted = false
        systemAudioGranted = false
        let pipeline = makePipeline()
        _ = await pipeline.start()
        XCTAssertEqual(status.missingAccess, .screenRecording)
    }

    func testDeniedMicrophoneStopsTheStart() async {
        micAuthorization = .denied
        let pipeline = makePipeline()

        let started = await pipeline.start()

        XCTAssertFalse(started)
        XCTAssertEqual(transcription.errorMessage, "⚠️ Microphone access denied. Check System Settings > Privacy & Security.")
        XCTAssertEqual(microphones.first?.startCount, 0)
        XCTAssertFalse(transcription.isListening)
    }

    func testAMeetingNeverStartsWithoutSpeakerPermission() async {
        screenRecordingGranted = false
        let pipeline = makePipeline()

        let started = await pipeline.start()

        XCTAssertFalse(started, "there is no mic-only mode: the speaker is half of the meeting")
        XCTAssertTrue(taps.isEmpty)
        XCTAssertEqual(status.state, .permissionRequired)
        XCTAssertFalse(transcription.isListening)
    }

    func testFailedTapRollsTheMicrophoneBack() async {
        nextTapStartError = CaptureFailure()
        let pipeline = makePipeline()

        let started = await pipeline.start()

        XCTAssertFalse(started)
        XCTAssertEqual(microphones.first?.stopCount, 1)
        XCTAssertFalse(transcription.isListening)
        XCTAssertEqual(status.state, .failed("no capture device"))
        XCTAssertEqual(transcription.activations, ["no capture device"])

        nextTapStartError = nil
        let retried = await pipeline.start()
        XCTAssertTrue(retried)
        XCTAssertEqual(microphones.count, 2, "a rolled-back start must not reuse the stopped microphone")
    }

    func testFailedMicrophoneShowsAnErrorAndLeavesTheTapUntouched() async {
        nextMicrophoneStartError = CaptureFailure()

        let started = await makePipeline().start()

        XCTAssertFalse(started)
        XCTAssertNotNil(transcription.errorMessage)
        XCTAssertTrue(taps.isEmpty)
    }

    func testStartResumesARunningPipelineInsteadOfRebuildingIt() async {
        let pipeline = await startedPipeline()
        transcription.isListening = false

        let started = await pipeline.start()

        XCTAssertTrue(started)
        XCTAssertEqual(microphones.count, 1)
        XCTAssertEqual(microphones.first?.startCount, 1)
        XCTAssertTrue(transcription.isListening)
        XCTAssertEqual(events, ["prepare"])
    }

    func testStartTurnsStealthOnWhenAsked() async {
        defaults.set(true, forKey: MeetingPipeline.stealthOnMeetingStartKey)
        defaults.set(false, forKey: "isStealthMode")

        _ = await makePipeline().start()

        XCTAssertTrue(defaults.bool(forKey: "isStealthMode"))
    }

    // MARK: - Stall

    func testHealthyTapIsLeftAlone() async {
        _ = await startedPipeline()
        let tap = taps[0]

        for _ in 0..<5 {
            tap.lastAudioOutputAt = clock.now
            await clock.advance(by: 2)
        }

        XCTAssertEqual(tap.stopCount, 0)
        XCTAssertEqual(status.state, .active)
    }

    func testTapThatNeverDeliversIsRebuiltAfterTheStartupGrace() async {
        _ = await startedPipeline()
        let tap = taps[0]

        await clock.advance(by: 2)
        await clock.advance(by: 2)
        XCTAssertEqual(tap.stopCount, 0, "4s is inside the 6s startup grace")

        await clock.advance(by: 2)

        XCTAssertEqual(tap.stopCount, 1)
        XCTAssertEqual(status.state, .degraded("No audio output received recently"))
        XCTAssertEqual(transcription.deactivations, 1)
        XCTAssertEqual(transcription.warningMessage, "⚠️ Speaker audio paused. Meeting Flow is reconnecting.")
    }

    func testStalledTapIsStoppedAndABackedOffRestartBuildsANewOne() async {
        _ = await startedPipeline()
        let tap = taps[0]
        tap.lastAudioOutputAt = clock.now

        await clock.advance(by: 2)
        XCTAssertEqual(tap.stopCount, 0)
        await clock.advance(by: 2)

        XCTAssertEqual(tap.stopCount, 1)
        XCTAssertEqual(clock.pendingDelays, [0.5])
        XCTAssertEqual(taps.count, 1, "the rebuild waits for the backoff")

        await clock.advance(by: 0.5)

        XCTAssertEqual(taps.count, 2)
        XCTAssertTrue(taps[1].isCapturing)
        XCTAssertEqual(status.state, .active)
        XCTAssertEqual(transcription.activations, [nil, nil])
    }

    func testASuccessfulRecoveryResetsTheRetryBudget() async {
        _ = await startedPipeline()

        // Stall twice in a row, each recovered on its first try.
        for round in 0..<2 {
            taps[round].lastAudioOutputAt = clock.now
            await clock.advance(by: 2)
            await clock.advance(by: 2)
            XCTAssertEqual(clock.pendingDelays, [0.5], "round \(round) starts from the first backoff")
            await clock.advance(by: 0.5)
        }

        XCTAssertEqual(taps.count, 3)
    }

    func testStalledOutputIsIgnoredOnceTranscriptionHasStopped() async {
        _ = await startedPipeline()
        transcription.isListening = false

        await clock.advance(by: 2)
        await clock.advance(by: 2)
        await clock.advance(by: 2)

        XCTAssertEqual(taps[0].stopCount, 0)
        XCTAssertTrue(clock.pendingDelays.isEmpty, "the health loop ends with the meeting")
    }

    // MARK: - Recovery

    func testUnexpectedStopSchedulesRecovery() async {
        _ = await startedPipeline()
        let tap = taps[0]
        tap.isCapturing = false

        tap.onUnexpectedStop(CaptureFailure())
        await settle()

        XCTAssertEqual(status.state, .degraded("The speaker stream stopped unexpectedly"))
        XCTAssertEqual(transcription.warningMessage, "⚠️ Speaker audio stopped. Meeting Flow is reconnecting.")
        XCTAssertEqual(transcription.deactivations, 1)
        XCTAssertEqual(tap.stopCount, 0, "the stream has already stopped itself")

        await clock.advance(by: 0.5)

        XCTAssertEqual(taps.count, 2)
        XCTAssertEqual(status.state, .active)
    }

    func testStopReportedByARunningTapIsIgnored() async {
        _ = await startedPipeline()

        taps[0].onUnexpectedStop(CaptureFailure())

        XCTAssertEqual(status.state, .active)
        XCTAssertEqual(transcription.deactivations, 0)
    }

    func testRecoveryKeepsTryingThroughASlowHeadsetSwitchThenGivesUp() async {
        _ = await startedPipeline()
        let tap = taps[0]
        nextTapStartError = CaptureFailure()
        tap.isCapturing = false
        tap.onUnexpectedStop(CaptureFailure())
        await settle()

        // A Bluetooth output can take several seconds to settle; three quick
        // tries (3.5s) used to give up on exactly that.
        for delay in SystemAudioCaptureRetryPolicy.delays {
            XCTAssertEqual(clock.pendingDelays.last, delay)
            await clock.advance(by: delay)
        }

        XCTAssertEqual(taps.count, 1 + SystemAudioCaptureRetryPolicy.maxAttempts)
        XCTAssertTrue(clock.pendingDelays.isEmpty)
        XCTAssertEqual(transcription.warningMessage, "⚠️ System audio stopped. Toggle System Audio in Settings to retry.")
    }

    func testRecoveryStopsWhenTheMeetingEndsDuringTheBackoff() async {
        let pipeline = await startedPipeline()
        taps[0].isCapturing = false
        taps[0].onUnexpectedStop(CaptureFailure())
        await settle()

        pipeline.stop()
        await clock.advance(by: 5)

        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(status.state, .idle)
    }

    // MARK: - Permission Retry

    func testGrantingScreenRecordingMidMeetingStartsTheTap() async {
        let pipeline = await startedPipeline()
        status.setFailure(AppError.audioPermissionDenied)
        transcription.warningMessage = "permission banner"

        pipeline.retrySpeakerCaptureIfPermissionGranted()
        XCTAssertEqual(status.state, .starting)
        XCTAssertNil(transcription.warningMessage)
        await settle()

        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(status.state, .active)
    }

    func testGrantOutsideAMeetingRestsAtIdle() async {
        let pipeline = makePipeline()
        status.setFailure(AppError.audioPermissionDenied)

        pipeline.retrySpeakerCaptureIfPermissionGranted()
        await settle()

        XCTAssertTrue(taps.isEmpty)
        XCTAssertEqual(status.state, .idle)
    }

    func testNoRetryWhileThePermissionIsStillMissing() async {
        let pipeline = makePipeline()
        status.setFailure(AppError.audioPermissionDenied)
        screenRecordingGranted = false

        pipeline.retrySpeakerCaptureIfPermissionGranted()
        await settle()

        XCTAssertEqual(status.state, .permissionRequired)
    }

    // MARK: - Stop

    func testFinishPublishesTheReportBeforeTearingDownAndKeepsItsWarning() async {
        let pipeline = await startedPipeline()
        reportWarning = "No speech captured. Check your mic and speaker sources."

        pipeline.finish()

        XCTAssertEqual(events, ["report", "didStop", "presentEnd"])
        XCTAssertEqual(transcription.warningMessage, reportWarning)
        XCTAssertEqual(microphones[0].stopCount, 1)
        XCTAssertEqual(taps[0].stopCount, 1)
        XCTAssertFalse(transcription.isListening)
    }

    func testStopRestsAtIdle() async {
        let pipeline = await startedPipeline()

        pipeline.stop()

        XCTAssertEqual(status.state, .idle)
    }

    func testStartAfterStopBuildsFreshSources() async {
        let pipeline = await startedPipeline()
        pipeline.stop()

        let started = await pipeline.start()

        XCTAssertTrue(started)
        XCTAssertEqual(microphones.count, 2)
        XCTAssertEqual(taps.count, 2)
    }

    func testShutDownReleasesTheHardware() async {
        let pipeline = await startedPipeline()

        pipeline.shutDown()
        await clock.advance(by: 2)

        XCTAssertEqual(microphones[0].stopCount, 1)
        XCTAssertEqual(taps[0].stopCount, 1)
        XCTAssertFalse(transcription.isListening)
        XCTAssertEqual(status.state, .active, "termination leaves no status to update")
    }
}
