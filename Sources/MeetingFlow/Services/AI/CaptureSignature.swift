import CoreGraphics
import Foundation
import ImageIO

// MARK: - CaptureSignature

/// A perceptual fingerprint of a screen capture, used to recognise that the
/// user captured a window that has not visibly changed.
///
/// # Why not hash the image
///
/// The first version of the capture cache hashed the JPEG bytes. Live testing
/// killed it immediately: capturing an untouched TextEdit window twice produced
/// two different hashes and two billed vision requests, because the text caret
/// blinks and the window redraws. An exact hash of the pixels is an exact hash
/// of the noise.
///
/// The second version downsampled to 16×16 greyscale and quantised to 4 bits
/// before hashing. That is better but still wrong in a way that is worse than
/// being wrong consistently: quantisation has *boundaries*, so a pixel sitting
/// at 0x8F rather than 0x90 still flips the key. Cache hits would have been
/// intermittent and unexplainable.
///
/// # What this does instead
///
/// A difference hash. The image is reduced to a 9×8 grey grid and each pixel is
/// compared with its right-hand neighbour, giving 64 bits that encode *relative*
/// gradients rather than absolute levels. Two captures match when their hashes
/// differ by at most ``matchThreshold`` bits.
///
/// The threshold is what makes this robust where quantisation was not: a bit
/// only flips when two adjacent cells are near-equal, and a handful of such
/// flips is expected between two renders of the same screen. Genuinely different
/// screens differ in far more bits than the threshold — see the tests, which
/// pin both sides of that gap rather than trusting the claim.
struct CaptureSignature: Equatable {

    /// Difference-hash bits, row-major, packed into 64-bit words.
    ///
    /// An array rather than a single `UInt64` because the grid needs to be finer
    /// than 64 bits allows — see ``gridWidth``.
    let words: [UInt64]

    /// Grid the hash is computed over: 17 columns gives 16 comparisons per row,
    /// 16 rows, so 256 bits.
    ///
    /// 9×8 was tried first and is not good enough for the screens this app
    /// actually sees. On a document, the meaningful difference between two
    /// screens is the length of lines of text; at 9 columns each cell spans
    /// ~140px of a capture, so two documents with quite different line lengths
    /// produced the *same* hash. That is the dangerous direction of error — it
    /// serves a stale reading for a screen that changed — and the tests pin it.
    static let gridWidth = 17
    static let gridHeight = 16

    /// Intermediate size the capture is reduced to before the grid.
    ///
    /// Going straight from a 2560px capture to 17 pixels aliases badly — whether
    /// a caret lands on a sampled row becomes luck. ImageIO downsamples to this
    /// first, which area-averages properly, and the grid is taken from that.
    static let thumbnailMaxPixelSize = 128

    /// How many of the 256 bits may differ and still count as the same screen.
    ///
    /// Picked from measurement, not from proportion: see
    /// `CaptureSignatureTests.testThereIsAWideGapBetweenRedrawNoiseAndRealChange`,
    /// which asserts both populations and the gap between them, so narrowing
    /// that gap fails a test rather than showing up as a stale answer mid-call.
    static let matchThreshold = 4

    // MARK: - Construction

    /// Fingerprint of a base64-encoded JPEG capture, or nil if it cannot be
    /// decoded — in which case the caller must skip the cache rather than risk
    /// a wrong hit.
    init?(base64JPEG: String) {
        guard let data = Data(base64Encoded: base64JPEG),
              let samples = Self.grayGrid(from: data)
        else { return nil }
        self.init(grayGrid: samples)
    }

    /// Fingerprint a captured image before JPEG encoding. This avoids decoding
    /// the base64 payload immediately after the capture pipeline just encoded it.
    init?(image: CGImage) {
        guard let samples = Self.grayGrid(from: image) else { return nil }
        self.init(grayGrid: samples)
    }

    /// Fingerprint of an already-reduced grid. Row-major,
    /// ``gridWidth`` × ``gridHeight`` grey samples.
    init(grayGrid samples: [UInt8]) {
        precondition(
            samples.count == Self.gridWidth * Self.gridHeight,
            "expected a \(Self.gridWidth)x\(Self.gridHeight) grid"
        )

        var words: [UInt64] = []
        var current: UInt64 = 0
        var filled = 0

        for row in 0..<Self.gridHeight {
            for column in 0..<(Self.gridWidth - 1) {
                let left = samples[row * Self.gridWidth + column]
                let right = samples[row * Self.gridWidth + column + 1]
                current = (current << 1) | (left > right ? 1 : 0)
                filled += 1
                if filled == 64 {
                    words.append(current)
                    current = 0
                    filled = 0
                }
            }
        }
        if filled > 0 { words.append(current << (64 - filled)) }
        self.words = words
    }

    /// Total number of comparison bits in a fingerprint.
    static var bitCount: Int { gridHeight * (gridWidth - 1) }

    // MARK: - Comparison

    /// Number of bits that differ between two fingerprints.
    func distance(to other: CaptureSignature) -> Int {
        zip(words, other.words).reduce(0) { $0 + ($1.0 ^ $1.1).nonzeroBitCount }
    }

    /// Whether both captures show the same screen, allowing for redraw noise.
    func matches(_ other: CaptureSignature) -> Bool {
        distance(to: other) <= Self.matchThreshold
    }

    // MARK: - Pixel reduction

    /// Decode, downsample, and reduce a capture to a grey grid.
    private static func grayGrid(from data: Data) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }

        // Two-stage reduction: ImageIO area-averages down to a small thumbnail,
        // then the grid is drawn from that. One stage would alias.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let reduced = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
        guard let reduced else { return nil }

        return grayGrid(from: reduced)
    }

    /// Draw an image into the grey grid the hash is computed over.
    static func grayGrid(from image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: gridWidth * gridHeight)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: gridWidth,
                height: gridHeight,
                bitsPerComponent: 8,
                bytesPerRow: gridWidth,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }

            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: gridWidth, height: gridHeight))
            return true
        }
        return drawn ? pixels : nil
    }
}


// MARK: - CaptureReadingCache

/// Remembers what the model read off each screen this session, so capturing a
/// window that has not changed does not pay for a second vision request.
///
/// # Why there is a time limit as well as a similarity test
///
/// A perceptual hash cannot see everything that matters. The changes this app
/// most needs to notice are often visually tiny — one figure in a table going
/// from 14 to 12 occupies a fraction of one grid cell, and no threshold small
/// enough to be useful will reliably catch it. Similarity alone would therefore
/// let the panel show a reading of numbers that are no longer on screen, which
/// is a far worse outcome than paying for the request.
///
/// So a hit also has to be *recent*. That matches what the cache is actually
/// for: the user pressing the hotkey twice, or re-capturing because the panel
/// was not where they were looking. Over those few seconds the screen really
/// has not changed. Past the window the reading is re-taken, which bounds how
/// stale anything on screen can be to ``maxAge``.
struct CaptureReadingCache {

    /// Longest a reading may be reused. Comfortably covers a double-press or a
    /// re-capture, and nothing longer.
    static let maxAge: TimeInterval = 90

    /// Most readings retained. Captures are rate-limited by the plan cooldown,
    /// so this is a memory backstop; it also bounds the lookup scan.
    static let limit = 24

    private struct Entry {
        let signature: CaptureSignature
        let analysis: ScreenAnalysis
        let readAt: Date
    }

    private var entries: [Entry] = []

    /// The most recent reading of this screen, if one is both similar enough
    /// and recent enough to trust.
    ///
    /// Searched newest-first: if a screen changed and changed back, the latest
    /// reading is the right one to reuse.
    func reading(for signature: CaptureSignature, now: Date = Date()) -> ScreenAnalysis? {
        entries.last {
            $0.signature.matches(signature)
                && now.timeIntervalSince($0.readAt) <= Self.maxAge
                && now >= $0.readAt
        }?.analysis
    }

    mutating func store(_ analysis: ScreenAnalysis, for signature: CaptureSignature, now: Date = Date()) {
        entries.append(Entry(signature: signature, analysis: analysis, readAt: now))
        if entries.count > Self.limit {
            entries.removeFirst(entries.count - Self.limit)
        }
    }

    mutating func removeAll() {
        entries.removeAll()
    }

    var count: Int { entries.count }
}
