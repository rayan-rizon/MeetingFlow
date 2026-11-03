import Foundation
import XCTest
@testable import MeetingFlow

final class AudioChunkTimingTests: XCTestCase {
    func testBufferedChunkTimeUsesCaptureEndRatherThanQueueDelivery() {
        let end = Date(timeIntervalSince1970: 10)
        XCTAssertEqual(AudioChunkTiming.endTime(inputEnd: end, remainingSamples: 800, laterChunkSamples: 4800),
                       Date(timeIntervalSince1970: 9.65))
    }
    func testHostTimestampIsConvertedToWallTimeWithoutLosingBufferDuration() {
        let wall = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(AudioChunkTiming.hostEnd(startSeconds: 19, hostNow: 20, wallNow: wall, duration: 0.1),
                       Date(timeIntervalSince1970: 99.1))
        XCTAssertNil(AudioChunkTiming.hostEnd(startSeconds: .nan, hostNow: 20, wallNow: wall, duration: 0.1))
    }
}
