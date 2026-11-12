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
    assert!(system.contains("write the real answer to this question in the user's voice and put a cue only where the missing fact goes"), "{system}");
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
    // The policy is sent once, in the cached system prompt.
    assert!(system.contains("write the real answer to this question in the user's voice and put a cue only where the missing fact goes"), "{system}");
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
            for rule in ["YOUR VOICE", "Talk, don't list", "ANSWER FORMAT", "Your input needed", "put a cue only where the missing fact goes", "EVIDENCE EXAMPLES", "CUE ANSWER EXAMPLE", "NO PERSONAL BACKGROUND"] {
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
        assert!(plan.prompt.contains("follows PERSONAL DETAILS POLICY"), "{task}");
        assert!(!plan.prompt.contains("keep it general and transparent"), "{task}");
        assert!(plan.system_instruction.contains("put a cue only where the missing fact goes"), "{task}");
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
fn personal_details_policy_states_one_principle_for_every_missing_fact() {
    let policy = crate::answer_preferences::missing_details_policy(&profile(serde_json::json!({})));
    assert!(policy.contains("slot inside a spoken sentence"));
    assert!(policy.contains("put a cue only where the missing fact goes"));
    assert!(policy.contains("named for the exact thing it stands for in this question"));
    assert!(policy.contains("assert nothing unknown"));
    assert!(policy.contains("A supplied fact is used only when it answers what this question asks"));
    assert!(policy.contains("write the answer exactly as if none were supplied"));
    assert!(policy.contains("never a fact about the other person"));
    assert!(policy.contains("the answer itself, not a description of one"));
    assert!(policy.contains("each part the question asks for gets its own finished sentence and cue"));
    assert!(policy.contains("never says the user lacks an example"));
    assert!(policy.contains("live state of something in this meeting"));
    assert!(policy.contains("never so for the user's own past"));
}

/// The old policy prescribed one sentence for every past-experience question. It
/// must not come back in the policy, the examples, the no-background clause, the
/// answer-time reminder or the settings preview.
#[test]
fn no_fixed_story_scaffold_appears_anywhere_in_the_prompt_or_preview() {
    let fixed = "When «your situation» happened, I «your actions». The result was «your outcome».";
    let p = profile(serde_json::json!({}));
    let system = crate::context_manager::build_system_prompt(&p);
    let mut question = turn(SpeakerLabel::Interviewer, "Tell me about the project you're proud of.");
    question.question_category = QuestionCategory::Behavioral;
    let user = ContextManager::new().build_prompt_for_turn(question, &p, vec![], String::new());
    for text in [&system, &user] {
        assert!(!text.contains(fixed), "{text}");
        assert!(!text.contains("story scaffold"), "{text}");
        assert!(!text.contains("«your situation»"), "{text}");
        assert!(!text.contains("The scaffold is the whole reply"), "{text}");
    }
    // The policy is sent once, in the cached system prompt.
    assert!(system.contains("put a cue only where the missing fact goes"), "{system}");
    // The illustration shows question-shaped cues and says it is only an illustration.
    assert!(system.contains("«your project»") && system.contains("«your part in it»") && system.contains("«your result»"), "{system}");
    assert!(system.contains("never wording to reuse"), "{system}");
    let preview = crate::answer_preferences::answer_preference_preview(p);
    assert!(!preview.missing_example.contains(fixed) && preview.missing_example.contains("«your project»"), "{}", preview.missing_example);
    assert!(preview.missing_example.starts_with("Missing past example:"));
}

/// A résumé never covers every question, so the picture of a cue answer goes to
/// every profile; the no-background examples and clause stay for empty profiles.
#[test]
fn the_cue_answer_example_is_sent_with_every_profile() {
    let mut with_resume = profile(serde_json::json!({}));
    with_resume.resume_text = "Backend engineer, 5 years. Led the checkout project.".into();
    let system = crate::context_manager::build_system_prompt(&with_resume);
    assert!(system.contains("CUE ANSWER EXAMPLE"), "{system}");
    // An interview profile with background gets both forms side by side (the label
    // form for "no background", the anchored draft for "background present").
    assert!(system.contains("«what you disagreed on»") && system.contains("«whether to release the change all at once or in steps»"), "{system}");
    assert!(system.contains("Invalid: I don't have an example."), "{system}");
    // A meeting where no anecdote is drafted keeps the label-only picture.
    let mut call = with_resume.clone();
    call.meeting_type = MeetingType::SalesCall;
    let call_system = crate::context_manager::build_system_prompt(&call);
    assert!(call_system.contains("«what you disagreed on»") && call_system.contains("«your part in it»") && !call_system.contains("Background supplied"), "{call_system}");
    assert!(!system.contains("NO PERSONAL BACKGROUND WAS PROVIDED") && !system.contains("EVIDENCE EXAMPLES"), "{system}");
    let empty = crate::context_manager::build_system_prompt(&profile(serde_json::json!({})));
    assert!(empty.contains("CUE ANSWER EXAMPLE") && empty.contains("EVIDENCE EXAMPLES") && empty.contains("NO PERSONAL BACKGROUND WAS PROVIDED"));
}

/// A requested past story and the live state of the meeting are different cases,
/// and the prompt must not blur them: no sentence may treat a supplied "incident"
/// as the example asked for, and the evidence contract is conditional on the
/// supplied facts containing what the question asks.
#[test]
fn past_story_rules_do_not_share_words_with_the_live_state_rule() {
    let mut p = profile(serde_json::json!({}));
    p.resume_text = "Backend engineer. Led the checkout project.".into();
    p.meeting_type = MeetingType::Interview;
    let system = crate::context_manager::build_system_prompt(&p);
    let mut question = turn(SpeakerLabel::Interviewer, "Tell me about a time you failed.");
    question.question_category = QuestionCategory::Behavioral;
    let user = ContextManager::new().build_prompt_for_turn(question, &p, vec![], String::new());
    for text in [&system, &user] {
        assert!(!text.contains("supplied incident") && !text.contains("incident is supplied"), "{text}");
        assert!(!text.contains("current event, incident"), "{text}");
        assert!(!text.contains("missing details remain unknown"), "{text}");
    }
    // The evidence contract is static and sits in the cached system prompt.
    assert!(system.contains("When the supplied facts contain what the question asks, answer from them"), "{system}");
    assert!(system.contains("only when they are that example"), "{system}");
    assert!(system.contains("only when they are the example asked for"), "{system}");
}

/// The label form (empty profile, or a meeting that does not draft anecdotes) is the
/// policy as it was; the drafting form has its own pin in `assumed_parts_tests`.
#[test]
fn personal_details_policy_is_no_longer_than_the_scaffold_version() {
    // 2130 before the stakes rule (≈590 chars) moved to the head of the policy;
    // the policy is now sent once instead of twice, so the prompt is shorter overall.
    const OLD_POLICY_CHARS: usize = 2980; // + the one-line own-past rule (≈230)
    let policy = crate::answer_preferences::missing_details_policy(&profile(serde_json::json!({})));
    assert!(policy.chars().count() <= OLD_POLICY_CHARS, "{}", policy.chars().count());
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
    let reminder = crate::answer_preferences::delivery_reminder(&p);
    assert!(reminder.contains("PLAIN SPEECH") && reminder.contains("contractions") && !reminder.contains("TONE:"));
}

#[test]
fn plain_speech_reaches_every_tone_and_only_formal_forbids_contractions() {
    for tone in [ResponseTone::Formal, ResponseTone::Casual, ResponseTone::Technical, ResponseTone::Executive, ResponseTone::Balanced] {
        let mut p = profile(serde_json::json!({}));
        p.tone = tone;
        let r = crate::answer_preferences::delivery_reminder(&p);
        assert_eq!(r.matches("PLAIN SPEECH").count(), 1, "{tone:?}");
        assert_eq!(r.contains("Use contractions"), tone != ResponseTone::Formal, "{tone:?}");
    }
}

#[test]
fn a_skill_the_profile_never_mentions_is_bridged_not_claimed_or_denied() {
    let policy = crate::answer_preferences::missing_details_policy(&profile(serde_json::json!({})));
    assert!(policy.contains("neither claim nor deny it"));
    assert!(policy.contains("closest real experience"));
    assert!(policy.contains("Never assume a yes"));
    assert!(policy.contains("«your certification, if any»"));
}
