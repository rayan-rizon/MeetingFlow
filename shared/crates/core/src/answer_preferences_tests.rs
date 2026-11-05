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
fn ask_first_and_talking_points_have_no_competing_scaffold_or_prose_rules() {
    let p = profile(serde_json::json!({"missing_details":"Ask me first", "format":"Talking points", "delivery":"Conversational"}));
    let system = crate::context_manager::build_system_prompt(&p);
    assert!(system.contains("PERSONAL DETAILS POLICY:"));
    assert!(!system.contains("give an editable story scaffold"), "{system}");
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
    if delivery == "Conversational" { assert!(!system.contains("no contractions"), "{system}"); }
    if delivery == "Polished" { assert!(!system.contains("contractions are allowed"), "{system}"); }
    if missing == "Ask me first" {
        assert!(system.contains("**Your input needed**"));
        assert!(!system.contains("Valid scaffold:"));
    }
    let mut question = turn(SpeakerLabel::Interviewer, "Tell me about a time you handled a difficult customer.");
    question.question_category = QuestionCategory::Behavioral;
    let prompt = ContextManager::new().build_prompt_for_turn(question, &p, vec![], String::new());
    if missing == "Ask me first" { assert!(!prompt.contains("give an editable story scaffold"), "{prompt}"); }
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
    assert!(!p.ask_for_details());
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
    assert!(plan.system_instruction.contains("current task overrides the normal answer format"));
}

#[test]
fn input_request_and_talking_points_survive_the_production_finalizer() {
    let p = profile(serde_json::json!({"missing_details":"Ask me first","format":"Talking points"}));
    let request = "**Your input needed**\nWhich real incident would you like to use?";
    assert_eq!(crate::response_text_processor::finalize_response_text(request.into(), turn(SpeakerLabel::Interviewer,"Tell me about yourself."), p, None), request);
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
fn ask_first_does_not_infer_missing_human_facts_from_an_empty_profile() {
    // The finalizer has no conversation evidence. Missing resume/profile text
    // cannot prove that an answer based on the user's earlier speech is unknown.
    let p = profile(serde_json::json!({"missing_details":"Ask me first"}));
    let answer = "My name is Leena.";
    assert_eq!(crate::response_text_processor::finalize_response_text(answer.into(), turn(SpeakerLabel::Interviewer, "What is your name?"), p, None), answer);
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
