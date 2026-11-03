import XCTest
@testable import MeetingFlow

/// Downsampling 48 kHz system audio to 16 kHz without band-limiting first folds
/// everything above 8 kHz back into the speech band. These tests pin the
/// anti-alias filter that prevents it.
final class SystemAudioResamplingTests: XCTestCase {

    func testCallbackRoundingDoesNotAccumulateClockDrift() {
        let converter = StreamingSystemAudioConverter()
        let count = (0..<300).reduce(0) { total, _ in
            total + converter.process(
                [Float](repeating: 0.1, count: 512), sourceRate: 48_000).count
        }
        XCTAssertLessThanOrEqual(abs(count - 51_200), 1)
    }

    private let sourceRate = 48_000.0
    private let targetRate = 16_000.0

    private func tone(frequency: Double, rate: Double, seconds: Double) -> [Float] {
        let count = Int(rate * seconds)
        return (0..<count).map { Float(sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    /// Peak absolute amplitude, ignoring the filter's settling edges.
    private func steadyStatePeak(_ samples: [Float]) -> Float {
        let margin = min(64, samples.count / 4)
        guard samples.count > 2 * margin else { return 0 }
        return samples[margin..<(samples.count - margin)].map(abs).max() ?? 0
    }

    func testToneAboveNewNyquistIsSuppressedInsteadOfFoldingBack() {
        // 11 kHz at 48 kHz would alias to |11000 - 16000| = 5 kHz — squarely in
        // the speech band — if it were decimated unfiltered.
        let input = tone(frequency: 11_000, rate: sourceRate, seconds: 0.25)
        let output = SystemAudioSampleConverter.normalizeTo16kMono(input, sourceSampleRate: sourceRate)

        XCTAssertFalse(output.isEmpty)
        XCTAssertLessThan(
            steadyStatePeak(output), 0.1,
            "Content above the target Nyquist must be attenuated, not aliased into the speech band."
        )
    }

    func testSpeechBandToneSurvivesResampling() {
        // 1 kHz is well inside the passband and must come through at full level.
        let input = tone(frequency: 1_000, rate: sourceRate, seconds: 0.25)
        let output = SystemAudioSampleConverter.normalizeTo16kMono(input, sourceSampleRate: sourceRate)

        XCTAssertGreaterThan(
            steadyStatePeak(output), 0.85,
            "The anti-alias filter must not attenuate the speech band it exists to protect."
        )
    }

    func testOutputLengthMatchesTheRateRatio() {
        let input = tone(frequency: 440, rate: sourceRate, seconds: 0.5)
        let output = SystemAudioSampleConverter.normalizeTo16kMono(input, sourceSampleRate: sourceRate)
        let expected = Int((Double(input.count) * targetRate / sourceRate).rounded())
        XCTAssertEqual(output.count, expected)
    }

    func testMatchingRateIsPassedThroughUntouched() {
        let input = tone(frequency: 440, rate: targetRate, seconds: 0.1)
        let output = SystemAudioSampleConverter.normalizeTo16kMono(input, sourceSampleRate: targetRate)
        XCTAssertEqual(output, input, "No resampling means no filtering — the samples must be unchanged.")
    }

    func testEmptyAndInvalidInputsAreHandled() {
        XCTAssertTrue(SystemAudioSampleConverter.normalizeTo16kMono([], sourceSampleRate: sourceRate).isEmpty)
        XCTAssertTrue(SystemAudioSampleConverter.normalizeTo16kMono([0.1, 0.2], sourceSampleRate: 0).isEmpty)
    }

    /// A buffer shorter than the FIR kernel cannot be filtered; it must still
    /// resample rather than returning nothing.
    func testShortBufferStillProducesOutput() {
        let input = tone(frequency: 440, rate: sourceRate, seconds: 0.0005)
        let output = SystemAudioSampleConverter.normalizeTo16kMono(input, sourceSampleRate: sourceRate)
        XCTAssertFalse(output.isEmpty)
    }
}
