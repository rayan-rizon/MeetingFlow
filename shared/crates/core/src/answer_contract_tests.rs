//! Regression cases captured by the November 4 prompt audit. No provider calls.
use crate::{
    context_manager::{build_system_prompt, ContextManager},
    models::*,
    resolve_adaptive_policy,
};

fn question(text: &str) -> ConversationTurn {
    let mut turn = ConversationTurn::new(SpeakerLabel::Interviewer, text.into(), 1.0);
    turn.utterance_intent = UtteranceIntent::Question;
    turn.question_category = QuestionCategory::Technical;
    turn
}

#[test]
fn standalone_short_question_does_not_expand_an_unrelated_answer() {
    let context = ContextManager::new();
    context.set_history_snapshot(
        vec![ConversationTurn::new(
            SpeakerLabel::Ai,
            "I mentor colleagues by reviewing their first attempt.".into(),
            1.0,
        )],
        None,
    );
    let prompt = context.build_prompt_for_turn(
        question("Why Rust?"),
        &UserProfile::default(),
        vec![],
        String::new(),
    );
    assert!(!prompt.contains("brief continuation prompt"), "{prompt}");
}

#[test]
fn role_substrings_do_not_create_an_unstated_profession() {
    for role in [
        "Recruiter",
        "Equipment Manager",
        "Business Development Manager",
    ] {
        let prompt = build_system_prompt(&UserProfile {
            role: role.into(),
            ..UserProfile::default()
        });
        assert!(!prompt.contains("ROLE OPENING LENS:"), "{role}: {prompt}");
        assert!(
            !prompt.contains("engineering team's hands"),
            "a title does not establish inability to perform a requested task"
        );
    }
}

#[test]
fn substrings_inside_words_do_not_request_a_list() {
    for text in ["What is a desktop?", "Why is the stopping distance longer?"] {
        let policy = resolve_adaptive_policy(question(text), UserProfile::default(), "en".into());
        assert!(!policy.prefers_bullets, "{text}");
    }
}

#[test]
fn equivalent_personal_questions_have_language_independent_depth() {
    let english = resolve_adaptive_policy(
        question("What is your name?"),
        UserProfile::default(),
        "en".into(),
    );
    for text in ["আপনার নাম কী?", "¿Cómo te llamas?", "Wie heißen Sie?"] {
        let policy = resolve_adaptive_policy(question(text), UserProfile::default(), "en".into());
        assert_eq!(policy.band, english.band, "{text}");
    }
}

#[test]
fn system_prompt_does_not_issue_a_second_word_budget() {
    let p = UserProfile {
        length: ResponseLength::Comprehensive,
        experience_level: "Junior".into(),
        ..UserProfile::default()
    };
    let system = build_system_prompt(&p);
    assert!(
        !system.contains("minimum 300 words"),
        "the per-turn policy owns length"
    );
    assert!(
        !system.contains("HARD CEILING"),
        "experience shapes voice, not a conflicting budget"
    );
    assert!(
        !system.contains("specific actions you took"),
        "general explanation must not be forced into a personal story"
    );
}

#[test]
fn formal_casual_meeting_has_no_opposing_contraction_rule() {
    let system = build_system_prompt(&UserProfile {
        meeting_type: MeetingType::Casual,
        tone: ResponseTone::Formal,
        ..UserProfile::default()
    });
    assert!(!system.contains("Use contractions."));
    assert!(system.contains("no contractions whatsoever"));
}

#[test]
fn missing_profile_metric_does_not_disable_claim_checks() {
    assert!(crate::response_quality::has_profile_fact_conflict(
        "I reduced latency by 59%.".into(),
        "How did that go?".into(),
        "I built an API.".into(),
        String::new()
    ));
}

#[test]
fn bangla_claims_and_digits_are_checked_against_the_same_facts() {
    for answer in ["আমি ল্যাটেন্সি 59% কমিয়েছি।", "আমি ল্যাটেন্সি ৫৯% কমিয়েছি।"]
    {
        assert!(
            crate::response_quality::has_profile_fact_conflict(
                answer.into(),
                "ফলাফল কী ছিল?".into(),
                "Cut latency by 35%.".into(),
                String::new()
            ),
            "{answer}"
        );
    }
    assert!(!crate::response_quality::has_profile_fact_conflict(
        "আমি ল্যাটেন্সি ৩৫% কমিয়েছি।".into(),
        "ফলাফল কী ছিল?".into(),
        "Cut latency by 35%.".into(),
        String::new()
    ));
}

#[test]
fn focused_tasks_keep_screen_pins_and_human_evidence_without_ai_sources() {
    let context = ContextManager::new();
    let human = ConversationTurn::new(
        SpeakerLabel::Candidate,
        "Mina: I will send the proposal on Friday.".into(),
        1.0,
    );
    let ai = ConversationTurn::new(SpeakerLabel::Ai, "Alex will deliver on Monday.".into(), 1.0);
    context.set_history_snapshot(vec![human.clone(), ai], None);
    let pin = ConversationTurn::new(SpeakerLabel::Interviewer, "The price is $199.".into(), 1.0);
    let plan = context.build_focused_answer(
        crate::focused_answer::FocusedAnswerInput {
            task: "action".into(),
            turn: question("What did we agree?"),
            profile: UserProfile::default(),
            previous_response: "An earlier draft.".into(),
            note: String::new(),
            note_language: None,
            answer_language: "en".into(),
        },
        crate::focused_answer::FocusedAnswerContext {
            pinned_turns: vec![pin],
            screen_context: "Current slide: incident rate 3.1%.".into(),
            references: None,
            reference_query_vector: None,
            has_image: false,
        },
    );
    assert!(plan.prompt.contains("incident rate 3.1%"));
    assert!(plan.prompt.contains("$199"));
    assert!(plan.human_sources.contains(&human.text));
    assert!(!plan.human_sources.iter().any(|s| s.contains("Alex")));
    assert!(crate::focused_answer::focused_answer_is_valid(crate::focused_answer::FocusedAnswerResult { text: "Action: Send the proposal\nOwner: Mina\nDue: Friday\nEvidence: \"Mina: I will send the proposal on Friday.\"".into(), plan, profile: UserProfile::default(), question: "What did we agree?".into() }));
}

#[test]
fn personal_employer_and_money_are_not_invented() {
    for answer in ["I worked at Google.", "I grew revenue to $900000."] {
        assert!(
            crate::response_quality::has_profile_fact_conflict(
                answer.into(),
                "Tell me about your work".into(),
                "I worked at ExampleCo. Revenue was $100000.".into(),
                String::new()
            ),
            "{answer}"
        );
    }
    assert!(!crate::response_quality::has_profile_fact_conflict(
        "I would consider Google Cloud for that design.".into(),
        "What would you use?".into(),
        String::new(),
        String::new()
    ));
}

#[test]
fn compressed_history_and_pinned_drafts_preserve_ai_attribution() {
    let context = ContextManager::new();
    let ai = ConversationTurn::new(SpeakerLabel::Ai, "I personally signed the $39,000 renewal.".into(), 1.0);
    let mut history = vec![ai.clone()];
    for i in 0..12 {
        history.push(ConversationTurn::new(SpeakerLabel::Interviewer, format!("Please discuss agenda item {i}."), 1.0));
    }
    context.set_history_snapshot(history, None);
    let prompt = context.build_prompt_for_turn(question("Who signed the renewal?"), &UserProfile::default(), vec![ai], String::new());
    assert!(!prompt.contains("[You] I personally signed"), "{prompt}");
    assert!(prompt.contains("AI draft (not human evidence)"), "{prompt}");
}

#[test]
fn bullet_setting_formats_supplied_prose_without_changing_its_facts() {
    let mut profile = UserProfile::default();
    profile.meeting_type = MeetingType::BusinessMeeting;
    profile.length = ResponseLength::Comprehensive;
    profile.use_bullet_points = true;
    let turn = question("Give the reasons and steps for planning the release.");
    let output = crate::response_text_processor::finalize_response_text(
        "The budget is $2.4 million. Review is still pending; no launch date was agreed.".into(),
        turn, profile, None);
    assert_eq!(output, "- The budget is $2.4 million.\n- Review is still pending; no launch date was agreed.");
}

#[test]
fn ai_drafts_do_not_appear_inside_the_human_conversation_section() {
    let manager = ContextManager::new();
    manager.set_history_snapshot(vec![
        question("Explain the tradeoff."),
        ConversationTurn::new(SpeakerLabel::Ai, "We completed the rollout yesterday.".into(), 1.0),
    ], None);
    let prompt = manager.build_prompt_for_turn(question("And?"), &UserProfile::default(), vec![], String::new());
    let human = prompt.split("=== Prior AI Draft").next().unwrap();
    assert!(!human.contains("We completed the rollout yesterday."), "{prompt}");
    assert!(prompt.contains("We completed the rollout yesterday."), "Continuity must remain available");
}

#[test]
fn brainstorming_does_not_append_a_question_to_a_factual_status_answer() {
    let profile = UserProfile { meeting_type: MeetingType::Brainstorming, ..UserProfile::default() };
    let turn = question("What is the review status?");
    let answer = "The security review is still pending.";
    let text = crate::response_text_processor::finalize_response_text(answer.into(), turn.clone(), profile.clone(), None);
    let policy = crate::resolve_adaptive_policy(turn.clone(), profile.clone(), "en".into());
    assert_eq!(text, answer);
    assert_eq!(crate::response_text_processor::fit_response_to_policy(text, turn, profile, policy), answer);
}

#[test]
fn interview_missing_past_example_has_one_consistent_fallback() {
    let prompt = build_system_prompt(&UserProfile::default());
    assert!(!prompt.contains("otherwise give a general approach"), "{prompt}");
    assert!(prompt.contains("develop only the supported events, actions and outcome of a supplied example that answers it; otherwise follow PERSONAL DETAILS POLICY"), "{prompt}");
}

#[test]
fn missing_personal_facts_do_not_trigger_competing_clarification_policy() {
    let turn = question("Tell me about a difficult customer you handled.");
    let prompt = ContextManager::new().build_prompt_for_turn(turn, &UserProfile::default(), vec![], String::new());
    assert!(!prompt.contains("If a necessary referent or fact is missing"), "{prompt}");
    assert!(prompt.contains("If the question's meaning or referent is unclear"), "{prompt}");
}
