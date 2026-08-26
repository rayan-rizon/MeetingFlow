import XCTest

/// Gate for suites that call the live AI provider.
///
/// Without it a bare `swift test` never finishes: each of these suites waits on
/// real network responses (some with 150-second per-expectation timeouts), so
/// the run appears to hang rather than fail. The workaround was a hand-written
/// `--filter` list of the offline suites, which drifts — `ContextRelevanceTests`
/// was absent from it and hangs, and three names on it
/// (`GeminiSSEAndQueueTests`, `PromptRegressionTests`, `ResponseReliabilityTests`)
/// match no test class at all, so those exclusions did nothing.
///
/// With the gate, `swift test` runs the whole offline suite to completion and
/// reports the live ones as skipped. To actually spend credits and exercise a
/// provider:
///
///     RUN_LIVE_API_TESTS=1 swift test --filter ContextRelevanceTests
///
/// `RUN_RELEASE_AI_EVALUATION=1` remains the separate switch for the bounded
/// paid release matrix in `ReleaseSettingsAIEvaluationTests`.
enum LiveAPITestGate {
    static let environmentKey = "RUN_LIVE_API_TESTS"

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment[environmentKey] == "1"
    }

    /// Throws `XCTSkip` unless live API tests were explicitly requested.
    static func skipUnlessEnabled(
        _ suite: String = #function,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        guard isEnabled else {
            throw XCTSkip(
                "Live-API suite skipped. Set \(environmentKey)=1 to run it against a real provider (spends credits).",
                file: file,
                line: line
            )
        }
    }
}
