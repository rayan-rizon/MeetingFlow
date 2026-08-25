import AVFoundation
import XCTest
@testable import MeetingFlow

/// Opt-in, real-audio latency check for the exact on-device engine shipped by
/// the app. It stays out of ordinary CI because loading the model is expensive.
///
/// Run with:
/// `MEETINGFLOW_WHISPER_BENCHMARK_AUDIO=/path/to/16k-mono.wav swift test --filter WhisperLiveBenchmarkTests`
final class WhisperLiveBenchmarkTests: XCTestCase {

    func testWarmWhisperLatencyOnRealAudio() async throws {
        guard let rawPath = ProcessInfo.processInfo.environment["MEETINGFLOW_WHISPER_BENCHMARK_AUDIO"],
              !rawPath.isEmpty else {
            throw XCTSkip("Set MEETINGFLOW_WHISPER_BENCHMARK_AUDIO to a 16kHz mono WAV fixture.")
        }

        let model = WhisperModelSize(
            rawValue: ProcessInfo.processInfo.environment["MEETINGFLOW_WHISPER_BENCHMARK_MODEL"] ?? "base.en"
        ) ?? .baseEn
        let audioLanguage = ProcessInfo.processInfo.environment["MEETINGFLOW_WHISPER_BENCHMARK_LANGUAGE"]
        let previousLanguage = UserDefaults.standard.string(forKey: "onboardingMeetingAudioLanguage")
        if let audioLanguage {
            UserDefaults.standard.set(audioLanguage, forKey: "onboardingMeetingAudioLanguage")
        }
        defer {
            if let previousLanguage {
                UserDefaults.standard.set(previousLanguage, forKey: "onboardingMeetingAudioLanguage")
            } else {
                UserDefaults.standard.removeObject(forKey: "onboardingMeetingAudioLanguage")
            }
        }

        let samples = try readMono16kSamples(from: URL(fileURLWithPath: rawPath))
        try await WhisperEngine.shared.loadModel(model)
        await WhisperEngine.shared.warmup()

        let result = try await WhisperEngine.shared.transcribe(samples, isFinal: true, lane: .systemAudio)
        print("Whisper \(model.rawValue) live fixture: latency=\(result.latencyMs)ms text=\(result.text)")

        XCTAssertFalse(result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertLessThan(result.latencyMs, 3_000, "On-device final transcription is too slow for a live meeting")
    }

    private func readMono16kSamples(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.processingFormat.channelCount, 1, "Fixture must be mono")
        XCTAssertEqual(file.processingFormat.sampleRate, 16_000, accuracy: 1, "Fixture must be 16kHz")

        let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(file.length)
        )!
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else {
            throw NSError(domain: "WhisperLiveBenchmark", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Could not read floating-point samples"
            ])
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}
