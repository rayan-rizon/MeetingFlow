import XCTest
@testable import MeetingFlow

/// Golden-file harness that locks the EXACT prompt output of the live Swift
/// `ConversationContextManager`. This is the safety gate for migrating the
/// context manager into the shared Rust core: the Rust port must reproduce
/// these prompts byte-for-byte (a single stray newline changes the system
/// prompt and therefore the AI's answers).
///
/// Regenerate the golden after an INTENTIONAL prompt change:
///   MEETINGFLOW_REGEN_GOLDEN=1 swift test --filter ContextManagerGoldenTests
///
/// The matrix is representative (every meeting type, plus tone/length/
/// experience/profile-field/history/intent variation), not exhaustive.
final class ContextManagerGoldenTests: XCTestCase {

    struct HistoryTurn: Sendable {
        let speaker: SpeakerLabel
        let text: String
        let category: QuestionCategory
        let intent: UtteranceIntent
    }

    struct Case: Sendable {
        let name: String
        let configure: @Sendable (inout UserProfile) -> Void
        var history: [HistoryTurn] = []
        var pinnedHistoryIndices: [Int] = []
        var screenContext: String = ""
        let questionText: String
        let questionCategory: QuestionCategory
        let questionIntent: UtteranceIntent
    }

    @MainActor
    func testContextManagerPromptsMatchGolden() throws {
        let pm = ProfileManager.shared
        let original = pm.activeProfile
        // The golden is the shared core's output, whose per-question language line always
        // follows the question. That is the Auto-detect behaviour; with a specific meeting
        // language the platform swaps the line (see the language tests).
        let defaults = UserDefaults.standard
        let previousMeetingLanguage = defaults.object(forKey: "onboardingMeetingAudioLanguage")
        defaults.set(WhisperModelResolver.automaticLanguageDisplayName, forKey: "onboardingMeetingAudioLanguage")
        defer {
            if let previousMeetingLanguage { defaults.set(previousMeetingLanguage, forKey: "onboardingMeetingAudioLanguage") }
            else { defaults.removeObject(forKey: "onboardingMeetingAudioLanguage") }
            pm.saveProfile(original)
            ConversationContextManager.shared.clear()
            ConversationContextManager.shared.invalidateSystemPromptCache()
        }

        var snapshot = ""
        for c in Self.cases {
            // Start from the original (same id so saveProfile swaps it in place),
            // reset every controllable field to a deterministic baseline, then apply.
            var p = original
            p.profileName = "Test Profile"
            p.industry = "Tech"
            p.role = "Software Engineer"
            p.experienceLevel = "Mid-Level"
            p.meetingType = .interview
            p.tone = .balanced
            p.length = .detailed
            p.useBulletPoints = true
            p.simpleLanguage = false
            p.extraContext = ""
            p.resumeText = ""
            p.companyName = ""
            p.jobDescription = ""
            p.jobPostURL = ""
            p.interviewLanguage = "en"
            c.configure(&p)
            pm.saveProfile(p)

            let cm = ConversationContextManager.shared
            cm.clear()
            cm.invalidateSystemPromptCache()
            for h in c.history {
                cm.addTurn(ConversationTurn(
                    speaker: h.speaker,
                    text: h.text,
                    confidence: 0.95,
                    questionCategory: h.category,
                    utteranceIntent: h.intent
                ))
            }

            // Drive pinned + screen state explicitly (empty for most cases →
            // identical output to before; non-empty cases exercise those sections).
            cm.screenContext = c.screenContext
            cm.pinnedTurnIDs = c.pinnedHistoryIndices.isEmpty
                ? []
                : Set(c.pinnedHistoryIndices.compactMap { idx in
                    idx < cm.history.count ? cm.history[idx].id : nil
                })

            let turn = ConversationTurn(
                speaker: .interviewer,
                text: c.questionText,
                confidence: 0.95,
                questionCategory: c.questionCategory,
                utteranceIntent: c.questionIntent
            )
            let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: pm.activeProfile)

            let system = cm.buildSystemInstruction()
            let user = cm.buildPrompt(for: turn, policy: policy)

            snapshot += "==================== CASE: \(c.name) ====================\n"
            snapshot += "-------- SYSTEM INSTRUCTION --------\n\(system)\n"
            snapshot += "-------- USER PROMPT --------\n\(user)\n\n"
        }

        let goldenURL = Self.goldenURL()
        if ProcessInfo.processInfo.environment["MEETINGFLOW_REGEN_GOLDEN"] == "1" {
            try FileManager.default.createDirectory(
                at: goldenURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try snapshot.write(to: goldenURL, atomically: true, encoding: .utf8)
            print("WROTE GOLDEN: \(goldenURL.path) (\(snapshot.count) chars, \(Self.cases.count) cases)")
            return
        }

        guard let golden = try? String(contentsOf: goldenURL, encoding: .utf8) else {
            XCTFail("Golden file missing at \(goldenURL.path). Generate it with MEETINGFLOW_REGEN_GOLDEN=1.")
            return
        }

        if golden != snapshot {
            let g = Array(golden), s = Array(snapshot)
            var i = 0
            while i < min(g.count, s.count) && g[i] == s[i] { i += 1 }
            let from = max(0, i - 80)
            let gShown = String(g[from..<min(g.count, i + 80)])
            let sShown = String(s[from..<min(s.count, i + 80)])
            XCTFail("""
            Context-manager prompt output diverged from golden at char \(i) \
            (golden \(g.count) chars, actual \(s.count) chars).
            --- GOLDEN around divergence ---
            \(gShown)
            --- ACTUAL around divergence ---
            \(sShown)
            If this change is intentional, regenerate with MEETINGFLOW_REGEN_GOLDEN=1.
            """)
        }
    }

    static func goldenURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Golden/ContextManagerPrompts.golden.txt")
    }

    // MARK: - Matrix

    static let cases: [Case] = [
        Case(
            name: "interview_balanced_detailed_mid_empty",
            configure: { _ in },
            questionText: "How does a hash map work?",
            questionCategory: .technical,
            questionIntent: .question
        ),
        Case(
            name: "interview_formal_concise_senior_full_context",
            configure: {
                $0.tone = .formal
                $0.length = .concise
                $0.experienceLevel = "Senior"
                $0.companyName = "Acme Corp"
                $0.jobDescription = "Lead backend services, own reliability and scaling for a high-traffic platform."
                $0.resumeText = "8 years backend; led migration to microservices; on-call reliability owner."
                $0.extraContext = "Prefer concrete metrics and trade-offs."
            },
            questionText: "Tell me about a time you handled an outage.",
            questionCategory: .behavioral,
            questionIntent: .question
        ),
        Case(
            name: "interview_casual_comprehensive_junior",
            configure: {
                $0.tone = .casual
                $0.length = .comprehensive
                $0.experienceLevel = "Junior"
                $0.jobDescription = "Entry-level frontend role."
            },
            questionText: "What is your greatest strength?",
            questionCategory: .competency,
            questionIntent: .question
        ),
        Case(
            name: "business_meeting_executive_detailed",
            configure: {
                $0.meetingType = .meeting
                $0.tone = .executive
            },
            questionText: "Where are we on the roadmap?",
            questionCategory: .unknown,
            questionIntent: .question
        ),
        Case(
            name: "client_call_formal_concise_proseplain",
            configure: {
                $0.meetingType = .clientCall
                $0.tone = .formal
                $0.length = .concise
            },
            questionText: "Can you walk us through the pricing?",
            questionCategory: .unknown,
            questionIntent: .question
        ),
        Case(
            name: "casual_casual_concise",
            configure: {
                $0.meetingType = .casual
                $0.tone = .casual
                $0.length = .concise
            },
            questionText: "How was your weekend?",
            questionCategory: .smallTalk,
            questionIntent: .acknowledgement
        ),
        Case(
            name: "presentation_technical_detailed",
            configure: {
                $0.meetingType = .presentation
                $0.tone = .technical
            },
            questionText: "Explain the architecture diagram.",
            questionCategory: .systemDesign,
            questionIntent: .question
        ),
        Case(
            name: "brainstorming_balanced_detailed",
            configure: {
                $0.meetingType = .brainstorming
            },
            questionText: "What would you do if the budget were cut in half?",
            questionCategory: .situational,
            questionIntent: .question
        ),
        Case(
            name: "unknown_meetingtype",
            configure: {
                $0.meetingType = .unknown
            },
            questionText: "Let's begin.",
            questionCategory: .unknown,
            questionIntent: .statement
        ),
        Case(
            name: "interview_simple_language_no_bullets",
            configure: {
                $0.simpleLanguage = true
                $0.useBulletPoints = false
                $0.interviewLanguage = "es"
            },
            questionText: "What would you do in a tight deadline?",
            questionCategory: .situational,
            questionIntent: .question
        ),
        Case(
            name: "interview_with_short_history",
            configure: {
                $0.experienceLevel = "Senior"
            },
            history: [
                HistoryTurn(speaker: .interviewer, text: "Tell me about yourself.", category: .competency, intent: .question),
                HistoryTurn(speaker: .candidate, text: "I am a backend engineer with eight years of experience building reliable services.", category: .unknown, intent: .statement),
                HistoryTurn(speaker: .interviewer, text: "What was your most challenging project?", category: .behavioral, intent: .question),
                HistoryTurn(speaker: .candidate, text: "Migrating a monolith to microservices under a tight deadline while keeping uptime.", category: .unknown, intent: .statement),
            ],
            questionText: "How did you ensure reliability during that migration?",
            questionCategory: .technical,
            questionIntent: .question
        ),
        Case(
            name: "interview_with_overflow_history_summary",
            configure: {
                $0.experienceLevel = "Senior"
            },
            history: (1...12).flatMap { i in
                [
                    HistoryTurn(speaker: .interviewer, text: "Interview question number \(i) about distributed systems and reliability.", category: .technical, intent: .question),
                    HistoryTurn(speaker: .candidate, text: "Answer number \(i): I approached it by measuring, isolating the bottleneck, and validating the fix under load.", category: .unknown, intent: .statement),
                ]
            },
            questionText: "What trade-offs mattered most across these?",
            questionCategory: .technical,
            questionIntent: .question
        ),
        Case(
            // Guards the bounded summary. The overflow case above drops only a
            // handful of turns; this one prunes ~40 times, which is where the
            // summary used to grow a line per dropped turn until it crowded the
            // live conversation out of the prompt entirely.
            name: "long_meeting_summary_stays_bounded",
            configure: {
                $0.meetingType = .meeting
                $0.length = .concise
            },
            history: [
                HistoryTurn(speaker: .interviewer, text: "Before anything else: the Vantage contract is worth $2.4 million and it renews on November 30.", category: .unknown, intent: .statement),
                HistoryTurn(speaker: .candidate, text: "Noted — Priya owns that renewal and the SOC2 evidence is due before it.", category: .unknown, intent: .statement),
            ] + (1...30).flatMap { i in
                [
                    HistoryTurn(speaker: .interviewer, text: "Agenda item \(i): a routine update with nothing worth recalling later.", category: .unknown, intent: .statement),
                    HistoryTurn(speaker: .candidate, text: "Understood on item \(i); I will follow up after this call.", category: .unknown, intent: .statement),
                ]
            },
            questionText: "Remind me what the contract is worth and when it renews.",
            questionCategory: .unknown,
            questionIntent: .question
        ),
        Case(
            name: "user_prompt_scheduling_intent",
            configure: { _ in },
            questionText: "Okay, then we can start from next week.",
            questionCategory: .unknown,
            questionIntent: .scheduling
        ),
        Case(
            name: "user_prompt_checkin_intent",
            configure: { _ in },
            questionText: "Are you with me so far?",
            questionCategory: .unknown,
            questionIntent: .checkIn
        ),
        Case(
            name: "pinned_turns_present",
            configure: {
                $0.experienceLevel = "Senior"
            },
            history: [
                HistoryTurn(speaker: .interviewer, text: "What database did you choose and why?", category: .technical, intent: .question),
                HistoryTurn(speaker: .candidate, text: "We chose Postgres for its reliability and rich indexing.", category: .unknown, intent: .statement),
                HistoryTurn(speaker: .interviewer, text: "How did you handle schema migrations?", category: .technical, intent: .question),
                HistoryTurn(speaker: .candidate, text: "Expand-and-contract migrations gated behind feature flags.", category: .unknown, intent: .statement),
            ],
            pinnedHistoryIndices: [0, 2],
            questionText: "What would you change about that design now?",
            questionCategory: .technical,
            questionIntent: .question
        ),
        Case(
            name: "screen_context_present",
            configure: { _ in },
            screenContext: "def two_sum(nums, target):\n    seen = {}\n    for i, n in enumerate(nums):\n        if target - n in seen:\n            return [seen[target - n], i]\n        seen[n] = i",
            questionText: "Walk me through how this function works.",
            questionCategory: .technical,
            questionIntent: .question
        ),
        Case(
            name: "pinned_and_screen_present",
            configure: {
                $0.meetingType = .meeting
                $0.tone = .executive
            },
            history: [
                HistoryTurn(speaker: .interviewer, text: "Where did the latency regression come from?", category: .technical, intent: .question),
                HistoryTurn(speaker: .candidate, text: "A missing index on the orders table after the migration.", category: .unknown, intent: .statement),
            ],
            pinnedHistoryIndices: [0],
            screenContext: "p95 latency: 820ms (was 140ms)\nslow query: SELECT * FROM orders WHERE user_id = ?",
            questionText: "What is the remediation plan?",
            questionCategory: .unknown,
            questionIntent: .question
        ),
    ]
}
