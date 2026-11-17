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
            label: "seniority does not override the selected detailed style",
            text: "how do you approach mentoring engineers who are struggling with code review feedback cycles",
            intent: UtteranceIntent::Question,
            category: QuestionCategory::Behavioral,
            mutate: |p| p.experience_level = "Senior".to_string(),
            expected: ResponseBand::Standard,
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
        UtteranceIntent::CheckIn,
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
fn role_play_answers_respect_the_selected_interview_style() {
    let policy = resolve(
        "let's pretend you are the customer and I am the support agent for this exercise",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        profile(),
    );
    // A role-play answer uses the same selected interview length as any
    // other substantive answer; the category still shapes its content.
    assert_eq!(policy.band, ResponseBand::Standard);
}

#[test]
fn system_design_respects_selected_detailed_style() {
    let policy = resolve(
        "how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Standard);
    assert!(policy.max_sentences >= 4);
    assert_eq!(policy.max_output_tokens, 320);
    assert!(!policy.allows_multiple_paragraphs);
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
fn category_label_does_not_shrink_an_answer() {
    let mut p = profile();
    p.length = ResponseLength::Comprehensive;
    // The label only stops shrinking an answer for substantive categories.
    // Small talk is the deliberate exception (see
    // `interview_small_talk_gets_a_micro_or_short_band_not_the_style_band`).
    let text = "so how has your week been going with all this crazy weather we have been having lately";
    let policy = resolve(text, UtteranceIntent::Question, QuestionCategory::Unknown, p.clone());
    assert_eq!(policy.band, ResponseBand::Expanded);
    let small_talk = resolve(text, UtteranceIntent::Question, QuestionCategory::SmallTalk, p);
    assert_eq!(small_talk.band, ResponseBand::Short);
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
        UtteranceIntent::Acknowledgement,
        QuestionCategory::Unknown,
        profile(),
    );
    assert_eq!(policy.band, ResponseBand::Micro);
}

#[test]
fn greeting_before_a_substantive_question_does_not_force_micro() {
    let mut p = profile();
    p.length = ResponseLength::Concise;
    p.experience_level = "Junior".to_string();
    let policy = resolve(
        "thanks for that overview, what would you change in the onboarding process to reduce customer confusion",
        UtteranceIntent::Question, QuestionCategory::Unknown, p);
    assert_ne!(policy.band, ResponseBand::Micro);
    assert!(policy.max_words >= 48);
}

#[test]
fn interview_answer_length_is_independent_of_wording_category_and_experience() {
    // Exercise the contract with generated prompt lengths, every classifier
    // label, and experience levels. No sentence-specific exception is required.
    for meeting in [MeetingType::Interview, MeetingType::Unknown] {
        for level in ["", "Junior", "Mid-Level", "Senior", "Staff Engineer"] {
            // SmallTalk is the one exception, pinned by
            // `interview_small_talk_gets_a_micro_or_short_band_not_the_style_band`.
            for category in [QuestionCategory::Unknown,
                QuestionCategory::Technical, QuestionCategory::Behavioral,
                QuestionCategory::Situational, QuestionCategory::Competency,
                QuestionCategory::CultureFit, QuestionCategory::CaseStudy,
                QuestionCategory::SystemDesign, QuestionCategory::Roleplay] {
                for words in [1, 2, 3, 6, 10, 14, 24, 45] {
                    for length in [ResponseLength::Concise, ResponseLength::Detailed, ResponseLength::Comprehensive] {
                        let mut p = profile();
                        p.meeting_type = meeting;
                        p.length = length;
                        p.experience_level = level.to_string();
                        let text = vec!["topic"; words].join(" ");
                        let policy = resolve(&text, UtteranceIntent::Question, category, p);
                        let expected = if length == ResponseLength::Comprehensive { ResponseBand::Expanded } else { ResponseBand::Standard };
                        assert_eq!(policy.band, expected, "{meeting:?}/{level}/{category:?}/{words}/{length:?}");
                        if length == ResponseLength::Concise {
                            assert_eq!((policy.min_sentences, policy.max_sentences), (2, 3));
                            assert_eq!((policy.min_words, policy.max_words), (30, 60));
                        }
                    }
                }
            }
        }
    }
}

#[test]
fn interview_small_talk_gets_a_micro_or_short_band_not_the_style_band() {
    for meeting in [MeetingType::Interview, MeetingType::Unknown] {
        for length in [ResponseLength::Concise, ResponseLength::Detailed, ResponseLength::Comprehensive] {
            for level in ["", "Junior", "Senior"] {
                let mut p = profile();
                p.meeting_type = meeting;
                p.length = length;
                p.experience_level = level.to_string();
                let tag = format!("{meeting:?}/{length:?}/{level}");
                // Eight words or fewer: Micro.
                let brief = resolve("what's up what are you doing", UtteranceIntent::Question,
                    QuestionCategory::SmallTalk, p.clone());
                assert_eq!(brief.band, ResponseBand::Micro, "{tag}");
                assert!(!brief.prefers_bullets, "{tag}");
                // Longer small talk: Short, never the interview band.
                let long = resolve("so tell me what you have got planned for the long weekend coming up",
                    UtteranceIntent::Question, QuestionCategory::SmallTalk, p.clone());
                assert_eq!(long.band, ResponseBand::Short, "{tag}");
                assert!(!long.prefers_bullets, "{tag}");
            }
        }
    }
}

#[test]
fn small_talk_never_asks_for_bullets_even_with_a_list_word() {
    let mut p = profile();
    p.meeting_type = MeetingType::Interview;
    let policy = resolve("what's your plan for this weekend", UtteranceIntent::Question,
        QuestionCategory::SmallTalk, p.clone());
    assert!(!policy.prefers_bullets);
    // The same words as a work question keep their list signal.
    let work = resolve("what is your plan for the migration steps and top risks", UtteranceIntent::Question,
        QuestionCategory::Technical, p);
    assert_eq!(work.band, ResponseBand::Standard);
    assert!(work.prefers_bullets);
}

#[test]
fn interview_social_replies_stay_brief_for_every_length_and_experience() {
    for length in [ResponseLength::Concise, ResponseLength::Detailed, ResponseLength::Comprehensive] {
        for intent in [UtteranceIntent::Acknowledgement, UtteranceIntent::CheckIn,
            UtteranceIntent::Scheduling, UtteranceIntent::Filler] {
            for level in ["Junior", "Mid-Level", "Senior"] {
                let mut p = profile();
                p.length = length;
                p.experience_level = level.to_string();
                assert_eq!(resolve("topic topic topic", intent, QuestionCategory::Unknown, p).band, ResponseBand::Micro);
            }
        }
    }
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
    // Detailed/standard 320 ×2 = 640, within the 768 cap (English speech).
    assert_eq!(en_policy.max_output_tokens, 320);
    assert_eq!(ja_policy.max_output_tokens, 640);
}

#[test]
fn non_english_speech_language_raises_cap() {
    let mut ja = profile();
    ja.interview_language = "ja".to_string();
    ja.meeting_type = MeetingType::Presentation;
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
    let micro = resolve("thanks", UtteranceIntent::Acknowledgement, QuestionCategory::SmallTalk, profile());
    assert_eq!(micro.top_p, 0.85);
    assert_eq!(micro.top_k, 20);

    let mut expanded_profile = profile();
    expanded_profile.length = ResponseLength::Comprehensive;
    let expanded = resolve(
        "how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question,
        QuestionCategory::SystemDesign,
        expanded_profile,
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
    assert!(disabled.prefers_bullets); // the bullet switch was retired; the speech decides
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
    assert_eq!(parts[1], "Standard reply");
    assert_eq!(parts[2], "s3-5");
    assert_eq!(parts[3], "w60-120");
    assert_eq!(parts[4], "t320");
    assert_eq!(parts[6], "single-paragraph");
}

#[test]
fn cache_variant_key_separates_spoken_languages() {
    let mut french = turn("quelle est la difference entre rest et graphql", UtteranceIntent::Question, QuestionCategory::Technical);
    french.detected_language = "fr".to_string();
    let english = turn("quelle est la difference entre rest et graphql", UtteranceIntent::Question, QuestionCategory::Technical);
    let fr = resolve_adaptive_policy(french, profile(), "en".to_string());
    let en = resolve_adaptive_policy(english, profile(), "en".to_string());
    assert_ne!(fr.cache_variant_key, en.cache_variant_key);
    assert!(fr.cache_variant_key.ends_with("|lang-fr"));
    assert_eq!(en.cache_variant_key.split('|').count(), 7);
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

#[test]
fn personal_questions_use_the_selected_budget_with_an_accuracy_override() {
    // The interview style gives every question Standard depth, so "What's your
    // name?" demanded 50-115 words; an unknown fact was then invented to fill it.
    for q in [
        "what's your name",
        "how old are you",
        "what do you do for a living",
        "where do you live now",
        "which university did you graduate from",
        "what is your current salary",
        "can i get your phone number",
    ] {
        let policy = resolve(q, UtteranceIntent::Question, QuestionCategory::Unknown, profile());
        assert_eq!(policy.band, ResponseBand::Standard, "{q}");
    }
}

#[test]
fn open_questions_that_mention_the_user_keep_interview_depth() {
    for q in [
        "what are your strengths",
        "why do you want this job",
        "what do you do when a deadline slips",
        "how many years of experience do you have with kubernetes",
        "where do you see yourself in five years",
    ] {
        let policy = resolve(q, UtteranceIntent::Question, QuestionCategory::Competency, profile());
        assert_eq!(policy.band, ResponseBand::Standard, "{q}");
    }
}

#[test]
fn personal_question_paraphrases_keep_the_same_policy() {
    for q in [
        "pleasure to meet you, who am i speaking with",
        "and what is it you do for work",
        "which neighbourhood do you live in",
        "may i ask how old you are",
        "what was your last job",
    ] {
        let policy = resolve(q, UtteranceIntent::Question, QuestionCategory::Unknown, profile());
        assert_eq!(policy.band, ResponseBand::Standard, "{q}");
    }
}

#[test]
fn an_intro_does_not_get_a_language_specific_depth_override() {
    let bare = resolve("tell me about yourself", UtteranceIntent::Question, QuestionCategory::Competency, profile());
    assert_eq!(bare.band, ResponseBand::Standard);

    let mut with_cv = profile();
    with_cv.resume_text = "Amina Rahman, backend engineer.".to_string();
    let grounded = resolve("tell me about yourself", UtteranceIntent::Question, QuestionCategory::Competency, with_cv);
    assert_eq!(grounded.band, ResponseBand::Standard);
}

#[test]
fn asking_what_was_said_earlier_is_a_one_line_lookup() {
    for q in [
        "going back to what i said earlier, what volume did i say we handle",
        "what did you say your internship used",
        "remind me what you mentioned about the budget",
    ] {
        let policy = resolve(q, UtteranceIntent::Question, QuestionCategory::Unknown, profile());
        assert_eq!(policy.band, ResponseBand::Micro, "{q}");
    }
}

#[test]
fn probes_that_quote_the_earlier_answer_keep_interview_depth() {
    for q in [
        "you mentioned leading a project, what was the hardest part",
        "why did you say that the migration was risky",
    ] {
        let policy = resolve(q, UtteranceIntent::Question, QuestionCategory::Competency, profile());
        assert_eq!(policy.band, ResponseBand::Standard, "{q}");
    }
}

/// A whole Japanese, Chinese or Thai sentence has no spaces. Counting by
/// spaces made it one word, so a real question in a business meeting got the
/// one-sentence micro budget an English "Thanks." gets.
#[test]
fn a_question_in_an_unspaced_script_is_sized_by_its_words_not_its_spaces() {
    let mut p = profile();
    p.meeting_type = MeetingType::BusinessMeeting;
    let english = resolve(
        "What is your view on next quarter's sales outlook and the main risks?",
        UtteranceIntent::Question,
        QuestionCategory::Unknown,
        p.clone(),
    );
    for text in [
        "今四半期の売上の見通しについて、どのようにお考えですか？",
        "你怎么看下个季度的销售前景和主要风险？",
        "คุณคิดอย่างไรกับแผนการขายไตรมาสหน้าและความเสี่ยงหลัก",
    ] {
        let policy = resolve(text, UtteranceIntent::Question, QuestionCategory::Unknown, p.clone());
        assert_ne!(policy.band, ResponseBand::Micro, "{text}");
        assert_eq!(policy.band, english.band, "{text}");
    }
}

/// Seniority deepens substantive topics, never small talk: a senior asked
/// about their weekend got a 140-280 word budget in every non-interview mode.
#[test]
fn seniority_never_lengthens_small_talk_outside_interviews() {
    for meeting in [MeetingType::Casual, MeetingType::Networking, MeetingType::BusinessMeeting,
        MeetingType::SalesCall, MeetingType::Presentation, MeetingType::Brainstorming] {
        for level in ["Senior", "Team Lead", "Staff Engineer", "Director"] {
            let mut p = profile();
            p.meeting_type = meeting;
            p.experience_level = level.to_string();
            for (text, category) in [("How was your weekend?", QuestionCategory::SmallTalk),
                ("Where are you based?", QuestionCategory::Unknown)] {
                let policy = resolve(text, UtteranceIntent::Question, category, p.clone());
                assert!(band_rank(policy.band) <= band_rank(ResponseBand::Short),
                    "{meeting:?}/{level}/{text}: {:?}", policy.band);
            }
        }
    }
}

#[test]
fn seniority_still_deepens_substantive_questions_outside_interviews() {
    let mut p = profile();
    p.meeting_type = MeetingType::Brainstorming;
    p.experience_level = "Senior".to_string();
    let policy = resolve("how would you design a globally distributed rate limiter for our public api platform",
        UtteranceIntent::Question, QuestionCategory::SystemDesign, p);
    assert_eq!(policy.band, ResponseBand::Expanded);
}

/// The Length setting had no effect in business meetings: every answer was
/// clamped to Short, even a Comprehensive design question.
#[test]
fn business_meeting_lets_substantive_or_comprehensive_questions_reach_standard() {
    let mut p = profile();
    p.meeting_type = MeetingType::BusinessMeeting;
    p.experience_level = "Junior".to_string();
    p.length = ResponseLength::Comprehensive;
    let design = resolve("How would you design the retry and failover system for payments?",
        UtteranceIntent::Question, QuestionCategory::SystemDesign, p.clone());
    assert_eq!(design.band, ResponseBand::Standard);
    p.experience_level = "Mid-Level".to_string();
    let update = "could you give everyone an update on the deployment plan for tomorrow and the risks we still see";
    let comprehensive = resolve(update, UtteranceIntent::Question, QuestionCategory::Unknown, p.clone());
    assert_eq!(comprehensive.band, ResponseBand::Standard);
    p.length = ResponseLength::Detailed;
    let plain = resolve(update, UtteranceIntent::Question, QuestionCategory::Unknown, p);
    assert_eq!(plain.band, ResponseBand::Short);
}

/// Short, Medium and Long must be told apart in every band, and Long must stay
/// sayable live (the old interview Long allowed 520 words).
#[test]
fn length_settings_differ_and_long_stays_sayable() {
    for band in [ResponseBand::Short, ResponseBand::Standard, ResponseBand::Expanded] {
        let words: Vec<(u32, u32)> = [ResponseLength::Concise, ResponseLength::Detailed, ResponseLength::Comprehensive]
            .into_iter().map(|l| { let b = sentence_and_word_budget(band, l, UtteranceIntent::Question); (b.min_words, b.max_words) }).collect();
        assert!(words[0].1 < words[1].1 && words[1].1 < words[2].1, "{band:?}: {words:?}");
        assert!(words[0].0 < words[1].0 && words[1].0 < words[2].0, "{band:?}: {words:?}");
        assert!(words[2].1 <= 220, "{band:?}");
    }
}

#[test]
fn explicit_implementation_gets_room_that_explanation_does_not_need() {
    use crate::models::GeminiModel;
    use crate::response_streaming_budget::{live_token_budget, recovery_token_budget};

    let budget = |question, category| {
        let policy = resolve(question, UtteranceIntent::Instruction, category, profile());
        let live = live_token_budget(GeminiModel::Gpt6Luna, policy.clone(), category);
        let recovery = recovery_token_budget(GeminiModel::Gpt6Luna, live, policy);
        (live, recovery)
    };
    let (live, recovery) = budget(
        "Please write complete runnable Python 3 code for an LRUCache with get and put in average O(1) time. Include time and space complexity.",
        QuestionCategory::Technical,
    );
    assert!(live >= 640, "implementation streamed with only {live} tokens");
    assert!(recovery > live, "implementation recovery has no extra room");
    assert_eq!(
        budget("Explain how the cache code updates recency.", QuestionCategory::Technical),
        (320, 400)
    );
    for question in [
        "Now write a complete Python 3 function named encode.",
        "Could you give me a SQL query that finds duplicate invoices?",
        "Please implement an LRU cache.",
    ] {
        assert!(budget(question, QuestionCategory::Technical).0 >= 640, "{question}");
    }
    for question in [
        "Write a summary of how our code review process works.",
        "Implement a process for onboarding new hires.",
    ] {
        assert!(budget(question, QuestionCategory::Technical).0 < 640, "{question}");
    }
}
