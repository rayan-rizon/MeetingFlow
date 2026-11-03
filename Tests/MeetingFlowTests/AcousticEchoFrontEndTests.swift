import Foundation
import XCTest
@testable import MeetingFlow

final class AcousticEchoFrontEndTests: XCTestCase {
    func testNativeFragmentsReachWorkerBeforeIndependentlyPhasedCapture() {
        let frontend = MeetingEchoFrontEnd()
        frontend.setEnabled(true)
        frontend.setNeuralEnabled(false)
        var count = 0
        for fragment in 0..<50 {
            let size = fragment % 3 == 0 ? 170 : 171
            count += size
            frontend.render(AudioChunk(samples: [Float](repeating: 0.04, count: size),
                captureEndTimestamp: Date(timeIntervalSince1970: 10 + Double(count) / 16_000)))
            Thread.sleep(forTimeInterval: 0.002)
        }
        let result = frontend.capture(AudioChunk(samples: [Float](repeating: 0.025, count: 4800),
            captureEndTimestamp: Date(timeIntervalSince1970: 10.448)))
        XCTAssertTrue(result.echoProcessed, frontend.diagnostics)
        XCTAssertEqual(result.samples.count, 4800)
    }
    func testDisabledFrontEndPreservesAudioAndTiming() {
        let frontend = MeetingEchoFrontEnd()
        frontend.setNeuralEnabled(true)
        let chunk = AudioChunk(samples: [0.1, -0.2], captureEndTimestamp: Date(timeIntervalSince1970: 12))
        let result = frontend.capture(chunk)
        XCTAssertEqual(result.samples, chunk.samples)
        XCTAssertEqual(result.captureEndTimestamp, chunk.captureEndTimestamp)
        XCTAssertFalse(result.echoProcessed)
    }

    func testUnstampedAudioCannotUseEchoProcessing() {
        let frontend = MeetingEchoFrontEnd()
        frontend.setEnabled(true)
        let original = AudioChunk(samples: [Float](repeating: 0.04, count: 4800))
        XCTAssertEqual(frontend.capture(original).samples, original.samples)
        XCTAssertFalse(frontend.capture(original).echoProcessed)
    }
}
