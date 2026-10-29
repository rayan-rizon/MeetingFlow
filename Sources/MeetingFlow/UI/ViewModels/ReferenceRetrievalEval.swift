#if DEBUG && canImport(MeetingFlowCore)
import Foundation
import MeetingFlowCore

/// `meetingflow://debug/reference-eval?file=bench-hard.json`: the retrieval
/// benchmark (`scripts/retrieval-eval/bench-*.json`, copied to
/// Downloads/MeetingFlow Snapshots) run end to end — chunks indexed through
/// the real `openrouter_embed` route, every question embedded the way a live
/// answer does, ranked by the shared core both by words alone and hybrid.
///
/// Builds its own library: the active profile's documents are never touched.
/// Indexing is metered (a few batches, ~0.1 credit each).
@MainActor
enum ReferenceRetrievalEval {
    private struct Bench: Decodable {
        struct Passage: Decodable { let id: Int; let doc: String; let text: String }
        struct Query: Decodable { let id: String; let kind: String; let q: String; let gold: [Int] }
        let passages: [Passage]
        let queries: [Query]
    }

    /// Unrelated chatter: a hybrid hit here is a passage sent for nothing.
    private static let smallTalk = [
        "How are you doing today?", "Can you hear me okay?", "Let's take a five minute break.",
        "Thanks everyone, great meeting.", "আজকের আবহাওয়া কেমন?", "Sorry, my internet dropped for a second.",
    ]

    private static func unitVector(_ base64: String) -> [Float]? {
        guard let data = Data(base64Encoded: base64), data.count % 4 == 0, !data.isEmpty else { return nil }
        let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let norm = floats.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? floats.map { $0 / norm } : nil
    }

    static func run(benchURL: URL) async -> String {
        guard let data = try? Data(contentsOf: benchURL),
              let bench = try? JSONDecoder().decode(Bench.self, from: data) else {
            return "REFEVAL cannot read \(benchURL.lastPathComponent)"
        }
        var documentOrder: [String] = []
        var texts: [String: [String]] = [:]
        for passage in bench.passages {
            if texts[passage.doc] == nil { documentOrder.append(passage.doc) }
            texts[passage.doc, default: []].append(passage.text)
        }
        let documents = documentOrder.map { ReferenceDocument(name: $0, text: texts[$0]!.joined(separator: "\n\n")) }
        let plain = ReferenceLibrary(documents: documents)
        let chunks = plain.chunks()

        let indexStart = ContinuousClock.now
        var stored: [ReferenceChunkVector] = []
        let batchSize = Int(referenceEmbeddingBatch())
        for start in stride(from: 0, to: chunks.count, by: batchSize) {
            let batch = Array(chunks[start..<min(start + batchSize, chunks.count)])
            guard let vectors = try? await GeminiAPIClient.shared.generateEmbeddings(batch.map(\.text), as: .document) else {
                return "REFEVAL indexing failed"
            }
            stored += zip(batch, vectors).map { ReferenceChunkVector(key: $0.key, vectorBase64: $1) }
        }
        let indexMs = Int((ContinuousClock.now - indexStart) / .milliseconds(1))
        let library = ReferenceLibrary.withVectors(documents: documents, vectors: stored)

        // Raw cosines, to calibrate the core's floor and band.
        let chunkVectors: [(text: String, vector: [Float])] = zip(chunks, stored).compactMap { chunk, v in
            unitVector(v.vectorBase64).map { (chunk.text, $0) }
        }
        func cosines(_ base64: String?, gold: [Int]) -> String {
            guard let base64, let q = unitVector(base64) else { return "cos=-" }
            let scored = chunkVectors.map { (text: $0.text, sim: zip($0.vector, q).reduce(Float(0)) { $0 + $1.0 * $1.1 }) }
            let best = scored.map(\.sim).max() ?? 0
            let heads = bench.passages.filter { gold.contains($0.id) }.map { String($0.text.prefix(30)) }
            let goldSim = scored.filter { s in heads.contains { s.text.contains($0) } }.map(\.sim).max()
            return String(format: "best=%.3f gold=%@", best, goldSim.map { String(format: "%.3f", $0) } ?? "-")
        }

        /// 1-based rank of the first excerpt that contains a gold passage.
        func rank(_ excerpts: [ReferenceExcerpt], gold: [Int]) -> Int? {
            let heads = bench.passages.filter { gold.contains($0.id) }.map { String($0.text.prefix(30)) }
            return excerpts.firstIndex { excerpt in heads.contains { excerpt.text.contains($0) } }.map { $0 + 1 }
        }

        var lines: [String] = []
        var latencies: [Int] = []
        var words = (top1: 0, top3: 0), hybrid = (top1: 0, top3: 0)
        var sent = 0
        for query in bench.queries {
            let started = ContinuousClock.now
            let vector = try? await GeminiAPIClient.shared.generateEmbeddings([query.q], as: .query).first
            latencies.append(Int((ContinuousClock.now - started) / .milliseconds(1)))
            let lexical = library.relevantExcerpts(query: query.q, maxExcerpts: 3)
            let fused = library.relevantExcerptsHybrid(query: query.q, queryVectorBase64: vector, maxExcerpts: 3)
            let w = rank(lexical, gold: query.gold), h = rank(fused, gold: query.gold)
            if w == 1 { words.top1 += 1 }
            if w != nil { words.top3 += 1 }
            if h == 1 { hybrid.top1 += 1 }
            if h != nil { hybrid.top3 += 1 }
            sent += fused.count
            lines.append("REFEVAL \(query.id) [\(query.kind)] words=\(w.map(String.init) ?? "-") hybrid=\(h.map(String.init) ?? "-") sent=\(fused.count) \(cosines(vector, gold: query.gold))\(vector == nil ? " NOVECTOR" : "")")
        }
        var falseHits = 0
        for chatter in smallTalk {
            let vector = try? await GeminiAPIClient.shared.generateEmbeddings([chatter], as: .query).first
            let fused = library.relevantExcerptsHybrid(query: chatter, queryVectorBase64: vector, maxExcerpts: 3)
            if !fused.isEmpty { falseHits += 1 }
            lines.append("REFEVAL smalltalk \"\(chatter)\" sent=\(fused.count) \(cosines(vector, gold: []))")
        }
        latencies.sort()
        let n = bench.queries.count
        let p50 = latencies[latencies.count / 2], p90 = latencies[min(latencies.count - 1, latencies.count * 9 / 10)]
        lines.append("REFEVAL SUMMARY \(benchURL.lastPathComponent): chunks=\(chunks.count) indexMs=\(indexMs) words top1 \(words.top1)/\(n) top3 \(words.top3)/\(n) | hybrid top1 \(hybrid.top1)/\(n) top3 \(hybrid.top3)/\(n) | avg passages sent \(String(format: "%.2f", Double(sent) / Double(n))) | small talk with passages \(falseHits)/\(smallTalk.count) | query ms p50 \(p50) p90 \(p90)")
        return lines.joined(separator: "\n")
    }
}
#endif
