import XCTest
@testable import MeetingFlow

/// `RecentSampleBuffer` retains the newest N samples on the capture path. Its
/// append/drain were rewritten from per-sample modulo loops into bulk range
/// copies, so these tests check the rewrite against a naive reference model —
/// wrap-around index math is exactly where such a rewrite goes wrong, and a
/// mistake here corrupts audio rather than crashing.
final class RecentSampleBufferTests: XCTestCase {
    func testResumeSkipsDigitalSilenceButPreservesSoftOnsetAndEveryLaterSample() {
        let speech: [Float] = [0.0001, -0.0001, 0, 0.1, 0, 0]
        let audio = Array(repeating: Float(0), count: 24_000) + speech
        XCTAssertEqual(RecentSampleBuffer.resumeAudio(audio), Array(repeating: Float(0), count: 4_800) + speech)
        XCTAssertEqual(RecentSampleBuffer.resumeAudio(speech), speech)
        XCTAssertEqual(RecentSampleBuffer.resumeAudio([]), [])
        XCTAssertEqual(RecentSampleBuffer.resumeAudio(Array(repeating: 0, count: 24_000)).count, 4_800)
    }


    /// Obvious, slow, obviously-correct model of the same contract.
    private struct Reference {
        let capacity: Int
        private var samples: [Float] = []

        init(capacity: Int) { self.capacity = capacity }

        mutating func append(_ incoming: [Float]) {
            guard capacity > 0 else { return }
            samples.append(contentsOf: incoming)
            if samples.count > capacity {
                samples.removeFirst(samples.count - capacity)
            }
        }

        mutating func drain() -> [Float] {
            defer { samples.removeAll() }
            return samples
        }
    }

    // MARK: - Original coverage (preserved)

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

    // MARK: - Added with the bulk-copy rewrite

    func testAppendAndDrainPreservesOrder() {
        let buffer = RecentSampleBuffer(capacity: 8)
        buffer.append([1, 2, 3])
        XCTAssertEqual(buffer.drain(), [1, 2, 3])
    }

    func testDrainIsEmptyAfterDraining() {
        let buffer = RecentSampleBuffer(capacity: 8)
        buffer.append([1, 2, 3])
        _ = buffer.drain()
        XCTAssertEqual(buffer.drain(), [])
    }

    func testOverflowKeepsNewestSamples() {
        let buffer = RecentSampleBuffer(capacity: 4)
        buffer.append([1, 2, 3, 4, 5, 6])
        XCTAssertEqual(buffer.drain(), [3, 4, 5, 6])
    }

    /// The case the loop rewrite most easily breaks: writes that straddle the
    /// end of storage and wrap to the front.
    func testWrapAroundAcrossMultipleAppends() {
        let buffer = RecentSampleBuffer(capacity: 5)
        buffer.append([1, 2, 3])       // no wrap
        buffer.append([4, 5, 6, 7])    // wraps and evicts
        XCTAssertEqual(buffer.drain(), [3, 4, 5, 6, 7])
    }

    func testAppendExactlyCapacity() {
        let buffer = RecentSampleBuffer(capacity: 4)
        buffer.append([1, 2, 3, 4])
        XCTAssertEqual(buffer.drain(), [1, 2, 3, 4])
    }

    func testSingleAppendLargerThanCapacityKeepsTail() {
        let buffer = RecentSampleBuffer(capacity: 3)
        buffer.append([1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(buffer.drain(), [5, 6, 7])
    }

    func testZeroCapacityIsInert() {
        let buffer = RecentSampleBuffer(capacity: 0)
        buffer.append([1, 2, 3])
        XCTAssertEqual(buffer.drain(), [])
    }

    /// Exhaustive differential test against the reference across every
    /// combination of capacity and append sizes that could straddle a wrap.
    func testMatchesReferenceAcrossAppendPatterns() {
        for capacity in 1...9 {
            for chunk in 1...7 {
                let buffer = RecentSampleBuffer(capacity: capacity)
                var reference = Reference(capacity: capacity)
                var next: Float = 0

                for _ in 0..<6 {
                    let incoming = (0..<chunk).map { _ -> Float in next += 1; return next }
                    buffer.append(incoming)
                    reference.append(incoming)
                }

                XCTAssertEqual(
                    buffer.drain(), reference.drain(),
                    "capacity=\(capacity) chunk=\(chunk)"
                )
            }
        }
    }

    /// Interleaved drains must not desynchronize the read cursor.
    func testMatchesReferenceWithInterleavedDrains() {
        for capacity in 1...8 {
            let buffer = RecentSampleBuffer(capacity: capacity)
            var reference = Reference(capacity: capacity)
            var next: Float = 0

            for round in 0..<10 {
                let incoming = (0..<(round % 5 + 1)).map { _ -> Float in next += 1; return next }
                buffer.append(incoming)
                reference.append(incoming)

                if round % 3 == 2 {
                    XCTAssertEqual(buffer.drain(), reference.drain(), "capacity=\(capacity) round=\(round)")
                }
            }
            XCTAssertEqual(buffer.drain(), reference.drain(), "capacity=\(capacity) final")
        }
    }

    func testRealisticChunkSizeRetainsNewestWindow() {
        // 30s at 16kHz, fed 4800 samples at a time — the production shape.
        let capacity = 480_000
        let buffer = RecentSampleBuffer(capacity: capacity)
        var next: Float = 0
        for _ in 0..<120 {
            let chunk = (0..<4_800).map { _ -> Float in next += 1; return next }
            buffer.append(chunk)
        }
        let drained = buffer.drain()
        XCTAssertEqual(drained.count, capacity)
        XCTAssertEqual(drained.last, next)
        XCTAssertEqual(drained.first, next - Float(capacity) + 1)
    }
}
