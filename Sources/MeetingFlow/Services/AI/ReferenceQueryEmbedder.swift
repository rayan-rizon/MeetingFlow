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
    private init() {}

    /// The longest an answer waits for its question's vector.
    static let answerDeadline: Duration = .milliseconds(300)
    /// The proxy's query limit.
    private static let maxQueryCharacters = 1_000
    private static let capacity = 64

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
        return await withTaskGroup(of: String?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: deadline)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Clears vectors for a new meeting or account.
    func reset() {
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
        vectors.removeAll()
        recency.removeAll()
    }

    private func task(for query: String) -> Task<String?, Never>? {
        let key = Self.key(query)
        guard !key.isEmpty, ReferenceDocumentStore.shared.isSemanticallyIndexed else { return nil }
        if let running = inFlight[key] { return running }
        let text = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxQueryCharacters))
        let task = Task<String?, Never> { [weak self] in
            let started = ContinuousClock.now
            let vector = try? await GeminiAPIClient.shared.generateEmbeddings([text], as: .query).first
            let milliseconds = Int((ContinuousClock.now - started) / .milliseconds(1))
            AppLogger.ai.info("RETRIEVAL query-vector ok=\(vector != nil, privacy: .public) ms=\(milliseconds, privacy: .public)")
            await MainActor.run { self?.store(vector, for: key) }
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
