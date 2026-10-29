#if DEBUG
import AppKit
import CoreText

/// `meetingflow://debug/vision-probe?dims=1280,2048`: how legible a dense
/// Retina code screen is to the live vision model at each upload size.
///
/// Renders known code (full of `l`/`1`, `O`/`0`, `{`/`(` look-alikes) the way a
/// 1440×900pt editor draws it at 2x, uploads it once per size through the real
/// proxy route, asks for a verbatim transcription and logs a `VISIONPROBE` line
/// with bytes, latency and how many lines came back exactly. Metered like any
/// capture read (about half a credit per size on the primary model); the
/// proxy's usage row holds the provider's counted input tokens.
@MainActor
enum VisionResolutionProbe {
    static func run(dimensions: [Int], width: Int = 2880, height: Int = 1800, points: CGFloat = 11) async {
        guard let screen = renderCodeScreen(width: width, height: height, points: points) else {
            AppLogger.ai.error("VISIONPROBE render failed")
            return
        }
        let truth = groundTruth.components(separatedBy: "\n")
        for dimension in dimensions {
            guard let base64 = ScreenCaptureService.encodeJPEGBase64(screen, maxDimension: dimension) else { continue }
            let metered = SubscriptionService.shared.beginMeteredAIRequest()
            let started = Date()
            do {
                let text = try await GeminiAPIClient.shared.generateVisionResponse(
                    prompt: "Transcribe every line of code in the image exactly, character for character, keeping each line's text. Output only the code: no fences, no commentary.",
                    imageBase64: base64,
                    temperature: 0,
                    maxOutputTokens: 2_048
                )
                let seconds = Date().timeIntervalSince(started)
                let score = Self.score(text, against: truth)
                for miss in score.misses.prefix(12) {
                    AppLogger.ai.info("VISIONPROBE dim=\(dimension, privacy: .public) want «\(miss.want, privacy: .public)» got «\(miss.got, privacy: .public)»")
                }
                AppLogger.ai.info("VISIONPROBE dim=\(dimension, privacy: .public) screen=\(width, privacy: .public)x\(height, privacy: .public)@\(Int(points), privacy: .public)pt bytes=\(base64.count * 3 / 4, privacy: .public) seconds=\(String(format: "%.2f", seconds), privacy: .public) exactLines=\(score.exact, privacy: .public)/\(truth.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count, privacy: .public) charErrors=\(score.edits, privacy: .public)")
            } catch {
                AppLogger.ai.error("VISIONPROBE dim=\(dimension, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
            SubscriptionService.shared.finishMeteredAIRequest(metered)
        }
    }

    /// Exact lines, and character edits summed over lines. Each expected line
    /// is compared with the closest transcribed line, so one skipped line does
    /// not count every later line as wrong.
    static func score(_ transcript: String, against truth: [String]) -> (exact: Int, edits: Int, misses: [(want: String, got: String)]) {
        let got = transcript
            .replacingOccurrences(of: "```swift", with: "")
            .replacingOccurrences(of: "```", with: "")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let want = truth.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var exact = 0
        var edits = 0
        var misses: [(want: String, got: String)] = []
        for (index, line) in want.enumerated() {
            let nearby = got[max(0, index - 3)..<min(got.count, index + 4)]
            let best = nearby.min { editDistance(Array($0), Array(line)) < editDistance(Array($1), Array(line)) } ?? ""
            let distance = editDistance(Array(best), Array(line))
            if distance == 0 { exact += 1 } else { misses.append((line, best)) }
            edits += distance
        }
        return (exact, edits, misses)
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// A full-screen editor at 2x: 2880×1800 is a 1440×900pt display, 3456×2234
    /// a 16-inch MacBook Pro. Menlo at the given point size.
    private static func renderCodeScreen(width: Int, height: Int, points: CGFloat) -> CGImage? {
        let scale: CGFloat = 2
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = NSFont(name: "Menlo", size: points * scale) ?? NSFont.monospacedSystemFont(ofSize: points * scale, weight: .regular)
        let lineHeight: CGFloat = (points + 4) * scale
        var y = CGFloat(height) - 24 * scale
        for line in groundTruth.components(separatedBy: "\n") {
            let attributed = NSAttributedString(string: line, attributes: [
                .font: font, .foregroundColor: NSColor(calibratedRed: 0.85, green: 0.86, blue: 0.88, alpha: 1)])
            context.textPosition = CGPoint(x: 64 * scale, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            y -= lineHeight
        }
        return context.makeImage()
    }

    static let groundTruth = """
    import Foundation

    struct IntervalMerger {
        let l1Limit = 10_001
        var O0Count: Int = 0

        func merge(_ intervals: [[Int]]) -> [[Int]] {
            guard intervals.count > 1 else { return intervals }
            let sorted = intervals.sorted { $0[0] < $1[0] }
            var result: [[Int]] = [sorted[0]]
            for interval in sorted.dropFirst() {
                if interval[0] <= result[result.count - 1][1] {
                    result[result.count - 1][1] = max(result[result.count - 1][1], interval[1]);
                } else {
                    result.append(interval)
                }
            }
            return result
        }

        func il1Il1(_ values: [Int], k: Int) -> Int {
            var lo = 0, hi = values.count - 1, l = 1, I = 0
            while lo <= hi {
                let mid = lo + (hi - lo) / 2
                if values[mid] == k { return mid }
                if values[mid] < k { lo = mid + 1 } else { hi = mid - 1 }
                l += I; I = l % 7
            }
            return -(lo + 1) ^ 0x1F
        }

        func parse(_ s: String) -> [String: [Int]] {
            var map: [String: [Int]] = [:]
            for (i, ch) in s.enumerated() where ch != "(" && ch != "{" {
                map[String(ch), default: []].append(i * 10 + O0Count)
            }
            return map.filter { !$0.value.isEmpty && $0.key != "l" }
        }

        func checksum(_ bytes: [UInt8]) -> UInt32 {
            var a: UInt32 = 1, b: UInt32 = 0
            for byte in bytes {
                a = (a &+ UInt32(byte)) % 65_521
                b = (b &+ a) % 65_521
            }
            return (b << 16) | a
        }

        func window(_ xs: [Int], size w: Int) -> [Int] {
            guard w > 0, xs.count >= w else { return [] }
            var out = [Int](), sum = xs[0..<w].reduce(0, +)
            out.append(sum)
            for i in w..<xs.count { sum += xs[i] - xs[i - w]; out.append(sum) }
            return out
        }
    }

    let merger = IntervalMerger()
    print(merger.merge([[1, 3], [2, 6], [8, 10], [15, 18]]))
    print(merger.il1Il1([1, 3, 5, 7, 9, 11], k: 7), merger.checksum(Array("Wikipedia".utf8)))
    print(merger.window([1, 0, 1, 1, 0, 1, 1, 1], size: 3), merger.parse("{l(1)O0}"))
    """
}
#endif
