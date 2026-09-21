import XCTest
@testable import MeetingFlow

/// Opt-in production benchmark for the live-turn gate.
///
/// It uses synthetic meeting text, the signed-in test/app session, and the
/// deployed proxy. Response contents are never printed; only routing, latency,
/// length, and local quality scores leave the test process.
@MainActor
final class LiveTurnDecisionPerformanceTests: XCTestCase {
    private struct RouteCase {
        let name: String
        let text: String
        let phase: LiveTurnDecisionPhase
        let expected: LiveTurnRoute
    }

    override func setUpWithError() throws {
        try LiveAPITestGate.skipUnlessEnabled()
        try super.setUpWithError()
    }

    func testDeployedJevAgainstLegacyRoutingAndAnswerQuality() async throws {
        try await ensureAuthenticatedOrSkip()

        let cases: [RouteCase] = [
            .init(name: "direct-question", text: "How would you design a resilient cache?", phase: .final, expected: .answer),
            .init(name: "acknowledgement", text: "Thanks, that makes sense.", phase: .final, expected: .ignore),
            .init(name: "short-statement", text: "The release went well today.", phase: .final, expected: .ignore),
            .init(name: "long-narration", text: "The team completed the migration yesterday and the dashboards have remained stable since then.", phase: .final, expected: .ignore),
            .init(name: "indirect-request", text: "I was hoping you could walk us through how this cache avoids stale reads.", phase: .final, expected: .answer),
            .init(name: "mid-speech", text: "Can you explain how the cache invalidation strategy", phase: .partial, expected: .wait),
            .init(name: "complete-partial", text: "Can you explain how the cache works?", phase: .partial, expected: .answer),
            .init(name: "scheduling", text: "Let's reconnect next Tuesday after the release.", phase: .final, expected: .brief),
            .init(name: "long-feedback", text: "The revised plan covers the deployment sequence and gives everyone enough time to review the changes.", phase: .final, expected: .ignore),
            .init(name: "declarative-request", text: "There is one thing I need you to clarify about the rollback process.", phase: .final, expected: .answer),
        ]

        var deployedCorrect = 0
        var legacyCorrect = 0
        var remoteLatencies: [Int] = []
        var indirectDecision: LiveTurnDecision?

        for item in cases {
            let analysis = QuestionClassifier.shared.analyze(item.text)
            let started = Date()
            let usedRemote: Bool
            let decision: LiveTurnDecision
            if let local = LiveTurnRoutingPolicy.localDecision(
                text: item.text,
                phase: item.phase,
                analysis: analysis
            ) {
                decision = local
                usedRemote = false
            } else {
                let remote = try await LiveTurnDecisionClient.shared.decide(
                    text: item.text,
                    phase: item.phase,
                    analysis: analysis
                )
                decision = LiveTurnRoutingPolicy.accepted(
                    remote,
                    phase: item.phase,
                    originalAnalysis: analysis
                )
                usedRemote = true
            }
            let elapsed = Int(Date().timeIntervalSince(started) * 1_000)
            if usedRemote { remoteLatencies.append(elapsed) }

            let expectedResponds = Self.responds(item.expected)
            if Self.responds(decision.route) == expectedResponds { deployedCorrect += 1 }
            if Self.responds(Self.legacyRoute(text: item.text, phase: item.phase)) == expectedResponds {
                legacyCorrect += 1
            }
            if item.name == "indirect-request" { indirectDecision = decision }

            print(
                "JEV_ROUTE name=\(item.name) expected=\(item.expected.rawValue) " +
                "actual=\(decision.route.rawValue) source=\(usedRemote ? "jev" : "local") " +
                "local_intent=\(analysis.intent.rawValue) local_category=\(analysis.category.rawValue) " +
                "confidence=\(String(format: "%.2f", decision.confidence)) latency_ms=\(elapsed)"
            )
            if usedRemote { try await Task.sleep(nanoseconds: 650_000_000) }
        }

        let sorted = remoteLatencies.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let deployedAccuracy = Double(deployedCorrect) / Double(cases.count)
        let legacyAccuracy = Double(legacyCorrect) / Double(cases.count)
        print(
            "JEV_SUMMARY cases=\(cases.count) remote_calls=\(remoteLatencies.count) " +
            "with_jev_action_accuracy=\(String(format: "%.0f", deployedAccuracy * 100))% " +
            "legacy_action_accuracy=\(String(format: "%.0f", legacyAccuracy * 100))% " +
            "remote_median_ms=\(median) remote_p95_ms=\(p95)"
        )

        XCTAssertGreaterThanOrEqual(deployedAccuracy, 0.8)
        XCTAssertGreaterThan(deployedAccuracy, legacyAccuracy)
        XCTAssertLessThan(median, 2_500)
        XCTAssertLessThan(p95, 4_000)

        guard let indirectDecision, indirectDecision.route == .answer else {
            XCTFail("Jev did not route the synthetic indirect request to an answer")
            return
        }
        try await compareIndirectRequestAnswers(decision: indirectDecision)
    }

    private func compareIndirectRequestAnswers(decision: LiveTurnDecision) async throws {
        let text = "I was hoping you could walk us through how this cache avoids stale reads."
        let baseline = ConversationTurn(
            speaker: .interviewer,
            text: text,
            confidence: 0.95,
            questionCategory: .unknown,
            utteranceIntent: .statement,
            transcriptSource: .systemAudio
        )
        let routed = LiveTurnRoutingPolicy.routedTurn(baseline, decision: decision)
        let profile = ProfileManager.shared.activeProfile
        let context = ConversationContextManager.shared
        context.clear()
        let systemInstruction = context.buildSystemInstruction()

        let baselinePolicy = AdaptiveResponsePolicy.resolve(for: baseline, profile: profile)
        let baselineStart = Date()
        let baselineResult = try await GeminiAPIClient.shared.generateResponseDetailed(
            prompt: context.buildPrompt(for: baseline, policy: baselinePolicy),
            systemInstruction: systemInstruction,
            model: AppConfig.fallbackGeminiModel,
            temperature: 0.4,
            maxOutputTokens: baselinePolicy.maxOutputTokens
        )
        let baselineMs = Int(Date().timeIntervalSince(baselineStart) * 1_000)

        try await Task.sleep(nanoseconds: 1_000_000_000)
        let routedPolicy = AdaptiveResponsePolicy.resolve(for: routed, profile: profile)
        let routedStart = Date()
        let routedResult = try await GeminiAPIClient.shared.generateResponseDetailed(
            prompt: context.buildPrompt(for: routed, policy: routedPolicy),
            systemInstruction: systemInstruction,
            model: AppConfig.fallbackGeminiModel,
            temperature: 0.4,
            maxOutputTokens: routedPolicy.maxOutputTokens
        )
        let routedMs = Int(Date().timeIntervalSince(routedStart) * 1_000)

        let baselineQuality = ResponseQualityValidator.validate(
            baselineResult.text,
            question: text,
            policy: baselinePolicy,
            expectedLanguage: baseline.detectedLanguage
        )
        let routedQuality = ResponseQualityValidator.validate(
            routedResult.text,
            question: text,
            policy: routedPolicy,
            expectedLanguage: routed.detectedLanguage
        )
        print(
            "JEV_ANSWER baseline_ms=\(baselineMs) baseline_words=\(baselineResult.text.split(whereSeparator: { $0.isWhitespace }).count) " +
            "baseline_quality=\(String(format: "%.2f", baselineQuality.adjustedConfidence)) " +
            "routed_ms=\(routedMs) routed_words=\(routedResult.text.split(whereSeparator: { $0.isWhitespace }).count) " +
            "routed_quality=\(String(format: "%.2f", routedQuality.adjustedConfidence))"
        )

        XCTAssertFalse(baselineResult.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(routedResult.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(routedQuality.requiresReplacement)
    }

    private func ensureAuthenticatedOrSkip() async throws {
        let service = SupabaseService.shared
        for _ in 0..<80 {
            if service.isAuthenticated { return }
            if !service.isLoading { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        let environment = ProcessInfo.processInfo.environment
        let email = environment["TEST_PREMIUM_EMAIL"] ?? environment["TEST_SUPABASE_EMAIL"] ?? ""
        let password = environment["TEST_PREMIUM_PASSWORD"] ?? environment["TEST_SUPABASE_PASSWORD"] ?? ""
        if !email.isEmpty, !password.isEmpty {
            _ = try await service.signIn(email: email, password: password)
            return
        }
        throw XCTSkip("No authenticated Meeting Flow session is available for the deployed Jev benchmark.")
    }

    private static func responds(_ route: LiveTurnRoute) -> Bool {
        route == .answer || route == .brief
    }

    /// Reproduces the pre-Jev behavior being compared: every final interviewer
    /// turn generated a response; partials speculated on punctuation/lead words.
    private static func legacyRoute(text: String, phase: LiveTurnDecisionPhase) -> LiveTurnRoute {
        if phase == .final { return .answer }
        let lowered = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let leads = ["who", "what", "when", "where", "why", "how", "can", "could", "would", "should", "do", "does", "did", "is", "are", "was", "were", "tell", "describe", "explain", "walk"]
        return text.contains("?") || leads.contains(where: { lowered.hasPrefix($0 + " ") })
            ? .answer
            : .ignore
    }
}
