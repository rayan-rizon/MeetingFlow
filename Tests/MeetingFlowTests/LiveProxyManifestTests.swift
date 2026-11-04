import XCTest
import CryptoKit
@testable import MeetingFlow

/// Paid evaluation transport. Inputs and every first attempt are checkpointed;
/// rerunning the same manifest never silently buys another answer.
@MainActor
final class LiveProxyManifestTests: XCTestCase {
    struct Request: Codable, Sendable {
        let id: String
        let system: String
        let prompt: String
        let model: String
        let temperature: Double
        let maxTokens: Int
    }
    struct Record: Codable, Sendable {
        let id: String
        let hash: String
        let requestedModel: String
        var text: String = ""
        var error: String?
        var inputTokens: Int?
        var outputTokens: Int?
        var latencyMs: Int?
        var provenance: AIResponseProvenance?
    }

    func testRunManifestThroughAuthenticatedAppProxy() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["RUN_PROXY_MANIFEST"] == "1" else { throw XCTSkip("Paid manifest evaluation is opt-in") }
        let path = try XCTUnwrap(env["PROXY_MANIFEST_PATH"])
        let manifest = URL(fileURLWithPath: path)
        let output = manifest.deletingPathExtension().appendingPathExtension("responses.jsonl")
        let requests = try JSONDecoder().decode([Request].self, from: Data(contentsOf: manifest))
        try validateManifest(requests)
        try enforceAnswerOnly(requests, enabled: env["PROXY_ANSWER_ONLY"] == "1")
        try await requireSession()
        await SubscriptionService.shared.refresh()
        let plan = try XCTUnwrap(SubscriptionService.shared.currentPlan, "Real subscription must load before a paid evaluation")
        await AIProxyClient.shared.syncBurstLimitToSubscription()
        print("PROXY_EVAL_PLAN sort_order=\(plan.sort_order)")
        var saved = try readRecords(output)
        for batch in stride(from: 0, to: requests.count, by: 2) {
            let pending = try pendingRequests(requests[batch..<min(batch + 2, requests.count)], saved: saved)
            try reserve(pending, directory: manifest.deletingLastPathComponent())
            let results = await generateBatch(pending)
            for result in results {
                try append(result, to: output)
                saved[result.id] = result
                print("PROXY_EVAL \(saved.count)/\(requests.count) \(result.id) \(result.error == nil ? "received" : "ERROR")")
            }
            if results.contains(where: { $0.error?.contains("HTTP 402") == true }) {
                throw EvaluationError.paymentBlocked
            }
        }
        XCTAssertEqual(saved.count, requests.count)
        for record in saved.values { XCTAssertNil(record.error, "\(record.id): \(record.error ?? "")") }
    }

    private enum EvaluationError: Error { case changedRequest, unknownModel, exhausted, unresolvedAttempt, paymentBlocked, judgingDisabled, invalidManifest }
    private struct Admission: Codable {
        // Reserve room for the separate native/image acceptance requests too.
        var otherRequests = 26
        var attempts: [String: String] = [:]
    }
    private func generateBatch(_ pending: [Request]) async -> [Record] {
        await withTaskGroup(of: Record.self) { group in
                for request in pending { group.addTask { await Self.generate(request) } }
                var results: [Record] = []
                for await result in group { results.append(result) }
                return results
            }
    }

    private func validateManifest(_ requests: [Request]) throws {
        guard requests.count <= 600 else { throw EvaluationError.invalidManifest }
        guard Set(requests.map(\.id)).count == requests.count else { throw EvaluationError.invalidManifest }
    }

    private func pendingRequests(_ requests: ArraySlice<Request>, saved: [String: Record]) throws -> [Request] {
        try requests.filter { request in
            guard let prior = saved[request.id] else { return true }
            guard prior.hash == Self.digest(request) else { throw EvaluationError.changedRequest }
            return false
        }
    }

    private func reserve(_ requests: [Request], directory: URL) throws {
        let url = directory.appendingPathComponent("request-admission.json")
        var state = try loadAdmission(url, directory: directory)
        guard state.attempts.count + state.otherRequests + requests.count <= 750 else { throw EvaluationError.exhausted }
        for request in requests {
            guard state.attempts[request.id] == nil else { throw EvaluationError.unresolvedAttempt }
            state.attempts[request.id] = Self.digest(request)
        }
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    private func loadAdmission(_ url: URL, directory: URL) throws -> Admission {
        if FileManager.default.fileExists(atPath: url.path) {
            return try JSONDecoder().decode(Admission.self, from: Data(contentsOf: url))
        }
        var state = Admission()
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.lastPathComponent.hasSuffix(".responses.jsonl") {
            for record in try readRecords(file).values { state.attempts[record.id] = record.hash }
        }
        return state
    }

    private func enforceAnswerOnly(_ requests: [Request], enabled: Bool) throws {
        guard enabled else { return }
        if requests.contains(where: { $0.id.contains("judge") }) { throw EvaluationError.judgingDisabled }
    }

    private func requireSession() async throws {
        let deadline = Date().addingTimeInterval(15)
        while SupabaseService.shared.isLoading && Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        guard SupabaseService.shared.isAuthenticated else { throw XCTSkip("No restored authenticated app session; no AI requests sent") }
    }

    nonisolated private static func digest(_ request: Request) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try! encoder.encode(request)).map { String(format: "%02x", $0) }.joined()
    }

    private static func generate(_ request: Request) async -> Record {
        var record = Record(id: request.id, hash: Self.digest(request), requestedModel: request.model)
        do {
            guard let model = AIModel(rawValue: request.model) else { throw EvaluationError.unknownModel }
            let started = Date()
            let response = try await LiveAnswerTransport().generate(prompt: request.prompt,
                systemInstruction: request.system, model: model, temperature: request.temperature,
                maxOutputTokens: request.maxTokens)
            record.text = response.text
            record.inputTokens = response.usage?.promptTokenCount
            record.outputTokens = response.usage?.candidatesTokenCount
            record.latencyMs = Int(Date().timeIntervalSince(started) * 1000)
            record.provenance = response.provenance
        } catch { record.error = error.localizedDescription }
        return record
    }

    private func readRecords(_ url: URL) throws -> [String: Record] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try String(contentsOf: url, encoding: .utf8)
        return try Dictionary(uniqueKeysWithValues: data.split(separator: "\n").map {
            let record = try JSONDecoder().decode(Record.self, from: Data($0.utf8))
            return (record.id, record)
        })
    }

    private func append(_ record: Record, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: JSONEncoder().encode(record) + Data([10]))
        try handle.synchronize()
    }
}
