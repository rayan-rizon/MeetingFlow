import XCTest
@testable import MeetingFlow

/// Live latency benchmark across supported production response models.
///
/// Requires either:
/// 1) an existing authenticated Supabase session in Keychain, or
/// 2) TEST_PREMIUM_EMAIL + TEST_PREMIUM_PASSWORD (or TEST_SUPABASE_EMAIL + TEST_SUPABASE_PASSWORD)
///
/// Run with:
///   swift test --filter ModelLatencyBenchmarkTests
final class ModelLatencyBenchmarkTests: XCTestCase {

    // Live and paid: without the gate, any machine with a signed-in session ran
    // it inside a plain `swift test` and failed on network timing.
    override func setUpWithError() throws {
        try LiveAPITestGate.skipUnlessEnabled()
        try super.setUpWithError()
    }

    private struct Sample {
        let e2eMs: Int
        let ttftMs: Int
        let clean: Bool
        let chars: Int
    }

    private struct Summary {
        let model: GeminiModel
        let avgE2EMs: Int
        let avgTTFTMs: Int
        let cleanRatePercent: Int
        let minE2EMs: Int
        let maxE2EMs: Int
        let samples: Int
    }

    func testModelLatency_AllGeminiModels() async throws {
        try await ensureAuthenticatedOrSkip()

        let prompt = "In 2 concise sentences, explain how you prioritize debugging steps when production latency suddenly spikes."
        let models: [GeminiModel] = GeminiModel.allCases

        var summaries: [Summary] = []
        var failures: [String] = []

        for model in models {
            let runtimeModel = benchmarkRuntimeModel(for: model)
            var samples: [Sample] = []

            for _ in 0..<2 {
                var sampleCaptured = false
                let timeoutSeconds = timeoutBudgetSeconds(for: runtimeModel)

                for attempt in 0..<2 {
                    do {
                        let sample = try await measureLatency(
                            model: runtimeModel,
                            prompt: prompt,
                            maxOutputTokens: 140,
                            timeoutSeconds: timeoutSeconds
                        )
                        samples.append(sample)
                        sampleCaptured = true
                        break
                    } catch {
                        if attempt == 1 {
                            failures.append("\(model.rawValue): \(error.localizedDescription)")
                        } else {
                            try? await Task.sleep(nanoseconds: 700_000_000)
                        }
                    }
                }

                if !sampleCaptured { break }

                // Small gap to avoid burst-limit artifacts while still finishing quickly.
                try? await Task.sleep(nanoseconds: 900_000_000)
            }

            guard !samples.isEmpty else { continue }

            let avgE2E = Int(samples.map(\.e2eMs).reduce(0, +) / samples.count)
            let avgTTFT = Int(samples.map(\.ttftMs).reduce(0, +) / samples.count)
            let cleanCount = samples.filter(\.clean).count
            let cleanRate = Int(Double(cleanCount) / Double(samples.count) * 100.0)

            let summary = Summary(
                model: model,
                avgE2EMs: avgE2E,
                avgTTFTMs: avgTTFT,
                cleanRatePercent: cleanRate,
                minE2EMs: samples.map(\.e2eMs).min() ?? avgE2E,
                maxE2EMs: samples.map(\.e2eMs).max() ?? avgE2E,
                samples: samples.count
            )
            summaries.append(summary)
        }

        print("\n=== Model Latency Benchmark ===")
        for s in summaries {
            let runtimeModel = benchmarkRuntimeModel(for: s.model)
            let aliasNote = runtimeModel == s.model ? "" : " (runtime=\(runtimeModel.rawValue))"
            print("\(s.model.rawValue)\(aliasNote): avgE2E=\(s.avgE2EMs)ms avgTTFT=\(s.avgTTFTMs)ms clean=\(s.cleanRatePercent)% range=\(s.minE2EMs)-\(s.maxE2EMs)ms n=\(s.samples)")
        }

        if !failures.isEmpty {
            XCTFail("Latency benchmark failures:\n\(failures.joined(separator: "\n"))")
            return
        }

        XCTAssertFalse(summaries.isEmpty, "No latency samples were collected.")

        // Hard SLA guard: no model should approach 30s in live mode.
        for s in summaries {
            XCTAssertLessThan(
                s.avgE2EMs,
                30_000,
                "\(s.model.rawValue) average latency is too high for live meetings: \(s.avgE2EMs)ms"
            )
        }

        // Practical live assistant targets by tier.
        for s in summaries {
            switch s.model {
            case .deepSeekV4Flash:
                XCTAssertLessThan(s.avgE2EMs, 4_000, "DeepSeek live-coaching E2E regression")
                XCTAssertLessThan(s.avgTTFTMs, 1_500, "DeepSeek live-coaching TTFT regression")
            case .gpt6Luna:
                // Measured 2026-09-24 through OpenRouter: TTFT median 1.2 s,
                // max 1.7 s; end-to-end ~2.5 s.
                XCTAssertLessThan(s.avgE2EMs, 6_000, "GPT-6 Luna live-coaching E2E regression")
                XCTAssertLessThan(s.avgTTFTMs, 3_000, "GPT-6 Luna live-coaching TTFT regression")
            case .claudeHaiku55, .deepSeekV41Flash, .glm53Flash:
                XCTAssertLessThan(s.avgE2EMs, 6_000, "\(s.model.displayName) live-coaching E2E regression")
                XCTAssertLessThan(s.avgTTFTMs, 3_000, "\(s.model.displayName) live-coaching TTFT regression")
            case .claudeSonnet55:
                // Chosen for hard problems; its first-token budget is 6 s.
                XCTAssertLessThan(s.avgE2EMs, 12_000, "Claude Sonnet live-coaching E2E regression")
                XCTAssertLessThan(s.avgTTFTMs, 5_000, "Claude Sonnet live-coaching TTFT regression")
            }
        }
    }

    private func ensureAuthenticatedOrSkip() async throws {
        // Do not start a network/session restoration call before checking test
        // credentials: URLSession connectivity waits can otherwise hang an
        // intentionally optional live benchmark on offline CI machines.
        if await MainActor.run(body: { SupabaseService.shared.isAuthenticated }) {
            return
        }

        let env = ProcessInfo.processInfo.environment
        let email = env["TEST_PREMIUM_EMAIL"]
            ?? env["TEST_SUPABASE_EMAIL"]
            ?? ""
        let password = env["TEST_PREMIUM_PASSWORD"]
            ?? env["TEST_SUPABASE_PASSWORD"]
            ?? ""

        guard !email.isEmpty, !password.isEmpty else {
            throw XCTSkip("No auth session and no TEST_PREMIUM_EMAIL/TEST_SUPABASE_EMAIL plus TEST_PREMIUM_PASSWORD/TEST_SUPABASE_PASSWORD set.")
        }

        _ = try await SupabaseService.shared.signIn(email: email, password: password)
    }

    private func benchmarkRuntimeModel(for model: GeminiModel) -> GeminiModel {
        model
    }

    private func timeoutBudgetSeconds(for model: GeminiModel) -> Double {
        _ = model
        return 20
    }

    private func measureLatency(
        model: GeminiModel,
        prompt: String,
        maxOutputTokens: Int,
        timeoutSeconds: Double
    ) async throws -> Sample {
        enum TimeoutError: LocalizedError {
            case timedOut
            var errorDescription: String? { "Timed out waiting for model response." }
        }

        return try await withThrowingTaskGroup(of: Sample.self) { group in
            group.addTask {
                let start = Date()
                var ttftMs: Int?
                var text = ""
                var clean = false

                let stream = await GeminiAPIClient.shared.streamResponseEvents(
                    prompt: prompt,
                    model: model,
                    temperature: 0.65,
                    maxOutputTokens: maxOutputTokens,
                    topP: 0.85,
                    topK: 24,
                    useAdaptiveModel: false
                )

                for try await event in stream {
                    switch event {
                    case .token(let token):
                        if ttftMs == nil {
                            ttftMs = Int(Date().timeIntervalSince(start) * 1000)
                        }
                        text += token
                    // This benchmark times TTFT from its own `start`, which
                    // includes request setup, so it keeps its own measurement
                    // rather than the client-reported `ttftMs` (measured from
                    // the first byte of the SSE stream) — the two are not the
                    // same quantity.
                    case .completed(let isClean, _, _):
                        clean = isClean
                    }
                }

                let e2eMs = Int(Date().timeIntervalSince(start) * 1000)
                let firstTokenMs = ttftMs ?? e2eMs

                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw AppError.apiResponseMalformed
                }

                return Sample(
                    e2eMs: e2eMs,
                    ttftMs: firstTokenMs,
                    clean: clean,
                    chars: text.count
                )
            }

            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                throw TimeoutError.timedOut
            }

            guard let first = try await group.next() else {
                throw AppError.requestFailed(statusCode: 0, body: "No benchmark result")
            }
            group.cancelAll()
            return first
        }
    }
}
