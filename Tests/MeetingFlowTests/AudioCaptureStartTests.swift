import XCTest
@testable import MeetingFlow

/// `AVAudioEngine.inputNode` / `start()` are blocking round trips to the audio
/// server. Run on the main actor they froze the app for over two seconds
/// (Sentry "App Hanging" at `AudioCaptureService.startCapture`). These stall
/// the hardware bring-up on purpose and check what the main actor does while
/// it waits, and that a stop which lands mid-start is honoured.
@MainActor
final class AudioCaptureStartTests: XCTestCase {

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    private func service(
        stall: TimeInterval,
        started: Counter = Counter(),
        stopped: Counter = Counter()
    ) -> AudioCaptureService {
        AudioCaptureService(permissionStatus: .authorized) { _ in
            started.increment()
            Thread.sleep(forTimeInterval: stall)
            return .stub(stop: { stopped.increment() })
        }
    }

    func testMainActorStaysResponsiveWhileHardwareStarts() async throws {
        let hardwareStarted = Counter()
        let acknowledgedDuringStart = Counter()
        let mainActorAcknowledged = DispatchSemaphore(value: 0)
        let capture = AudioCaptureService(permissionStatus: .authorized) { _ in
            hardwareStarted.increment()
            if mainActorAcknowledged.wait(timeout: .now() + 5) == .success {
                acknowledgedDuringStart.increment()
            }
            return .stub(stop: {})
        }
        // The actor must answer while hardware is still waiting. Counting timer
        // ticks measured runner load as well as actor responsiveness.
        let heartbeat = Task { @MainActor in
            while hardwareStarted.count == 0 && !Task.isCancelled {
                await Task.yield()
            }
            if !Task.isCancelled { mainActorAcknowledged.signal() }
        }
        defer { heartbeat.cancel() }
        try await capture.startCapture()
        XCTAssertTrue(capture.isCapturing)
        XCTAssertEqual(acknowledgedDuringStart.count, 1,
                       "the main actor must run before hardware startup finishes")
    }

    func testStopDuringStartDiscardsTheLateHardware() async throws {
        let stopped = Counter()
        let capture = service(stall: 0.6, stopped: stopped)

        let starting = Task { @MainActor in try await capture.startCapture() }
        try await Task.sleep(nanoseconds: 150_000_000)
        capture.stopCapture()
        try await starting.value

        XCTAssertFalse(capture.isCapturing, "a stop that landed mid-start must not be undone by the start")
        // Teardown is dispatched to the capture queue; give it a moment.
        for _ in 0..<50 where stopped.count == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(stopped.count, 1, "the hardware that came up late must be shut down")
    }

    func testSecondStartWhileOneIsInFlightDoesNotOpenTheDeviceTwice() async throws {
        let started = Counter()
        let capture = service(stall: 0.4, started: started)

        async let first: Void = capture.startCapture()
        try await Task.sleep(nanoseconds: 100_000_000)
        try await capture.startCapture()
        try await first

        XCTAssertEqual(started.count, 1)
        XCTAssertTrue(capture.isCapturing)
    }

    func testStopThenStartRestartsCapture() async throws {
        let started = Counter()
        let stopped = Counter()
        let capture = service(stall: 0.05, started: started, stopped: stopped)

        try await capture.startCapture()
        capture.stopCapture()
        XCTAssertFalse(capture.isCapturing)
        try await capture.startCapture()

        XCTAssertTrue(capture.isCapturing)
        XCTAssertEqual(started.count, 2)
        for _ in 0..<50 where stopped.count == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(stopped.count, 1, "only the first capture was stopped")
    }

    func testStartWithoutMicrophonePermissionThrows() async {
        let capture = AudioCaptureService(permissionStatus: .denied) { _ in
            XCTFail("hardware must not be touched without permission")
            return .stub(stop: {})
        }
        do {
            try await capture.startCapture()
            XCTFail("expected audioPermissionDenied")
        } catch AppError.audioPermissionDenied {
            XCTAssertFalse(capture.isCapturing)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}
