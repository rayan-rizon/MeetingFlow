import Foundation

/// Capture sample time is independent of when a queue delivers the chunk.
enum AudioChunkTiming {
    nonisolated static func endTime(inputEnd: Date, remainingSamples: Int, laterChunkSamples: Int) -> Date {
        inputEnd.addingTimeInterval(-Double(remainingSamples + laterChunkSamples) / 16_000)
    }

    nonisolated static func hostEnd(
        startSeconds: Double, hostNow: Double, wallNow: Date, duration: Double
    ) -> Date? {
        guard startSeconds.isFinite, hostNow.isFinite, duration.isFinite, duration >= 0,
              abs(startSeconds - hostNow) < 5 else { return nil }
        return wallNow.addingTimeInterval(startSeconds - hostNow + duration)
    }
}
