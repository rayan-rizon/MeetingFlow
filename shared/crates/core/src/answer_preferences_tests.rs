use crate::{context_manager::ContextManager, models::*};

fn profile(preferences: serde_json::Value) -> UserProfile {
    let mut value = serde_json::to_value(UserProfile::default()).unwrap();
    value["answer_preferences"] = preferences;
    serde_json::from_value(value).unwrap()
}
fn turn(speaker: SpeakerLabel, text: &str) -> ConversationTurn {
    let mut turn = ConversationTurn::new(speaker, text.into(), 1.0);
    turn.utterance_intent = UtteranceIntent::Question;
    turn
}

#[test]
fn current_question_excludes_prior_human_ai_summary_and_pinned_evidence() {
    let context = ContextManager::new();
    context.set_history_snapshot(vec![turn(SpeakerLabel::Candidate, "PRIOR_SECRET: I own the launch."), turn(SpeakerLabel::Ai, "DRAFT_SECRET")], Some("SUMMARY_SECRET".into()));
    let p = profile(serde_json::json!({"context_scope":"Current question", "format":"Full answer", "delivery":"Follow tone", "missing_details":"Editable cues"}));
    let result = context.build_prompt_for_turn(turn(SpeakerLabel::Interviewer, "What is a queue?"), &p, vec![turn(SpeakerLabel::Candidate, "PIN_SECRET")], "CURRENT_SCREEN".into());
    for secret in ["PRIOR_SECRET", "DRAFT_SECRET", "SUMMARY_SECRET", "PIN_SECRET"] { assert!(!result.contains(secret), "{result}"); }
    assert!(result.contains("CURRENT_SCREEN"));
    assert!(result.contains("What is a queue?"));
}

#[test]
fn a_stored_ask_first_choice_now_gives_fill_in_cues_and_talking_points_stay_lists() {
    // "Ask me first" was retired: it stalled live answers on a typed reply.
    let p = profile(serde_json::json!({"missing_details":"Ask me first", "format":"Talking points", "delivery":"Conversational"}));
    let system = crate::context_manager::build_system_prompt(&p);
    assert!(system.contains("PERSONAL DETAILS POLICY:"));
    assert!(system.contains("give an editable story scaffold"), "{system}");
    assert!(!system.contains("**Your input needed**"), "{system}");
    assert!(!system.contains("Write in flowing prose"), "{system}");
    assert!(system.contains("talking points"), "{system}");
}

#[test]
fn preference_matrix_keeps_format_voice_and_missing_detail_instructions_consistent() {
    for format in ["Full answer", "Talking points"] {
        for delivery in ["Follow tone", "Conversational", "Polished"] {
            check_missing_policies(format, delivery);
        }
    }
}
fn check_missing_policies(format: &str, delivery: &str) {
    for missing in ["Editable cues", "Ask me first"] {
        for tone in [ResponseTone::Formal, ResponseTone::Casual, ResponseTone::Technical, ResponseTone::Executive, ResponseTone::Balanced] {
            check_preference_combination(format, delivery, missing, tone);
        }
    }
}
fn check_preference_combination(format: &str, delivery: &str, missing: &str, tone: ResponseTone) {
    let mut p = profile(serde_json::json!({"format":format,"delivery":delivery,"missing_details":missing}));
    p.tone = tone;
    let system = crate::context_manager::build_system_prompt(&p);
    // Natural speech is the casual tone alone; a stored delivery value is ignored.
    let _ = delivery;
    assert_eq!(system.contains("Talk, don't list"), tone == ResponseTone::Casual, "{tone:?}/{delivery}");
    if tone == ResponseTone::Formal { assert!(system.contains("no contractions"), "{system}"); }
    // Every missing-details value now yields fill-in cues.
    let _ = missing;
    assert!(!system.contains("**Your input needed**"), "{system}");
    let mut question = turn(SpeakerLabel::Interviewer, "Tell me about a time you handled a difficult customer.");
    question.question_category = QuestionCategory::Behavioral;
    let prompt = ContextManager::new().build_prompt_for_turn(question, &p, vec![], String::new());
    assert!(prompt.contains("give an editable story scaffold"), "{prompt}");
    if format == "Talking points" { assert!(!prompt.contains("Keep the answer in prose"), "{prompt}"); }
    let sample = crate::answer_preferences::answer_preference_preview(p);
    assert!(!sample.answer.contains("zero failed"));
    assert!(sample.details.contains("Same sample facts"));
    if format == "Talking points" { assert!(sample.answer.starts_with("• ")); }
}

#[test]
fn preference_defaults_and_profile_roundtrip_preserve_legacy_data() {
    let p = profile(serde_json::json!({}));
    assert!(!p.current_question_only());
    assert!(!p.talking_points());
    assert!(!p.conversational());
    let restored: UserProfile = serde_json::from_str(&serde_json::to_string(&p).unwrap()).unwrap();
    assert_eq!(restored.answer_preferences.unwrap().delivery, "Follow tone");
}

#[test]
fn focused_tasks_and_reference_queries_respect_current_question_scope() {
    let context = ContextManager::new();
    context.set_history_snapshot(vec![turn(SpeakerLabel::Candidate, "OLD_PRIVATE launch information")], None);
    let p = profile(serde_json::json!({"context_scope":"Current question"}));
    let t = turn(SpeakerLabel::Interviewer, "Why?");
    assert_eq!(context.reference_query_for_profile(t.clone(), &p), "Why?");
    let plan = context.build_focused_answer(crate::focused_answer::FocusedAnswerInput { task:"recap".into(), turn:t, profile:p, previous_response:String::new(), note:String::new(), note_language:None, answer_language:"en".into() }, crate::focused_answer::FocusedAnswerContext { pinned_turns: vec![turn(SpeakerLabel::Candidate,"PIN_PRIVATE")], screen_context:"CURRENT_SCREEN".into(), references:None, reference_query_vector:None, has_image:false });
    for secret in ["OLD_PRIVATE", "PIN_PRIVATE"] {
        assert!(!plan.prompt.contains(secret));
        assert!(!plan.fact_context.contains(secret));
        assert!(!plan.human_sources.iter().any(|s| s.contains(secret)));
    }
    assert!(plan.system_instruction.contains("CURRENT TASK overrides the normal answer format"));
}

#[test]
fn talking_points_survive_the_production_finalizer() {
    let mut p = profile(serde_json::json!({"format":"Talking points"}));
    p.meeting_type = MeetingType::SalesCall;
    let points = "• Checklist complete\n• Testing next";
    assert_eq!(crate::response_text_processor::finalize_response_text(points.into(), turn(SpeakerLabel::Interviewer,"What is the update?"), p, None), points);
}

#[test]
fn shared_preview_varies_length_and_tone_without_changing_the_sample_facts() {
    let mut p = UserProfile::default();
    p.use_bullet_points = false;
    p.length = ResponseLength::Concise;
    let concise = crate::answer_preferences::answer_preference_preview(p.clone());
    p.length = ResponseLength::Comprehensive;
    let full = crate::answer_preferences::answer_preference_preview(p.clone());
    assert!(full.answer.len() > concise.answer.len());
    assert_eq!(full.details, concise.details);
    let mut voices = std::collections::HashSet::new();
    for tone in [ResponseTone::Balanced, ResponseTone::Casual, ResponseTone::Formal, ResponseTone::Technical, ResponseTone::Executive] {
        p.tone = tone;
        voices.insert(crate::answer_preferences::answer_preference_preview(p.clone()).answer);
    }
    assert_eq!(voices.len(), 5);
}

#[test]
fn talking_points_receives_the_effective_simple_language_setting() {
    let mut p = profile(serde_json::json!({"format":"Talking points"}));
    p.simple_language = true;
    let system = crate::context_manager::build_system_prompt(&p);
    assert!(system.contains("Speak plainly. Explain unfamiliar terms"), "{system}");
    p.simple_language = false;
    assert!(!crate::context_manager::build_system_prompt(&p).contains("Speak plainly. Explain unfamiliar terms"));
    p.meeting_type = MeetingType::SalesCall;
    assert!(crate::context_manager::build_system_prompt(&p).contains("Speak plainly. Explain unfamiliar terms"));
}

fn chip(task: &str, preferences: serde_json::Value, meeting: MeetingType) -> crate::focused_answer::FocusedAnswerPlan {
    let context = ContextManager::new();
    context.set_history_snapshot(vec![
        turn(SpeakerLabel::Interviewer, "Let's ship the beta on Friday, agreed?"),
        turn(SpeakerLabel::Candidate, "Agreed, Friday it is."),
    ], None);
    let mut p = profile(preferences);
    p.meeting_type = meeting;
    context.build_focused_answer(
        crate::focused_answer::FocusedAnswerInput { task: task.into(), turn: turn(SpeakerLabel::Interviewer, "Anything else?"), profile: p,
            previous_response: "Sounds good.".into(), note: String::new(), note_language: None, answer_language: "en".into() },
        crate::focused_answer::FocusedAnswerContext { pinned_turns: vec![], screen_context: String::new(), references: None, reference_query_vector: None, has_image: false })
}

/// A chip's evidence carried the ordinary answer's own rules (fill-in policy,
/// natural tone, "Your answer:"), which contradicted the chip's task.
#[test]
fn chip_evidence_carries_no_ordinary_answer_rules() {
    for task in ["shorter", "giveexample", "moretechnical", "strongerresult", "clarify", "discovery",
        "handleobjection", "nextstep", "recap", "decision", "action", "note"] {
        for prefs in [serde_json::json!({"missing_details":"Ask me first","delivery":"Conversational"}),
            serde_json::json!({"missing_details":"Editable cues","delivery":"Conversational","format":"Talking points"})] {
            let plan = chip(task, prefs, MeetingType::BusinessMeeting);
            let context = plan.prompt.split("<task_context>").nth(1).unwrap().split("</task_context>").next().unwrap();
            for rule in ["PERSONAL DETAILS POLICY", "NATURAL TONE", "ANSWER EVIDENCE CONTRACT", "Your answer:", "Your brief reply:", "CURRENT RESPONSE MODE"] {
                assert!(!context.contains(rule), "{task}: {rule} in {context}");
            }
            assert!(context.contains("Agreed, Friday it is."), "{task}");
            assert!(context.contains("Anything else?"), "{task}");
            assert!(!plan.system_instruction.contains("CURRENT RESPONSE MODE is the sole"), "{task}");
        }
    }
}

/// Extraction chips have a fixed format: no spoken voice, answer formatting or
/// fill-in scaffolds, whatever the delivery and missing-detail settings.
#[test]
fn extraction_chips_drop_voice_format_and_scaffolds() {
    for task in ["recap", "decision", "action"] {
        for missing in ["Ask me first", "Editable cues"] {
            let plan = chip(task, serde_json::json!({"missing_details": missing, "delivery":"Conversational", "format":"Talking points"}), MeetingType::Casual);
            let system = &plan.system_instruction;
            for rule in ["YOUR VOICE", "Talk, don't list", "ANSWER FORMAT", "Your input needed", "«your situation»", "EVIDENCE EXAMPLES", "NO PERSONAL BACKGROUND"] {
                assert!(!system.contains(rule), "{task}/{missing}: {rule}");
            }
            assert!(system.contains("This task reports only what participants said"), "{task}");
        }
    }
    let answer = chip("shorter", serde_json::json!({"delivery":"Conversational"}), MeetingType::Casual);
    assert!(answer.system_instruction.contains("YOUR VOICE"));
}

/// "Add example" and "Stronger result" now defer to the user's missing-details
/// choice instead of contradicting it.
#[test]
fn example_and_result_chips_follow_the_personal_details_policy() {
    for task in ["giveexample", "strongerresult"] {
        let plan = chip(task, serde_json::json!({"missing_details":"Ask me first"}), MeetingType::Interview);
        assert!(plan.prompt.contains("follow PERSONAL DETAILS POLICY"), "{task}");
        assert!(!plan.prompt.contains("keep it general and transparent"), "{task}");
        assert!(plan.system_instruction.contains("«your situation»"), "{task}");
        assert!(!plan.system_instruction.contains("Your input needed"), "{task}");
        assert!(plan.system_instruction.contains("never evidence, confidentiality or the PERSONAL DETAILS POLICY"), "{task}");
    }
}

#[test]
fn fill_in_cues_are_distinct_in_first_seen_order() {
    let cues = crate::answer_preferences::fill_in_cues(vec![
        "I'm «your name», and I enjoy «your hobbies».".into(),
        "My notice period is «your  notice period». I enjoy «Your hobbies».".into(),
        "No cues here, and an unclosed «your".into(),
    ]);
    assert_eq!(cues, vec!["your name", "your hobbies", "your notice period"]);
}

#[test]
fn personal_details_policy_uses_supplied_facts_and_keeps_scaffold_for_recounts_only() {
    let policy = crate::answer_preferences::missing_details_policy(&profile(serde_json::json!({})));
    assert!(policy.contains("Supplied facts come first"));
    assert!(policy.contains("nothing relevant is supplied"));
    assert!(policy.contains("current event, incident or project that the supplied facts do not describe, never use the scaffold"));
}

#[test]
fn every_non_default_tone_repeats_itself_right_before_the_reply() {
    for (tone, marker) in [(ResponseTone::Formal, "TONE: formal"), (ResponseTone::Technical, "TONE: technical"), (ResponseTone::Executive, "TONE: executive"), (ResponseTone::Casual, "NATURAL TONE")] {
        let mut p = profile(serde_json::json!({}));
        p.tone = tone;
        assert!(crate::answer_preferences::delivery_reminder(&p).contains(marker), "{tone:?}");
    }
    let mut p = profile(serde_json::json!({}));
    p.tone = ResponseTone::Balanced;
    assert!(crate::answer_preferences::delivery_reminder(&p).is_empty());
}

#[test]
fn a_skill_the_profile_never_mentions_is_bridged_not_claimed_or_denied() {
    let policy = crate::answer_preferences::missing_details_policy(&profile(serde_json::json!({})));
    assert!(policy.contains("neither claim nor deny it"));
    assert!(policy.contains("closest real experience"));
    assert!(policy.contains("Never assume a yes"));
    assert!(policy.contains("«your certification, if any»"));
}
