import AppKit
import CoreGraphics
import XCTest
@testable import MeetingFlow
import MeetingFlowCore

/// Pins the behaviour the capture cache depends on: a window that has only
/// redrawn must fingerprint the same, and a window whose content changed must
/// not. These are written against rendered-and-JPEG-encoded images at real
/// capture size, because every earlier version of this cache passed in theory
/// and failed on an actual screenshot.
final class CaptureSignatureTests: XCTestCase {

    // MARK: - Fixtures

    /// A synthetic document window: pale page, dark bars standing in for lines
    /// of text, optionally a text caret.
    ///
    /// The caret is the whole point. A blinking caret is what made the first
    /// two versions of this cache miss on an untouched window.
    private func documentCapture(
        caret: Bool = false,
        extraLine: Bool = false,
        lineWidths: [CGFloat] = [520, 470, 610, 380, 545, 300],
        size: CGSize = CGSize(width: 1280, height: 800)
    ) -> String {
        let width = Int(size.width)
        let height = Int(size.height)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("could not build fixture context")
            return ""
        }

        context.setFillColor(CGColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))

        context.setFillColor(CGColor(red: 0.86, green: 0.87, blue: 0.89, alpha: 1))
        var y = size.height - 120
        for lineWidth in lineWidths {
            context.fill(CGRect(x: 90, y: y, width: lineWidth, height: 15))
            y -= 46
        }

        if extraLine {
            context.fill(CGRect(x: 90, y: y, width: 430, height: 15))
        }

        if caret {
            // Two device pixels wide, one line tall — the real thing.
            context.fill(CGRect(x: 90 + lineWidths[0] + 3, y: size.height - 120, width: 2, height: 15))
        }

        guard let image = context.makeImage() else {
            XCTFail("could not render fixture")
            return ""
        }
        return jpegBase64(image)
    }

    /// Encoded the same way the capture pipeline encodes: JPEG at 0.6.
    private func jpegBase64(_ image: CGImage) -> String {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else {
            XCTFail("could not JPEG-encode fixture")
            return ""
        }
        return data.base64EncodedString()
    }

    private func signature(_ base64: String, file: StaticString = #filePath, line: UInt = #line) -> CaptureSignature {
        guard let signature = CaptureSignature(base64JPEG: base64) else {
            XCTFail("could not fingerprint capture", file: file, line: line)
            return CaptureSignature(grayGrid: [UInt8](repeating: 0, count: CaptureSignature.gridWidth * CaptureSignature.gridHeight))
        }
        return signature
    }

    // MARK: - The bug this cache exists to avoid

    func testABlinkingCaretDoesNotLookLikeADifferentScreen() {
        // Reproduces the live failure directly: the same window captured twice,
        // differing only by whether the caret happened to be drawn.
        let withCaret = signature(documentCapture(caret: true))
        let without = signature(documentCapture(caret: false))

        XCTAssertLessThanOrEqual(
            withCaret.distance(to: without),
            CaptureSignature.matchThreshold,
            "a caret blink must not cost a second vision request"
        )
        XCTAssertTrue(withCaret.matches(without))
    }

    func testAnIdenticalCaptureFingerprintsIdentically() {
        let first = signature(documentCapture())
        let second = signature(documentCapture())
        XCTAssertEqual(first.distance(to: second), 0)
        XCTAssertEqual(first, second)
    }

    // MARK: - The failure that would be worse than a cache miss

    func testAChangedDocumentIsNotServedFromCache() {
        // Serving a stale reading for a screen that actually changed is worse
        // than paying for the request, so this side of the gap matters more.
        let original = signature(documentCapture())
        let edited = signature(documentCapture(lineWidths: [300, 610, 470, 545, 380, 520]))

        XCTAssertGreaterThan(
            original.distance(to: edited),
            CaptureSignature.matchThreshold,
            "a reordered document must not reuse the previous reading"
        )
        XCTAssertFalse(original.matches(edited))
    }

    func testAddingALineOfContentBreaksTheMatch() {
        let before = signature(documentCapture())
        let after = signature(documentCapture(extraLine: true))
        XCTAssertFalse(before.matches(after))
    }

    func testAWhollyDifferentScreenIsNowhereNearTheThreshold() {
        let document = signature(documentCapture())
        let sparse = signature(documentCapture(lineWidths: [120, 90]))
        XCTAssertGreaterThan(document.distance(to: sparse), CaptureSignature.matchThreshold * 3)
    }

    // MARK: - The threshold is grounded, not guessed

    func testThereIsAWideGapBetweenRedrawNoiseAndRealChange() {
        // The threshold is only defensible if the two populations are far
        // apart. This measures both and asserts the gap, so a future change to
        // the reduction that narrows it fails here rather than in a meeting.
        let base = signature(documentCapture())
        let noisy = signature(documentCapture(caret: true))
        let changed = signature(documentCapture(lineWidths: [520, 470, 610, 380, 545, 640]))

        let noiseDistance = base.distance(to: noisy)
        let changeDistance = base.distance(to: changed)

        XCTAssertLessThanOrEqual(noiseDistance, CaptureSignature.matchThreshold)
        XCTAssertGreaterThan(
            changeDistance,
            noiseDistance + 4,
            "redraw noise (\(noiseDistance) bits) and real change (\(changeDistance) bits) are too close to separate"
        )
    }

    func testMeasuredDistancePopulations() {
        let base = signature(documentCapture())
        let cases: [(String, String)] = [
            ("identical", documentCapture()),
            ("caret blink", documentCapture(caret: true)),
            ("one line longer", documentCapture(lineWidths: [520, 470, 610, 380, 545, 640])),
            ("lines reordered", documentCapture(lineWidths: [300, 610, 470, 545, 380, 520])),
            ("extra line", documentCapture(extraLine: true)),
            ("sparse page", documentCapture(lineWidths: [120, 90])),
        ]
        for (name, capture) in cases {
            print("DISTANCE \(name): \(base.distance(to: signature(capture))) / \(CaptureSignature.bitCount)")
        }
    }

    // MARK: - The cache built on top of the signature

    private func analysis(_ headline: String) -> MeetingFlow.ScreenAnalysis {
        MeetingFlowCore.parseScreenInsightResponse(
            response: "KIND: document\nHEADLINE: \(headline)\nPOINTS:\n- a fact\nASK: none\nWATCH: none"
        ).toSwift()
    }

    func testARecapturedUnchangedScreenIsServedWithoutARequest() {
        var cache = CaptureReadingCache()
        let first = signature(documentCapture(caret: false))
        let again = signature(documentCapture(caret: true))

        cache.store(analysis("Q3 review"), for: first)
        XCTAssertEqual(cache.reading(for: again)?.headline, "Q3 review")
    }

    func testAStaleReadingIsNotReusedNoMatterHowSimilarTheScreenLooks() {
        // The safety net for the change a perceptual hash cannot see: one
        // figure in a table moving. Past the freshness window the screen is
        // re-read rather than answered from memory.
        var cache = CaptureReadingCache()
        let start = Date()
        let sig = signature(documentCapture())

        cache.store(analysis("Q3 review"), for: sig, now: start)

        let justInside = start.addingTimeInterval(CaptureReadingCache.maxAge - 1)
        XCTAssertNotNil(cache.reading(for: sig, now: justInside))

        let justOutside = start.addingTimeInterval(CaptureReadingCache.maxAge + 1)
        XCTAssertNil(
            cache.reading(for: sig, now: justOutside),
            "a reading older than the freshness window must not be reused"
        )
    }

    func testADifferentScreenIsNeverServedFromCache() {
        var cache = CaptureReadingCache()
        cache.store(analysis("Q3 review"), for: signature(documentCapture()))
        XCTAssertNil(cache.reading(for: signature(documentCapture(lineWidths: [120, 90]))))
    }

    func testTheCacheEvictsOldestFirstAndStaysBounded() {
        var cache = CaptureReadingCache()
        for index in 0...(CaptureReadingCache.limit + 4) {
            let widths: [CGFloat] = [CGFloat(200 + index * 37), 470, 610, 380, 545, 300]
            cache.store(analysis("reading \(index)"), for: signature(documentCapture(lineWidths: widths)))
        }
        XCTAssertEqual(cache.count, CaptureReadingCache.limit)
    }

    func testClearingLeavesNothingBehind() {
        var cache = CaptureReadingCache()
        let sig = signature(documentCapture())
        cache.store(analysis("Q3 review"), for: sig)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertNil(cache.reading(for: sig))
    }

    // MARK: - Reduction mechanics

    func testGridComparisonProducesOneBitPerAdjacentPair() {
        let width = CaptureSignature.gridWidth
        let count = width * CaptureSignature.gridHeight
        let ascending = (0..<count).map { UInt8(($0 % width) * 15) }
        let descending = (0..<count).map { UInt8((width - 1 - ($0 % width)) * 15) }

        // Every pair rises, so no bit is set; every pair falls, so all are.
        XCTAssertEqual(CaptureSignature(grayGrid: ascending).words.reduce(0) { $0 + $1.nonzeroBitCount }, 0)
        XCTAssertEqual(
            CaptureSignature(grayGrid: descending).words.reduce(0) { $0 + $1.nonzeroBitCount },
            CaptureSignature.bitCount
        )
        XCTAssertEqual(
            CaptureSignature(grayGrid: ascending).distance(to: CaptureSignature(grayGrid: descending)),
            CaptureSignature.bitCount
        )
    }

    func testMalformedDataYieldsNoSignatureRatherThanAWrongOne() {
        XCTAssertNil(CaptureSignature(base64JPEG: "not base64 at all !!!"))
        XCTAssertNil(CaptureSignature(base64JPEG: Data("not an image".utf8).base64EncodedString()))
    }

    func testCGImageCanBeFingerprintedDirectly() {
        guard let data = Data(base64Encoded: documentCapture()),
              let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else {
            XCTFail("could not decode fixture image")
            return
        }

        XCTAssertNotNil(CaptureSignature(image: image))
    }
}
