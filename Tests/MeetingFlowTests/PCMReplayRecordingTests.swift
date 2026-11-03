import Foundation
import XCTest
@testable import MeetingFlow

final class PCMReplayRecordingTests: XCTestCase {
    func testValidPairedRecordingPreservesBothLanes() {
        let mic: [Float] = [0, 0.25, -0.5]
        let sys: [Float] = [0.75, 0, -0.25]
        let result = PCMReplayRecording.decode(mic: bytes(mic), system: bytes(sys))
        XCTAssertEqual(result?.microphone, mic)
        XCTAssertEqual(result?.system, sys)
    }

    func testMalformedUnmatchedOrNonFiniteAudioIsRejected() {
        let good = bytes([0.25, 0.5])
        for bad in [Data(), Data([1]), bytes([0.5]), bytes([.nan, 0.5]), bytes([.infinity, 0.5])] {
            XCTAssertNil(PCMReplayRecording.decode(mic: bad, system: good))
            XCTAssertNil(PCMReplayRecording.decode(mic: good, system: bad))
        }
    }

    func testRecordingNameCannotEscapeTheDiagnosticFolder() {
        for name in ["", "../profile", "/tmp/sample", "file/name", "a.b", "a%2fb"] {
            XCTAssertFalse(PCMReplayRecording.isValidName(name))
        }
        XCTAssertTrue(PCMReplayRecording.isValidName("google-doubletalk_1"))
    }

    func testCaptureCSVSeparatesHardwareTimeFromDeliveryTime() {
        let chunk = AudioChunk(samples: [0.1, 0.2], timestamp: Date(timeIntervalSince1970: 20),
                               captureEndTimestamp: Date(timeIntervalSince1970: 19.75))
        XCTAssertEqual(PCMReplayRecording.captureCSVLine(chunk), "20.0,2,19.75\n")
        let unstamped = AudioChunk(samples: [0.1], timestamp: Date(timeIntervalSince1970: 20))
        XCTAssertEqual(PCMReplayRecording.captureCSVLine(unstamped), "20.0,1,\n")
    }

    private func bytes(_ values: [Float]) -> Data {
        values.withUnsafeBytes { Data($0) }
    }
}
