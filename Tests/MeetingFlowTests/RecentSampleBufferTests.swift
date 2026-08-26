import XCTest
@testable import MeetingFlow

final class RecentSampleBufferTests: XCTestCase {
    func testRetainsOnlyNewestSamplesAcrossSustainedAppends() {
        let buffer = RecentSampleBuffer(capacity: 5)

        buffer.append([0, 1, 2])
        buffer.append([3, 4, 5, 6])

        XCTAssertEqual(buffer.drain(), [2, 3, 4, 5, 6])
        XCTAssertEqual(buffer.drain(), [])
    }

    func testOversizedChunkKeepsOnlyItsNewestTail() {
        let buffer = RecentSampleBuffer(capacity: 3)

        buffer.append([1, 2])
        buffer.append([3, 4, 5, 6])

        XCTAssertEqual(buffer.drain(), [4, 5, 6])
    }

    func testClearResetsBufferedSamples() {
        let buffer = RecentSampleBuffer(capacity: 4)
        buffer.append([1, 2, 3])

        buffer.clear()

        XCTAssertEqual(buffer.drain(), [])
    }
}
