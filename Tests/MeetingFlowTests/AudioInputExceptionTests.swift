import AVFoundation
import XCTest
@testable import MeetingFlow

/// AVAudioEngine reports an unusable microphone (no input device, or one whose
/// hardware format is invalid) by raising an Objective-C exception from
/// `installTap`/`start`. Swift cannot catch that, so on such a Mac the app died
/// in setup with "Input HW format is invalid" / "Failed to create tap due to
/// format mismatch" (Sentry MEETING-FLOW-2D). These tests pin the protections.
@MainActor
final class AudioInputExceptionTests: XCTestCase {

    private func raise() {
        NSException(name: NSExceptionName("com.apple.coreaudio.avfaudio"),
                    reason: "Input HW format is invalid", userInfo: nil).raise()
    }

    func testAnObjectiveCExceptionBecomesASwiftError() {
        XCTAssertThrowsError(try ObjCException.catching { self.raise() }) { error in
            XCTAssertTrue("\(error)".contains("Input HW format is invalid"), "\(error)")
        }
    }

    func testABodyThatDoesNotRaiseRunsNormally() throws {
        var ran = false
        try ObjCException.catching { ran = true }
        XCTAssertTrue(ran)
    }

    func testAudioEngineFailureMapsToInputUnavailable() {
        XCTAssertThrowsError(try SafeAudioEngine.perform { self.raise() }) { error in
            guard case .audioInputUnavailable? = error as? AppError else { return XCTFail("got \(error)") }
        }
    }

    func testSwiftErrorsPassThroughUnchanged() {
        struct Boom: Error {}
        XCTAssertThrowsError(try SafeAudioEngine.perform { throw Boom() }) { error in
            XCTAssertTrue(error is Boom)
        }
    }

    func testMeterDoesNotTouchTheEngineWhenThereIsNoInputDevice() {
        var touched = false
        let meter = MicrophoneTestMeter(hasInputDevice: { false }, startEngine: { _ in touched = true })
        meter.start()
        XCTAssertFalse(touched, "no microphone: the engine must not be opened")
        XCTAssertFalse(meter.isRunning)
    }

    func testMeterSurvivesTheEngineRaising() {
        let meter = MicrophoneTestMeter(hasInputDevice: { true }, startEngine: { _ in self.raise() })
        meter.start()
        XCTAssertFalse(meter.isRunning, "a failed engine start leaves the meter idle, not crashed")
    }
}
