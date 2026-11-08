use super::*;
fn plan(task: &str) -> FocusedAnswerPlan {
    FocusedAnswerPlan {
        has_image: false,
        task: task.into(),
        prompt: String::new(),
        system_instruction: String::new(),
        max_output_tokens: 384,
        temperature: 0.4,
        answer_language: "en".into(),
        human_sources: vec!["Mina: I will send the proposal on Friday.".into()],
        fact_context: "Price is $199.".into(),
    }
}
fn valid(task: &str, text: &str) -> bool {
    focused_answer_is_valid(FocusedAnswerResult {
        text: text.into(),
        plan: plan(task),
        profile: UserProfile::default(),
        question: "What next?".into(),
    })
}
#[test]
fn action_requires_an_actual_human_quote_owner_and_due() {
    assert!(valid("action", "Action: Send the proposal\nOwner: Mina\nDue: Friday\nEvidence: \"Mina: I will send the proposal on Friday.\""));
    assert!(!valid("action", "Action: Send the proposal\nOwner: Alex\nDue: Monday\nEvidence: \"Mina: I will send the proposal on Friday.\""));
    assert!(!valid("action", "Action: Send the proposal\nOwner: Mina\nDue: Friday\nEvidence: \"Mina: The AI suggested sending a proposal.\""));
}
#[test]
fn decisions_without_source_evidence_are_not_published() {
    assert!(valid("decision", "No decision captured."));
    assert!(!valid(
        "decision",
        "Decision: We approved the price.\nEvidence: \"Everyone agreed to pay $399.\""
    ));
}
#[test]
fn recap_cannot_add_an_unprovided_price() {
    assert!(!valid("recap", "The agreed price is $399."));
    assert!(valid("recap", "The price is $199."));
}
#[test]
fn fixed_and_automatic_language_use_one_directive() {
    assert_eq!(answer_language_directive(AnswerLanguageSettings { turn_language: "bn".into(), output_language: "en".into(), follows_question: false }), Some("The question above is in Bengali, but answer in English, the language chosen for answers.".into()));
    assert_eq!(
        answer_language_directive(AnswerLanguageSettings {
            turn_language: "bn".into(),
            output_language: "en".into(),
            follows_question: true
        }),
        Some("The question above is in Bengali. Answer in Bengali, not English.".into())
    );
}

#[test]
fn focused_results_reject_incomplete_text_but_accept_complete_questions() {
    assert!(!valid("shorter", "I would discuss the tradeoffs and"));
    assert!(valid("clarify", "Which constraints are we working with?"));
    assert!(!valid("shorter", "I would review the [deployment."));
}

#[test]
fn meeting_controls_ground_figures_in_meeting_evidence_or_the_resume_only() {
    let mut profile = UserProfile::default();
    profile.meeting_type = crate::models::MeetingType::BusinessMeeting;
    profile.resume_text = "I reduced latency by 35%.".into();
    let mut source = plan("strongerresult");
    source.fact_context = "We reduced incidents by 59%.".into();
    for (text, question, valid) in [
        (
            "We reduced incidents by 42%.",
            "What is our current incident update?",
            false,
        ),
        // The résumé now reaches every mode's prompt, so its figures ground answers.
        ("I reduced latency by 35%.", "What have you improved before?", true),
        ("We reduced incidents by 59%.", "What was the result?", true),
    ] {
        assert_eq!(
            focused_answer_is_valid(FocusedAnswerResult {
                text: text.into(),
                plan: source.clone(),
                profile: profile.clone(),
                question: question.into()
            }),
            valid
        );
    }
}

#[test]
fn tasks_do_not_treat_previous_ai_text_as_evidence_or_override_language() {
    assert!(!focused_task_instruction("giveexample".into()).contains("or previous response"));
    assert!(
        !focused_task_instruction("clarify".into()).contains("language of the previous response")
    );
}

#[test]
fn advice_and_general_methods_do_not_invent_a_personal_employer() {
    for text in [
        "We should ship the migration on Friday because the rollback plan is already tested and the on-call team has signed off on the checklist before the release window opens.",
        "My first move would be to halt the rollout. Afterwards I would review the failed checks."
    ] {
        assert!(!crate::response_quality::has_profile_fact_conflict(text.into(), "What would you do?".into(), String::new(), String::new()), "{text}");
    }
}

#[test]
fn non_english_comprehensive_controls_fit_the_proxy_request_limit() {
    let mut profile = UserProfile::default();
    profile.length = crate::models::ResponseLength::Comprehensive;
    let input = FocusedAnswerInput {
        task: "moretechnical".into(),
        turn: crate::models::ConversationTurn::new(
            crate::models::SpeakerLabel::Interviewer,
            "Explain the cache.".into(),
            1.0,
        ),
        profile,
        previous_response: "A cache reuses results.".into(),
        note: String::new(),
        note_language: None,
        answer_language: "bn".into(),
    };
    let evidence = FocusedEvidence {
        has_image: false,
        prompt: String::new(),
        human_sources: vec![],
        facts: String::new(),
    };
    assert!(build_plan(input, evidence).max_output_tokens <= 2_048);
}

#[test]
fn a_supported_budget_difference_is_not_an_invented_personal_claim() {
    assert!(
        !crate::response_quality::has_profile_fact_conflict_in_meeting(
            "The migration cost $184,000, which was $16,000 under the $200,000 budget.".into(),
            "What did the migration actually cost us?".into(),
            String::new(),
            String::new(),
            "The actual migration cost was $184,000. The approved budget was $200,000.".into()
        )
    );
}

#[test]
fn extraction_localization_preserves_the_literal_attribution_contract() {
    assert!(focused_task_instruction("action".into()).contains("Owner and Due values verbatim"));
}

#[test]
fn focused_recap_rejects_the_observed_wrong_script_without_rejecting_quoted_sources() {
    let mut source = plan("recap");
    source.answer_language = "bn".into();
    for (text, expected) in [
        ("- **Decision:** Launch date पर कोई सहमति नहीं हुई है।\n- **स्थिति:** सुरक्षा समीक्षा लंबित है।", false),
        ("- লঞ্চের তারিখ ঠিক হয়নি; নিরাপত্তা পর্যালোচনা বাকি আছে।", true),
    ] {
        assert_eq!(focused_answer_is_valid(FocusedAnswerResult {
            text: text.into(), plan: source.clone(), profile: UserProfile::default(), question: "Recap?".into()
        }), expected);
    }
}
