import Foundation

/// The recognizers a segment can go to. Injected, so the fallback chain is
/// tested without a model, a socket or an upload.
struct SegmentRecognizers {
    var batch: @Sendable (_ samples: [Float], _ isFinal: Bool) async throws -> TranscriptionResult
    var whisper: (_ samples: [Float], _ isFinal: Bool, _ source: AudioSource) async throws -> TranscriptionResult
    var loadWhisper: () async throws -> Void
}

/// What the transcriber asks of the running service.
@MainActor
protocol SegmentTranscriptionHost: AnyObject {
    func selectedEngine(for source: AudioSource) -> TranscriptionEngine
    func beginCloudRequest(for source: AudioSource)
    func endCloudRequest(for source: AudioSource)
}

/// Turns one segment of audio into text: picks the engine, falls back when a
/// socket is down, and skips audio not worth a cloud request.
///
/// Local Whisper is explicitly sold and labelled as on-device, free, and
/// private, so it never uploads a final for a cloud rescue: users who want
/// Nova's cloud accuracy choose Nova directly.
@MainActor
struct SegmentTranscriber {
    private weak var host: (any SegmentTranscriptionHost)?
    private let recognizers: SegmentRecognizers

    init(host: any SegmentTranscriptionHost, recognizers: SegmentRecognizers) {
        self.host = host
        self.recognizers = recognizers
    }

    /// Nil when the audio is not worth a request or came back empty.
    func transcribe(
        samples: [Float],
        isFinal: Bool,
        source: AudioSource,
        durationSeconds: Double
    ) async throws -> TranscriptionEnvelope? {
        guard let host else { return nil }
        let engine = host.selectedEngine(for: source)

        AppLogger.stt.info("⚙️ Selected Engine: \(engine.rawValue)")

        switch engine {
        case .nova3:
            return try await batchEnvelope(
                samples: samples,
                durationSeconds: durationSeconds,
                source: source,
                isFinal: isFinal
            )

        case .deepgramFlux, .soniox, .assemblyAI, .assemblyAIEnglish:
            // Live engines never reach this path while their socket is up:
            // transcripts arrive as turn events, not as replies to a per-segment
            // request. Getting here means the socket dropped mid-meeting, so the
            // batch engine covers the segment rather than losing it.
            AppLogger.stt.warning("⚡ \(engine.displayName, privacy: .public) socket down — transcribing this segment via batch")
            return try await batchEnvelope(
                samples: samples,
                durationSeconds: durationSeconds,
                source: source,
                isFinal: isFinal
            )

        case .whisper:
            try await recognizers.loadWhisper()
            let result = try await recognizers.whisper(samples, isFinal, source)
            return TranscriptionEnvelope(result: result, engine: .whisper)
        }
    }

    private func batchEnvelope(
        samples: [Float],
        durationSeconds: Double,
        source: AudioSource,
        isFinal: Bool
    ) async throws -> TranscriptionEnvelope? {
        let rms = STTService.computeRMS(.init(samples: samples))
        guard STTService.shouldRequestCloudTranscription(.init(
            durationSeconds: durationSeconds,
            rms: rms,
            isFinal: isFinal
        )) else {
            return nil
        }

        host?.beginCloudRequest(for: source)
        defer { host?.endCloudRequest(for: source) }

        do {
            let result = try await recognizers.batch(samples, isFinal)
            let envelope = TranscriptionEnvelope(result: result, engine: .nova3)
            return envelope.isUsable ? envelope : nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            AppLogger.stt.warning("☁️ Nova online transcription failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }
}
