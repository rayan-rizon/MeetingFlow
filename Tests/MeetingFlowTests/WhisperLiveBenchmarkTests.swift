import AVFoundation
import XCTest
@testable import MeetingFlow

/// Opt-in, real-audio latency check for the exact on-device engine shipped by
/// the app. It stays out of ordinary CI because loading the model is expensive.
///
/// Run with:
/// `MEETINGFLOW_WHISPER_BENCHMARK_AUDIO=/path/to/16k-mono.wav swift test --filter WhisperLiveBenchmarkTests`
final class WhisperLiveBenchmarkTests: XCTestCase {

    @MainActor
    func testRollingWhisperWindowsKeepLiveCaptionsAdvancing() async throws {
        guard let path = ProcessInfo.processInfo.environment["MEETINGFLOW_WHISPER_BENCHMARK_AUDIO"],
              !path.isEmpty else {
            throw XCTSkip("Set MEETINGFLOW_WHISPER_BENCHMARK_AUDIO to a synthetic 16kHz mono WAV of at least 18 seconds.")
        }
        let samples = try readMono16kSamples(from: URL(fileURLWithPath: path))
        let rate = Int(AppConfig.audioSampleRate)
        guard samples.count >= rate * 18 else { throw XCTSkip("Rolling-window fixture must be at least 18 seconds.") }

        // A benchmark must reuse cached models without the fresh-install cache
        // cleanup. Restore its preference when this opt-in test finishes.
        let defaults = UserDefaults.standard
        let previousCacheReset = defaults.object(forKey: "whisper_cache_reset_v3")
        defaults.set(true, forKey: "whisper_cache_reset_v3")
        defer {
            if let previousCacheReset { defaults.set(previousCacheReset, forKey: "whisper_cache_reset_v3") }
            else { defaults.removeObject(forKey: "whisper_cache_reset_v3") }
        }
        let model = WhisperModelSize(rawValue: ProcessInfo.processInfo.environment["MEETINGFLOW_WHISPER_BENCHMARK_MODEL"] ?? "base") ?? .base
        try await WhisperEngine.shared.loadModel(model)
        await WhisperEngine.shared.warmup()

        let presence = LiveTranscriptPresence()
        let startedAt = Date()
        var lateUpdates = 0
        var previousCaption = ""
        for end in stride(from: rate * 3, through: min(samples.count, rate * 24), by: rate) {
            let start = max(0, end - Int(AppConfig.maxPartialAudioSeconds) * rate)
            let result = try await WhisperEngine.shared.transcribe(
                Array(samples[start..<end]), isFinal: false, lane: .systemAudio
            )
            presence.update(.speaker, hasActivity: true, text: result.text, turnStartedAt: startedAt)
            let caption = presence.speaker.text
            if end > rate * 8, caption.count > previousCaption.count { lateUpdates += 1 }
            print("Rolling Whisper: audio=\(end / rate)s hypothesis=\(result.text.count) chars visible=\(caption.count) chars")
            previousCaption = caption
        }
        XCTAssertGreaterThanOrEqual(lateUpdates, 3, "Live captions must keep growing after the audio window starts sliding")
        XCTAssertFalse(presence.speaker.text.isEmpty)
    }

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
