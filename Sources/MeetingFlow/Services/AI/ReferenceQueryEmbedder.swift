import Foundation

/// The question side of reference-document search: one embedding per question,
/// fetched while Jev decides whether to answer, read synchronously when the
/// prompt is built.
///
/// The embedding round trip is ~1 s from Dhaka (p50 ~750 ms Singapore →
/// OpenRouter → Voyage), about as long as the Jev decision it runs beside
/// (p50 0.78 s). An answer waits at most `answerDeadline` beyond that for it,
/// then ranks by words alone; a late vector is still cached for regenerations
/// and alternatives of the same question.
@MainActor
final class ReferenceQueryEmbedder {
    static let shared = ReferenceQueryEmbedder()
    private let isIndexed: @MainActor () -> Bool
    private let embed: @MainActor (String) async -> String?

    init(
        isIndexed: @escaping @MainActor () -> Bool = { ReferenceDocumentStore.shared.isSemanticallyIndexed },
        embed: @escaping @MainActor (String) async -> String? = {
            try? await AIProxyClient.shared.generateEmbeddings([$0], as: .query).first
        }
    ) {
        self.isIndexed = isIndexed
        self.embed = embed
    }

    /// The longest an answer waits for its question's vector.
    static let answerDeadline: Duration = .milliseconds(300)
    /// The proxy's query limit.
    private static let maxQueryCharacters = 1_000
    private static let capacity = 64

    private var session = UUID()
    private var vectors: [String: String] = [:]
    private var recency: [String] = []
    private var inFlight: [String: Task<String?, Never>] = [:]

    /// Starts embedding `query` unless it is cached or already on its way.
    func prefetch(_ query: String) {
        _ = task(for: query)
    }

    /// The vector for `query` if it has already arrived.
    func cachedVector(for query: String) -> String? {
        vectors[Self.key(query)]
    }

    /// The vector for `query`, waiting at most `deadline` for it.
    func vector(for query: String, waitingUpTo deadline: Duration = answerDeadline) async -> String? {
        if let cached = cachedVector(for: query) { return cached }
        guard let task = task(for: query) else { return nil }
        // An AsyncStream finishes without joining its producer tasks. A task
        // group would wait for task.value even after cancelling that child.
        let (stream, continuation) = AsyncStream<String?>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observer = Task {
            continuation.yield(await task.value)
            continuation.finish()
        }
        let timer = Task {
            do { try await Task.sleep(for: deadline) } catch { return }
            continuation.yield(nil)
            continuation.finish()
        }
        defer {
            observer.cancel()
            timer.cancel()
            continuation.finish()
        }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next() ?? nil
    }

    /// Clears vectors for a new meeting or account.
    func reset() {
        session = UUID()
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
        vectors.removeAll()
        recency.removeAll()
    }

    private func task(for query: String) -> Task<String?, Never>? {
        let key = Self.key(query)
        guard !key.isEmpty, vectors[key] == nil, isIndexed() else { return nil }
        if let running = inFlight[key] { return running }
        let text = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxQueryCharacters))
        let session = self.session
        let embed = self.embed
        let task = Task<String?, Never> { [weak self] in
            let started = ContinuousClock.now
            let vector = await embed(text)
            let milliseconds = Int((ContinuousClock.now - started) / .milliseconds(1))
            AppLogger.ai.info("RETRIEVAL query-vector ok=\(vector != nil, privacy: .public) ms=\(milliseconds, privacy: .public)")
            guard !Task.isCancelled, self?.session == session else { return nil }
            self?.store(vector, for: key)
            return vector
        }
        inFlight[key] = task
        return task
    }

    private func store(_ vector: String?, for key: String) {
        inFlight[key] = nil
        guard let vector else { return }
        vectors[key] = vector
        recency.removeAll { $0 == key }
        recency.append(key)
        if recency.count > Self.capacity {
            vectors[recency.removeFirst()] = nil
        }
    }

    /// Same question, same vector: case and spacing do not change the meaning.
    private static func key(_ query: String) -> String {
        query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
