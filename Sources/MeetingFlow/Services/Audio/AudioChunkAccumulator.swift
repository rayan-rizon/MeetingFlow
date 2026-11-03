import Foundation

// MARK: - AudioChunkAccumulator (thread-safe, non-actor)

/// Thread-safe accumulator that collects samples and publishes AudioChunks
/// via EventBus when enough samples are accumulated.
/// Isolated from @MainActor using its own serial queue.
final class AudioChunkAccumulator: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.meetingflow.systemaudio.accumulator")
    private let chunkBuffer = FloatSampleChunkBuffer(
        chunkSize: Int(AppConfig.audioSampleRate * AppConfig.audioChunkDuration)
    )
    private var publishedCount: Int = 0

    func append(samples: [Float], captureEnd: Date?) {
        queue.async { [self] in
            guard !samples.isEmpty else { return }
            #if DEBUG
            if DebugAudioReplay.isActive { return }
            #endif
            // Feed render at the native callback cadence. Waiting for a full
            // STT chunk leaves independently phased microphone chunks without
            // their playback reference when they reach the AEC worker.
            MeetingEchoFrontEnd.shared.render(AudioChunk(samples: samples, captureEndTimestamp: captureEnd))
            chunkBuffer.append(samples)

            let chunks = chunkBuffer.drainChunks()
            for (index, chunkSamples) in chunks.enumerated() {
                publishedCount += 1

                let end = captureEnd.map {
                    AudioChunkTiming.endTime(inputEnd: $0, remainingSamples: chunkBuffer.sampleCount,
                                             laterChunkSamples: (chunks.count - index - 1) * chunkSamples.count)
                }
                let chunk = AudioChunk(samples: chunkSamples, captureEndTimestamp: end, echoReferenceProvided: true)
                let count = publishedCount // capture for logging

                EventBus.shared.publish(.systemAudioChunkReady(chunk))

                // Log periodically
                if count <= 3 || count % 100 == 0 {
                    AppLogger.audio.info("🔊 System audio chunk #\(count) published (\(chunkSamples.count) samples)")
                }
            }
        }
    }

    func reset() {
        queue.async { [self] in
            chunkBuffer.clear()
        }
    }
}
