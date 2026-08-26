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

    func append(_ incoming: [Float]) {
        guard capacity > 0, !incoming.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }

        if incoming.count >= capacity {
            storage.replaceSubrange(0..<capacity, with: incoming.suffix(capacity))
            startIndex = 0
            count = capacity
            return
        }

        for sample in incoming {
            let writeIndex = (startIndex + count) % capacity
            storage[writeIndex] = sample
            if count == capacity {
                startIndex = (startIndex + 1) % capacity
            } else {
                count += 1
            }
        }
    }

    func drain() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        guard count > 0 else { return [] }

        var drained: [Float] = []
        drained.reserveCapacity(count)
        for offset in 0..<count {
            drained.append(storage[(startIndex + offset) % capacity])
        }
        startIndex = 0
        count = 0
        return drained
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        startIndex = 0
        count = 0
    }
}
