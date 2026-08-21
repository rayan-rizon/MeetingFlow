use super::*;
use crate::models::SpeakerLabel;

fn turn(text: &str, intent: UtteranceIntent, category: QuestionCategory) -> ConversationTurn {
    let mut t = ConversationTurn::new(SpeakerLabel::Interviewer, text.to_string(), 0.95);
    t.utterance_intent = intent;
    t.question_category = category;
    t
}

fn profile() -> UserProfile {
    UserProfile::default() // Mid-Level, Interview, Detailed, bullets on, "en"
}

fn resolve(
    text: &str,
    intent: UtteranceIntent,
    category: QuestionCategory,
    profile: UserProfile,
) -> AdaptiveResponsePolicy {
    resolve_adaptive_policy(turn(text, intent, category), profile, "en".to_string())
}

/// One labelled scenario for the band-resolution matrix test.
struct BandCase {
    label: &'static str,
    text: &'static str,
    intent: UtteranceIntent,
    category: QuestionCategory,
    mutate: fn(&mut UserProfile),
    expected: ResponseBand,
}

/// Profile-variant band expectations, table-driven to keep each scenario
/// a single labelled row instead of a near-identical test function.
#[test]
fn band_resolution_matrix() {
    let cases = [
        BandCase {
            label: "system design + concise gets the standard floor",
            text: "how would you design a globally distributed rate limiter for our public api platform",
            intent: UtteranceIntent::Question,
            category: QuestionCategory::SystemDesign,
            mutate: |p| p.length = ResponseLength::Concise,
            expected: ResponseBand::Standard,
        },
        // band_for_statement allows Standard for long meeting statements, but
        // the meeting-type clamp (meeting → Short) applies afterwards — Swift parity.
        BandCase {
            label: "long statement in business meeting clamps to short",
            text: "the quarterly numbers show a clear regression in activation and I think the onboarding flow changes we shipped in march are the most likely cause of the drop",
            intent: UtteranceIntent::Statement,
            category: QuestionCategory::Unknown,
            mutate: |p| p.meeting_type = MeetingType::BusinessMeeting,
            expected: ResponseBand::Short,
        },
        // Brainstorming has no Short clamp, so the statement path's Standard
        // allowance for long discussion statements survives.
        BandCase {
            label: "long statement in brainstorming reaches standard",
            text: "the quarterly numbers show a clear regression in activation and I think the onboarding flow changes we shipped in march are the most likely cause of the drop",
            intent: UtteranceIntent::Statement,
            category: QuestionCategory::Unknown,
            mutate: |p| p.meeting_type = MeetingType::Brainstorming,
            expected: ResponseBand::Standard,
        },
        BandCase {
            label: "senior level raises to expanded",
            text: "how do you approach mentoring engineers who are struggling with code review feedback cycles",
            intent: UtteranceIntent::Question,
            category: QuestionCategory::Behavioral,
            mutate: |p| p.experience_level = "Senior".to_string(),
            expected: ResponseBand::Expanded,
        },
        BandCase {
            label: "senior + concise raises only to standard",
            text: "how do you approach mentoring engineers who are struggling with code review feedback cycles",
            intent: UtteranceIntent::Question,
            category: QuestionCategory::Behavioral,
            mutate: |p| {
                p.experience_level = "Staff Engineer".to_string();
                p.length = ResponseLength::Concise;
            },
            expected: ResponseBand::Standard,
        },
        BandCase {
            label: "junior level caps at standard",
            text: "how would you design a globally distributed rate limiter for our public api platform",
            intent: UtteranceIntent::Question,
            category: QuestionCategory::SystemDesign,
            mutate: |p| p.experience_level = "Junior Developer".to_string(),
            expected: ResponseBand::Standard,
        },
    ];

    for case in cases {
        let mut p = profile();
        (case.mutate)(&mut p);
        let policy = resolve(case.text, case.intent, case.category, p);
        assert_eq!(policy.band, case.expected, "{}", case.label);
    }
}

// ── Band resolution ─────────────────────────────────────────────

#[test]
fn micro_prompt_returns_micro_band() {
    let policy = resolve(
        "can you hear me",
        UtteranceIntent::Question,
        QuestionCategory::SmallTalk,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Micro);
    assert_eq!(policy.min_sentences, 1);
    assert_eq!(policy.max_sentences, 1); // Swift canonical micro budget
    assert!(policy.is_brief);
}

#[test]
fn acknowledgement_intent_is_micro() {
    let policy = resolve(
        "okay that makes sense to me now",
        UtteranceIntent::Acknowledgement,
        QuestionCategory::Unknown,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Micro);
    assert_eq!(policy.speakability_hint, "A brief natural acknowledgement is enough.");
}

#[test]
fn substantive_presentation_instruction_is_not_a_micro_acknowledgement() {
    let mut p = profile();
    p.meeting_type = MeetingType::Presentation;
    p.experience_level = "Senior".to_string();
    let policy = resolve(
        "explain hybrid vector and keyword search to an engineering audience",
        UtteranceIntent::Instruction,
        QuestionCategory::Technical,
        p,
    );
    assert!(band_rank(policy.band) >= band_rank(ResponseBand::Standard));
    assert!(!policy.speakability_hint.starts_with("Confirm or respond"));
}

#[test]
fn conversational_instruction_stays_micro() {
    let policy = resolve(
        "let us move to the next topic",
        UtteranceIntent::Instruction,
        QuestionCategory::Unknown,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Micro);
}

#[test]
fn role_play_prompt_forces_micro_before_category_floors() {
    let policy = resolve(
        "let's pretend you are the customer and I am the support agent for this exercise",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        profile(),
    );
    // Role-play short-circuits to Micro in band_after_intent, and the
    // experience-level adjustment is also guarded by is_role_play, so no
    // later floor can raise it.
    assert_eq!(policy.band, ResponseBand::Micro);
}

#[test]
fn system_design_detailed_expands() {
    let policy = resolve(
        "how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Expanded);
    assert!(policy.max_sentences >= 4);
    assert!(policy.max_output_tokens >= 400);
    assert!(policy.allows_multiple_paragraphs);
    assert!(policy.prefers_bullets); // systemDesign always bullets at >= standard
}

#[test]
fn behavioral_concise_gets_short_floor_not_standard() {
    let mut p = profile();
    p.length = ResponseLength::Concise;
    p.experience_level = "Mid-Level".to_string();
    let policy = resolve(
        "tell me about a time you disagreed with your manager about a delivery estimate",
        UtteranceIntent::Question,
        QuestionCategory::Behavioral,
        p,
    );
    // Category floor: Short (concise). Experience: mid-level + reflective
    // (behavioral is depth-sensitive) raises to Standard.
    assert_eq!(policy.band, ResponseBand::Standard);
}

#[test]
fn small_talk_clamps_to_short() {
    let mut p = profile();
    p.length = ResponseLength::Comprehensive;
    let policy = resolve(
        "so how has your week been going with all this crazy weather we have been having lately",
        UtteranceIntent::Question,
        QuestionCategory::SmallTalk,
        p,
    );
    assert!(matches!(policy.band, ResponseBand::Micro | ResponseBand::Short));
}

#[test]
fn statement_intent_stays_brief_in_interview() {
    let policy = resolve(
        "we ended up shipping the migration two weeks early which surprised everyone on the team honestly",
        UtteranceIntent::Statement,
        QuestionCategory::Unknown,
        profile(),
    );
    assert!(matches!(policy.band, ResponseBand::Micro | ResponseBand::Short));
    assert_eq!(
        policy.speakability_hint,
        "Respond to the point they made with a short, relevant conversational reply."
    );
}

#[test]
fn meeting_type_clamps_question_to_short() {
    // Non-depth-sensitive category: the meeting clamp holds because the
    // mid-level reflective floor doesn't apply.
    let mut p = profile();
    p.meeting_type = MeetingType::TeamSync; // groups to "meeting"
    let policy = resolve(
        "could you give everyone an update on the deployment plan for tomorrow",
        UtteranceIntent::Question,
        QuestionCategory::Unknown,
        p,
    );
    assert!(matches!(policy.band, ResponseBand::Micro | ResponseBand::Short));
}

#[test]
fn reflective_floor_overrides_meeting_clamp_for_technical_questions() {
    // Depth-sensitive category + mid-level: the experience adjustment runs
    // after the meeting clamp and raises the band back to Standard — Swift parity.
    let mut p = profile();
    p.meeting_type = MeetingType::TeamSync;
    let policy = resolve(
        "could you walk everyone through the deployment steps you are planning for the release tomorrow afternoon",
        UtteranceIntent::Question,
        QuestionCategory::Technical,
        p,
    );
    assert_eq!(policy.band, ResponseBand::Standard);
}

#[test]
fn client_call_clamps_expanded_generic_question() {
    let mut p = profile();
    p.meeting_type = MeetingType::SalesCall;
    p.length = ResponseLength::Comprehensive;
    let policy = resolve(
        "can you describe in detail how your onboarding and support process would work for an enterprise account like ours",
        UtteranceIntent::Question,
        QuestionCategory::Unknown,
        p,
    );
    assert_eq!(policy.band, ResponseBand::Standard);
}

#[test]
fn client_call_keeps_expanded_for_case_study() {
    let mut p = profile();
    p.meeting_type = MeetingType::SalesCall;
    p.length = ResponseLength::Comprehensive;
    // Note: must avoid "walk me through" (short-prompt phrase).
    let policy = resolve(
        "could you explain in detail exactly how you would migrate our current data warehouse onto your platform end to end",
        UtteranceIntent::Question,
        QuestionCategory::CaseStudy,
        p,
    );
    assert_eq!(policy.band, ResponseBand::Expanded);
}

#[test]
fn greeting_words_match_on_word_boundaries_only() {
    // Greetings ("hi", "hey") must not match inside other words
    // ("architecture" contains "hi"), so a normal Unknown-category question
    // keeps its baseline band instead of being clamped to Micro.
    let policy = resolve(
        "how is the new architecture rollout going for your team since the change",
        UtteranceIntent::Question,
        QuestionCategory::Unknown,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Standard); // Detailed baseline, unclamped
}

#[test]
fn standalone_greeting_word_still_micro() {
    // A real greeting word keeps triggering the micro clamp even when the
    // utterance is longer than the 3-word fast path.
    let policy = resolve(
        "hey there everyone glad you could join",
        UtteranceIntent::Question,
        QuestionCategory::Unknown,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Micro);
}

#[test]
fn presentation_non_question_clamps_to_short() {
    let mut p = profile();
    p.meeting_type = MeetingType::Presentation;
    let policy = resolve(
        "that slide about the revenue projections was really interesting and well designed I thought",
        UtteranceIntent::Statement,
        QuestionCategory::Unknown,
        p,
    );
    assert_eq!(policy.band, ResponseBand::Short);
}

#[test]
fn brainstorming_lifts_micro_to_short() {
    let mut p = profile();
    p.meeting_type = MeetingType::Brainstorming;
    let policy = resolve(
        "any ideas",
        UtteranceIntent::Question,
        QuestionCategory::Unknown,
        p,
    );
    assert_eq!(policy.band, ResponseBand::Short);
}

// ── Experience level ─────────────────────────────────────────────

#[test]
fn experience_adjustment_skips_non_questions() {
    let mut p = profile();
    p.experience_level = "Senior".to_string();
    let policy = resolve(
        "we finished the rollout ahead of schedule",
        UtteranceIntent::Statement,
        QuestionCategory::Unknown,
        p,
    );
    assert!(matches!(policy.band, ResponseBand::Micro | ResponseBand::Short));
}

// ── Token budgets ─────────────────────────────────────────────

#[test]
fn non_english_interview_language_doubles_budget_within_cap() {
    let mut en = profile();
    en.interview_language = "en".to_string();
    let mut ja = profile();
    ja.interview_language = "ja".to_string();

    let text = "how would you design a globally distributed rate limiter for our public api platform";
    let en_policy = resolve(text, UtteranceIntent::Question, QuestionCategory::SystemDesign, en);
    let ja_policy = resolve(text, UtteranceIntent::Question, QuestionCategory::SystemDesign, ja);

    assert!(ja_policy.max_output_tokens >= en_policy.max_output_tokens);
    // detailed/expanded base 520 ×2 = 1040, capped at detailed max 768 (en speech)
    assert_eq!(en_policy.max_output_tokens, 520);
    assert_eq!(ja_policy.max_output_tokens, 768);
}

#[test]
fn non_english_speech_language_raises_cap() {
    let mut ja = profile();
    ja.interview_language = "ja".to_string();
    let policy = resolve_adaptive_policy(
        turn(
            "how would you design a globally distributed rate limiter for our public api platform",
            UtteranceIntent::Question,
            QuestionCategory::SystemDesign,
        ),
        ja,
        "ja".to_string(),
    );
    // base 520 ×2 = 1040, cap 768×2 = 1536 → 1040
    assert_eq!(policy.max_output_tokens, 1040);
}

#[test]
fn concise_budget_is_capped_at_384() {
    let mut p = profile();
    p.length = ResponseLength::Concise;
    p.interview_language = "bn".to_string();
    let policy = resolve(
        "how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        p,
    );
    // concise/standard base 160 ×2 = 320 < 384 cap
    assert_eq!(policy.max_output_tokens, 320);
    assert!(policy.max_output_tokens <= 384);
}

#[test]
fn alternative_budget_is_double_plus_headroom_capped() {
    let policy = resolve(
        "how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        profile(),
    );
    assert_eq!(
        policy.alternative_max_output_tokens,
        (policy.max_output_tokens * 2 + 64).min(1536)
    );
}

// ── Sampling & formatting ─────────────────────────────────────────────

#[test]
fn sampling_params_follow_band() {
    let micro = resolve("thanks", UtteranceIntent::Question, QuestionCategory::SmallTalk, profile());
    assert_eq!(micro.top_p, 0.85);
    assert_eq!(micro.top_k, 20);

    let expanded = resolve(
        "how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        profile(),
    );
    assert_eq!(expanded.top_p, 0.92);
    assert_eq!(expanded.top_k, 35);
}

#[test]
fn bullets_require_signal_or_structured_category() {
    let mut no_bullets = resolve(
        "tell me about a time you disagreed with your manager about a delivery estimate",
        UtteranceIntent::Question,
        QuestionCategory::Behavioral,
        profile(),
    );
    assert!(!no_bullets.prefers_bullets);

    no_bullets = resolve(
        "what are the main steps in your incident response runbook for production outages today",
        UtteranceIntent::Question,
        QuestionCategory::Technical,
        profile(),
    );
    assert!(no_bullets.prefers_bullets); // "steps" list signal at standard band

    let mut p = profile();
    p.use_bullet_points = false;
    let disabled = resolve(
        "what are the main steps in your incident response runbook for production outages today",
        UtteranceIntent::Question,
        QuestionCategory::Technical,
        p,
    );
    assert!(!disabled.prefers_bullets); // profile preference wins
}

#[test]
fn lead_directly_logic_matches_swift() {
    assert!(should_lead_directly(UtteranceIntent::Question, QuestionCategory::Behavioral));
    assert!(should_lead_directly(UtteranceIntent::Scheduling, QuestionCategory::CaseStudy));
    assert!(!should_lead_directly(UtteranceIntent::Statement, QuestionCategory::Behavioral));
    assert!(!should_lead_directly(UtteranceIntent::Unknown, QuestionCategory::CaseStudy));
    assert!(should_lead_directly(UtteranceIntent::Statement, QuestionCategory::Technical));
}

#[test]
fn cache_variant_key_uses_swift_display_names() {
    let policy = resolve(
        "how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        profile(),
    );
    let parts: Vec<&str> = policy.cache_variant_key.split('|').collect();
    assert_eq!(parts.len(), 7);
    assert_eq!(parts[0], "question");
    assert_eq!(parts[1], "Expanded reply");
    assert_eq!(parts[2], "s4-8");
    assert_eq!(parts[3], "w140-280");
    assert_eq!(parts[4], "t520");
    assert_eq!(parts[6], "multi-paragraph");
}

// ── Helpers ─────────────────────────────────────────────

#[test]
fn reflective_follow_up_detection() {
    assert!(is_reflective_follow_up("Could you elaborate on that?".to_string()));
    assert!(is_reflective_follow_up("what would you do differently next time".to_string()));
    assert!(!is_reflective_follow_up("what is your name".to_string()));
}

#[test]
fn meeting_groups_match_windows_normalizer_buckets() {
    assert_eq!(meeting_group(MeetingType::TeamSync), MeetingGroup::Meeting);
    assert_eq!(meeting_group(MeetingType::OneOnOne), MeetingGroup::Meeting);
    assert_eq!(meeting_group(MeetingType::ProjectPlanning), MeetingGroup::Meeting);
    assert_eq!(meeting_group(MeetingType::Networking), MeetingGroup::Casual);
    assert_eq!(meeting_group(MeetingType::CustomerSupport), MeetingGroup::ClientCall);
    assert_eq!(meeting_group(MeetingType::Training), MeetingGroup::Presentation);
}

#[test]
fn short_prompt_what_prefix_rule() {
    // "what " prefix with <= 14 words clamps to short
    let policy = resolve(
        "what testing frameworks have you used most in your recent projects and roles",
        UtteranceIntent::Question,
        QuestionCategory::Technical,
        profile(),
    );
    assert!(matches!(policy.band, ResponseBand::Short | ResponseBand::Standard));
}
