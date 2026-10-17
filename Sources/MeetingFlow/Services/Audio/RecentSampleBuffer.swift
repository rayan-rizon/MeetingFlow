import Foundation

/// Lock-protected circular buffer retaining only the newest fixed number of
/// samples. Appends never shift the retained audio, keeping work bounded on the
/// real-time capture path.
final class RecentSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var storage: [Float]
    private var startIndex = 0
    private var count = 0

    init(capacity: Int) {
        self.capacity = max(0, capacity)
        self.storage = Array(repeating: 0, count: max(0, capacity))
    }

    /// Append a capture buffer, dropping the oldest samples if it overflows.
    ///
    /// Written as at most two contiguous range copies rather than a per-sample
    /// loop. The loop form ran one modulo, one bounds-checked store and one
    /// branch for every sample — 4,800 of them per chunk, several times a second
    /// — and all of it inside the lock, on the capture path. A ring buffer only
    /// ever needs two copies: up to the end of the storage, then the wrap.
    func append(_ incoming: [Float]) {
        guard capacity > 0, !incoming.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }

        if incoming.count >= capacity {
            storage.replaceSubrange(0..<capacity, with: incoming.suffix(capacity))
            startIndex = 0
            count = capacity
            return
        }

        let writeStart = (startIndex + count) % capacity
        let firstRun = min(incoming.count, capacity - writeStart)

        storage.replaceSubrange(
            writeStart..<(writeStart + firstRun),
            with: incoming[0..<firstRun]
        )
        if firstRun < incoming.count {
            storage.replaceSubrange(
                0..<(incoming.count - firstRun),
                with: incoming[firstRun...]
            )
        }

        // Overwriting the oldest samples pushes the read cursor forward by
        // exactly the amount that overflowed.
        let overflow = max(0, count + incoming.count - capacity)
        startIndex = (startIndex + overflow) % capacity
        count = min(count + incoming.count, capacity)
    }

    /// Take everything retained, oldest first, and reset.
    ///
    /// Two range reads for the same reason `append` uses two range writes.
    func drain() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        guard count > 0 else { return [] }

        let firstRun = min(count, capacity - startIndex)
        var drained = Array(storage[startIndex..<(startIndex + firstRun)])
        if firstRun < count {
            drained.append(contentsOf: storage[0..<(count - firstRun)])
        }

        startIndex = 0
        count = 0
        return drained
    }

    /// The resume ring mostly contains idle digital silence. Keep 300 ms before
    /// the first non-silent sample, and all following audio, including pauses.
    /// This is deliberately far below speech VAD: quiet consonants must survive.
    static func resumeAudio(_ samples: [Float], leadInSamples: Int = 4_800) -> [Float] {
        let firstAudio = samples.firstIndex { !($0.isFinite && abs($0) <= 0.00001) } ?? samples.count
        let start = max(0, firstAudio - max(0, leadInSamples))
        return start == 0 ? samples : Array(samples[start...])
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        startIndex = 0
        count = 0
    }
}
