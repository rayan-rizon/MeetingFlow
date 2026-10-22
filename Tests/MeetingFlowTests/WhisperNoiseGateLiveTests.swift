import AVFoundation
import WhisperKit
import XCTest
@testable import MeetingFlow

/// Opt-in check that the on-device model invents nothing from a quiet or noisy
/// microphone while real speech still comes through.
///
/// Run with comma-separated folders of 16kHz mono WAVs: `noise_*.wav` (room
/// noise, reversed or scrambled speech) must transcribe to nothing, in the live
/// caption and the final alike. Every other file must keep its words in at
/// least one of them — an empty final is recovered from the live caption.
/// `MEETINGFLOW_WHISPER_GATE_FIXTURES=/path/a,/path/b swift test --filter WhisperNoiseGateLiveTests`
final class WhisperNoiseGateLiveTests: XCTestCase {

    func testNoiseYieldsNothingWhileSpeechSurvives() async throws {
        guard let folders = ProcessInfo.processInfo.environment["MEETINGFLOW_WHISPER_GATE_FIXTURES"],
              !folders.isEmpty else {
            throw XCTSkip("Set MEETINGFLOW_WHISPER_GATE_FIXTURES to a folder of 16kHz mono WAVs.")
        }
        let model = WhisperModelSize(
            rawValue: ProcessInfo.processInfo.environment["MEETINGFLOW_WHISPER_BENCHMARK_MODEL"] ?? "base.en"
        ) ?? .baseEn

        let defaults = UserDefaults.standard
        let previousCacheReset = defaults.object(forKey: "whisper_cache_reset_v3")
        defaults.set(true, forKey: "whisper_cache_reset_v3")
        defer {
            if let previousCacheReset { defaults.set(previousCacheReset, forKey: "whisper_cache_reset_v3") }
            else { defaults.removeObject(forKey: "whisper_cache_reset_v3") }
        }
        try await WhisperEngine.shared.loadModel(model)

        let urls = try folders.split(separator: ",").flatMap { folder in
            try FileManager.default.contentsOfDirectory(atPath: String(folder))
                .filter { $0.hasSuffix(".wav") }
                .sorted()
                .map { URL(fileURLWithPath: String(folder)).appendingPathComponent($0) }
        }
        XCTAssertFalse(urls.isEmpty)

        for url in urls {
            let file = url.lastPathComponent
            let samples = try readMono16kSamples(from: url)
            var heard: [String] = []
            for isFinal in [false, true] {
                let result = try await WhisperEngine.shared.transcribe(samples, isFinal: isFinal, lane: .microphone)
                let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                print("WhisperGate \(file) \(isFinal ? "final" : "partial"): conf=\(String(format: "%.2f", result.confidence)) text=\"\(text)\"")
                if file.hasPrefix("noise_") {
                    XCTAssertTrue(text.isEmpty, "\(file) (\(isFinal ? "final" : "partial")) invented: \(text)")
                }
                if !text.isEmpty { heard.append(text) }
            }
            if !file.hasPrefix("noise_") {
                XCTAssertFalse(heard.isEmpty, "\(file) lost real speech")
            }
        }
    }

    private func readMono16kSamples(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.processingFormat.channelCount, 1, "Fixture must be mono")
        XCTAssertEqual(file.processingFormat.sampleRate, 16_000, accuracy: 1, "Fixture must be 16kHz")
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}
