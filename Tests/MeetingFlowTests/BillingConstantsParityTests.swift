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
            ("soniox/stt-rt-v6", AppConfig.creditCostSonioxPerLaneMinute),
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

    // MARK: - Plan catalogue

    private var catalogue: FallbackBillingCatalogue { .shared }

    private func strings(_ pattern: String, in text: String, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            XCTFail("Pattern not found: \(pattern)", file: file, line: line)
            return []
        }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    private func int(_ text: String) -> Int? { Int(text.replacingOccurrences(of: "_", with: "")) }

    func testCatalogueListsEveryPlanAndPack() {
        XCTAssertEqual(catalogue.plans.map(\.id), ["free", "starter", "pro", "premium"])
        XCTAssertEqual(catalogue.credit_packs.map(\.id), ["boost", "plus", "power"])
    }

    func testCatalogueMatchesTheLatestMigrations() throws {
        let cut = try newestMigration(containing: "update public.subscription_plans set credit_limit = case id")
        for id in ["free", "starter", "pro"] {
            let plan = try XCTUnwrap(catalogue.plans.first { $0.id == id })
            XCTAssertEqual(number("when '\(id)' then ([0-9]+)", in: cut), Double(plan.credit_limit), id)
        }
        let premium = try newestMigration(containing: "-- 3. Premium 5000 credits")
        XCTAssertEqual(number(#"set credit_limit = ([0-9]+),[\s\S]*?where id = 'unlimited'"#, in: premium),
                       Double(try XCTUnwrap(catalogue.plans.last).credit_limit))

        let annual = try newestMigration(containing: "update public.subscription_plans set price_usd_annual_cents = case")
        for plan in catalogue.plans {
            // That migration predates the rename of `unlimited` to `premium`.
            let migrationID = plan.id == "premium" ? "unlimited" : plan.id
            XCTAssertEqual(number("id = '\(migrationID)' then ([0-9]+)", in: annual),
                           plan.price_usd_annual_cents.map(Double.init), plan.id)
        }

        let packs = try newestMigration(containing: "update public.credit_packs set credits = case id")
        for pack in catalogue.credit_packs {
            XCTAssertEqual(number("when '\(pack.id)' then ([0-9]+)", in: packs), Double(pack.credits), pack.id)
        }
    }

    func testCatalogueMinutesFollowItsCredits() {
        for plan in catalogue.plans {
            XCTAssertEqual(plan.usage_limit_minutes,
                           Int(Double(plan.credit_limit) / AppConfig.estimatedMixedCreditsPerMinute), plan.id)
        }
    }

    func testCatalogueModelsMatchTheAppsAllowlists() {
        for plan in catalogue.plans {
            let expected: [String]
            switch plan.id {
            case "free": expected = AppConfig.freePlanAnswerModels
            case "premium": expected = AppConfig.premiumPlanAnswerModels
            default: expected = AppConfig.planAnswerModels
            }
            XCTAssertEqual(plan.allowed_models, expected, plan.id)
        }
    }

    func testWebFallbacksMatchTheCatalogue() throws {
        let web = try read("web/lib/plans.ts")
        for plan in catalogue.plans {
            let fields = strings(
                #"id: ""# + plan.id + #"",\s+name: "([^"]+)",[\s\S]*?visionTier: "([a-z]+)",\s+maxProfiles: (-?[0-9]+),\s+fallbackUsdCents: ([0-9]+),\s+fallbackCredits: ([0-9]+),\s+monthlyCaptureLimit: (-?[0-9]+),"#,
                in: web
            )
            XCTAssertEqual(fields, [
                plan.name, plan.vision_tier, String(plan.max_profiles),
                String(plan.price_usd_cents), String(plan.credit_limit), String(plan.monthly_capture_limit),
            ], plan.id)
            if plan.price_usd_cents > 0, let annual = plan.price_usd_annual_cents {
                XCTAssertEqual(number("\(plan.price_usd_cents): ([0-9]+),", in: web), Double(annual), plan.id)
            }
        }
    }

    func testWindowsFallbacksMatchTheCatalogue() throws {
        let windows = try read("windows/MeetingFlow.WinUI/Services/Infrastructure/SubscriptionService.cs")
        for plan in catalogue.plans {
            let fields = strings(
                #"Id: ""# + plan.id + #"", Name: "([^"]+)",\s+PriceUsdCents: ([0-9_]+), PriceBdtCents: ([0-9_]+),\s+UsageLimitMinutes: ([0-9_]+), MaxRpm: ([0-9]+),\s+AllowedModels: \[\.\. AppConfig\.(\w+)\],\s+MaxLanguages: (-?[0-9]+), MaxHistorySessions: (-?[0-9]+), SortOrder: ([0-9]+),\s+StripePriceIdUsd: (null|"[^"]+"),\s+StripePriceIdBdt: null,\s+StripePriceIdUsdAnnual: (null|"[^"]+"),\s+StripePriceIdBdtAnnual: null,\s+Features: null\)\s+\{\s+CreditLimit = ([0-9_]+), CreditLimitBdt = [0-9_]+,\s+VisionTier = "([a-z]+)", MaxProfiles = (-?[0-9]+), AiInsightsEnabled = (true|false), MonthlyCaptureLimit = (-?[0-9]+)"#,
                in: windows
            )
            let quoted = { (value: String?) in value.map { "\"\($0)\"" } ?? "null" }
            XCTAssertEqual(fields.count, 16, plan.id)
            guard fields.count == 16 else { continue }
            XCTAssertEqual(fields[0], plan.name, plan.id)
            XCTAssertEqual(int(fields[1]), plan.price_usd_cents, plan.id)
            XCTAssertEqual(int(fields[2]), plan.price_bdt_cents, plan.id)
            XCTAssertEqual(int(fields[3]), plan.usage_limit_minutes, plan.id)
            XCTAssertEqual(int(fields[4]), plan.max_rpm, plan.id)
            let modelList = ["free": "FreePlanAnswerModels", "premium": "PremiumPlanAnswerModels"][plan.id] ?? "PlanAnswerModels"
            XCTAssertEqual(fields[5], modelList, plan.id)
            XCTAssertEqual(int(fields[6]), plan.max_languages, plan.id)
            XCTAssertEqual(int(fields[7]), plan.max_history_sessions, plan.id)
            XCTAssertEqual(int(fields[8]), plan.sort_order, plan.id)
            XCTAssertEqual(fields[9], quoted(plan.stripe_price_id_usd), plan.id)
            XCTAssertEqual(fields[10], quoted(plan.stripe_price_id_usd_annual), plan.id)
            XCTAssertEqual(int(fields[11]), plan.credit_limit, plan.id)
            XCTAssertEqual(fields[12], plan.vision_tier, plan.id)
            XCTAssertEqual(int(fields[13]), plan.max_profiles, plan.id)
            XCTAssertEqual(fields[14], String(plan.ai_insights_enabled), plan.id)
            XCTAssertEqual(int(fields[15]), plan.monthly_capture_limit, plan.id)
            if plan.price_usd_cents > 0, let annual = plan.price_usd_annual_cents {
                XCTAssertEqual(number("\(plan.price_usd_cents) => ([0-9]+),", in: windows), Double(annual), plan.id)
            }
        }
        for pack in catalogue.credit_packs {
            XCTAssertEqual(
                strings(#"new\(""# + pack.id + #"", "([^"]+)", ([0-9]+), ([0-9]+), ([0-9]+), ([0-9]+), null, null, ([0-9]+)\)"#, in: windows),
                [pack.name, String(pack.credits), String(pack.credits_bdt), String(pack.price_usd_cents),
                 String(pack.price_bdt_cents), String(pack.sort_order)],
                pack.id
            )
        }
    }
}
