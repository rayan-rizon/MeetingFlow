import Foundation

/// Turns a credit balance into the unit people actually plan around: minutes of
/// meeting. "57 credits left" is a bare number with no scale — nobody knows
/// whether it is a lot — so the overlay leads with the time it buys.
///
/// These are estimates; the server meters the real figure. They use the same
/// rates the app already documents in `AppConfig`, so they cannot drift from
/// what a meeting is quoted elsewhere.
enum MeetingCreditEstimate {

    /// Live transcription is about 88% of what an assisted minute costs; the
    /// rest is answers, vision and reports (see `AppConfig`).
    static let transcriptionShareOfCost = 0.88

    /// Estimated credits for one minute of an assisted meeting.
    ///
    /// Smart Saver (the default) uses the product estimate directly, which
    /// already accounts for idle lanes being suspended. Other cloud engines are
    /// two lanes at the engine's per-lane rate, plus the non-transcription
    /// share. On-device engines cost nothing to transcribe, so only answers
    /// count and there is no useful minute estimate.
    static func creditsPerMinute(engine: TranscriptionEngine, lanes: Int = 2) -> Double? {
        switch engine {
        case .whisper, .appleDictation:
            return nil
        case .soniox:
            return AppConfig.estimatedMixedCreditsPerMinute
        case .nova3, .deepgramFlux:
            let perMinute = engine.creditsPerLaneMinute * Double(max(1, lanes)) / transcriptionShareOfCost
            return perMinute > 0 ? perMinute : nil
        }
    }

    /// Minutes of meeting `credits` should cover, or nil when it cannot be said.
    static func minutes(credits: Double, engine: TranscriptionEngine, lanes: Int = 2) -> Double? {
        guard credits >= 0, let perMinute = creditsPerMinute(engine: engine, lanes: lanes) else { return nil }
        return credits / perMinute
    }

    /// "About 12 min", "About 2 h 25 min", "Under a minute".
    static func describe(minutes: Double) -> String {
        if minutes < 1 { return "under a minute" }
        let rounded = Int(minutes.rounded())
        if rounded < 60 { return "about \(rounded) min" }
        let hours = rounded / 60
        let remainder = rounded % 60
        // Past ten hours the minutes are noise.
        if hours >= 10 || remainder < 5 { return "about \(hours) h" }
        return "about \(hours) h \(remainder) min"
    }

    /// Planning figure for a plan or pack, at the default Smart Saver rate:
    /// "~18 h", "~2 h 25 min". The engine in use can change the real figure,
    /// which is why every caller labels it as an estimate.
    static func approximateMeetingTime(credits: Double) -> String? {
        guard credits > 0 else { return nil }
        let minutes = credits / AppConfig.estimatedMixedCreditsPerMinute
        return describe(minutes: minutes).replacingOccurrences(of: "about ", with: "~")
    }

    /// "~55 min", "~220 min", "~1,100 min" for plan and Boost cards. An
    /// estimate, so rounded to 5 below 100, to 10 below 1,000, then to 50
    /// (web `formatMeetingTime`, Windows `MeetingTimeText.PlanMinutes`).
    static func planMinutes(credits: Double) -> String {
        let minutes = credits / AppConfig.estimatedMixedCreditsPerMinute
        let step: Double = minutes < 100 ? 5 : minutes < 1000 ? 10 : 50
        let rounded = max(step, (minutes / step).rounded() * step)
        return "~\(Int(rounded).formatted()) min"
    }

    /// Fewer than this many minutes left reads as urgent.
    static let urgentMinutes = 3.0
}
