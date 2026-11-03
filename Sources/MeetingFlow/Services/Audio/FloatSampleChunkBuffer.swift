import Foundation

/// Queue-confined float sample buffer that emits fixed-size audio chunks without
/// repeatedly removing from the front of an array on every chunk.
final class FloatSampleChunkBuffer {
    private let chunkSize: Int
    private var storage: [Float] = []
    private var readIndex: Int = 0

    init(chunkSize: Int) {
        self.chunkSize = chunkSize
    }

    func append(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        storage.append(contentsOf: samples)
    }

    func drainChunks() -> [[Float]] {
        guard availableSampleCount >= chunkSize else { return [] }

        var chunks: [[Float]] = []
        chunks.reserveCapacity(max(1, availableSampleCount / chunkSize))

        while availableSampleCount >= chunkSize {
            let endIndex = readIndex + chunkSize
            chunks.append(Array(storage[readIndex..<endIndex]))
            readIndex = endIndex
        }

        compactIfNeeded()
        return chunks
    }

    func clear() {
        storage.removeAll(keepingCapacity: true)
        readIndex = 0
    }

    var sampleCount: Int { availableSampleCount }

    private var availableSampleCount: Int {
        storage.count - readIndex
    }

    private func compactIfNeeded() {
        guard readIndex > 0 else { return }

        // Compact infrequently so the hot path avoids repeated front-removal copies.
        if readIndex >= max(chunkSize * 4, storage.count / 2) {
            storage.removeFirst(readIndex)
            readIndex = 0
        }
    }
}
