import XCTest
@testable import MeetingFlow

/// The app shows credit use before the server confirms it, so its rates must
/// be the server's. These read the server's own sources — the newest SQL
/// migration that defines each rate, the ai-proxy pricing module, and the web
/// runway — so a price change on either side fails here instead of drifting.
final class BillingConstantsParityTests: XCTestCase {

    private let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func read(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    /// The newest migration whose text contains `marker`: the definition in force.
    private func newestMigration(containing marker: String) throws -> String {
        let folder = repo.appendingPathComponent("supabase/migrations")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".sql") }.sorted()
        for name in names.reversed() {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            if text.contains(marker) { return text }
        }
        throw XCTSkip("No migration defines \(marker)")
    }

    private func number(_ pattern: String, in text: String, file: StaticString = #filePath, line: UInt = #line) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            XCTFail("Pattern not found: \(pattern)", file: file, line: line)
            return nil
        }
        return Double(text[range])
    }

    func testStreamingLaneRatesMatchTheLeaseFunction() throws {
        let sql = try newestMigration(containing: "v_credits_per_stream_minute := case")
        let rates: [(String, Double)] = [
            ("nova-3", AppConfig.creditCostNovaStreamingPerLaneMinute),
            ("nova-3-multi", AppConfig.creditCostNovaMultilingualStreamingPerLaneMinute),
            ("flux-general-multi", AppConfig.creditCostFluxMultilingualPerLaneMinute),
            ("soniox/stt-rt-v5", AppConfig.creditCostSonioxPerLaneMinute),
        ]
        for (model, appRate) in rates {
            let server = number("when v_model = '\(NSRegularExpression.escapedPattern(for: model))' then ([0-9.]+)", in: sql)
            XCTAssertEqual(server ?? -1, appRate, accuracy: 0.0001, model)
        }
        // Everything else is priced as English Flux.
        let fallback = number(#"v_credits_per_stream_minute := case[\s\S]*?else ([0-9.]+)"#, in: sql)
        XCTAssertEqual(fallback ?? -1, AppConfig.creditCostFluxPerLaneMinute, accuracy: 0.0001)
    }

    func testMinutesEstimateMatchesThePlanCatalogueAndTheWebRunway() throws {
        let sql = try newestMigration(containing: "function public.plan_minutes_estimate")
        XCTAssertEqual(number(#"floor\(p_credit_limit / ([0-9.]+)\)"#, in: sql) ?? -1,
                       AppConfig.estimatedMixedCreditsPerMinute, accuracy: 0.0001)
        let web = try read("web/lib/credit-runway.ts")
        XCTAssertEqual(number(#"const CREDITS_PER_MINUTE = ([0-9.]+);"#, in: web) ?? -1,
                       AppConfig.estimatedMixedCreditsPerMinute, accuracy: 0.0001)
    }

    func testBatchTranscriptionMinuteMatchesTheProxyFormula() throws {
        let pricing = try read("supabase/functions/ai-proxy/credit-pricing.ts")
        guard let usdPerCredit = number(#"const USD_PER_CREDIT = ([0-9.]+);"#, in: pricing),
              let buffer = number(#"const COST_BUFFER = ([0-9.]+);"#, in: pricing),
              let fee = number(#"const OPENROUTER_FEE_FACTOR = ([0-9.]+);"#, in: pricing),
              let perHour = number(#""microsoft/mai-transcribe-2": ([0-9.]+) / 60"#, in: pricing) else { return }
        // The proxy rounds every charge up to the cent of a credit.
        let perMinute = (perHour / 60 * fee * buffer / usdPerCredit * 100).rounded(.up) / 100
        XCTAssertEqual(perMinute, AppConfig.creditCostSTTPerMinute, accuracy: 0.0001)
    }
}
