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

fn built(task: &str) -> FocusedAnswerPlan {
    let input = FocusedAnswerInput {
        task: task.into(),
        turn: crate::models::ConversationTurn::new(crate::models::SpeakerLabel::Interviewer, "What's your plan for this weekend?".into(), 1.0),
        profile: UserProfile::default(),
        previous_response: "I'm keeping it relaxed this weekend.".into(),
        note: String::new(),
        note_language: None,
        answer_language: "en".into(),
    };
    build_plan(input, FocusedEvidence { has_image: false, prompt: String::new(), human_sources: vec![], facts: String::new() })
}

const SPOKEN_CONTROLS: [&str; 9] = ["shorter", "giveexample", "moretechnical", "strongerresult", "clarify", "discovery", "handleobjection", "nextstep", "note"];

#[test]
fn every_spoken_control_states_the_one_output_contract_and_its_keep_exit() {
    for task in SPOKEN_CONTROLS {
        let plan = built(task);
        assert!(plan.prompt.contains(crate::output_contract::KEEP_SENTINEL), "{task}");
        assert!(plan.prompt.contains("never a note about"), "{task}");
    }
}

#[test]
fn extraction_controls_keep_their_own_absent_record_instead_of_the_keep_exit() {
    for task in ["recap", "decision", "action"] {
        let plan = built(task);
        assert!(!plan.prompt.contains(crate::output_contract::KEEP_SENTINEL), "{task}");
        assert!(plan.prompt.contains("Keep literal field labels"), "{task}");
    }
    for task in SPOKEN_CONTROLS {
        assert!(!built(task).prompt.contains("Keep literal field labels"), "{task}");
    }
}

#[test]
fn clarify_asks_only_what_the_speaker_knows_never_the_users_own_facts() {
    let instruction = focused_task_instruction("clarify".into());
    assert!(instruction.contains("the speaker knows"));
    assert!(instruction.contains("Never ask about the user's own"));
    assert!(instruction.contains("No question needed"));
}

#[test]
fn next_step_is_a_spoken_proposal_not_a_labelled_suggestion_to_the_user() {
    let instruction = focused_task_instruction("nextstep".into());
    assert!(!instruction.contains("Label it as a suggestion"));
    assert!(instruction.contains("words the user can say"));
}

#[test]
fn shorter_keeps_the_answer_when_it_also_asks_something_back() {
    let instruction = focused_task_instruction("shorter".into());
    assert!(!instruction.contains("if it is a question, return one shorter question"));
    assert!(instruction.contains("keep both"));
}

#[test]
fn additive_controls_name_when_they_do_not_apply() {
    for task in ["giveexample", "moretechnical", "strongerresult"] {
        assert!(focused_task_instruction(task.into()).contains("[[KEEP]]"), "{task}");
    }
}

/// Live battery 2026-11-13: with "cannot improve without inventing a fact → KEEP",
/// Add example and Stronger result kept a résumé story instead of drafting the
/// example or cueing the result. A missing personal detail is never a reason to keep.
#[test]
fn a_missing_personal_detail_is_never_a_reason_to_keep() {
    for task in ["shorter", "giveexample", "moretechnical", "strongerresult", "nextstep", "handleobjection"] {
        let plan = built(task);
        assert!(plan.prompt.contains("A missing personal detail is never a reason to keep"), "{task}");
        assert!(!plan.prompt.contains("without inventing a fact, return exactly"), "{task}");
    }
}

#[test]
fn stronger_result_cues_an_unsupplied_result_and_keeps_only_without_any_outcome() {
    let instruction = focused_task_instruction("strongerresult".into());
    assert!(instruction.contains("«your …» cue"), "{instruction}");
    assert!(instruction.contains("no work or outcome at all"), "{instruction}");
}

#[test]
fn shorter_keeps_only_an_answer_that_is_already_one_short_sentence() {
    assert!(focused_task_instruction("shorter".into()).contains("only for one short sentence"));
}

/// Live battery 2026-11-13: More technical on a fill-in story returned "Tell me what
/// you disagreed about and how you addressed it, and I can give a specific example",
/// the copilot talking to the user instead of words the user says.
#[test]
fn a_spoken_control_never_asks_the_user_for_details() {
    for task in SPOKEN_CONTROLS {
        assert!(built(task).prompt.contains("never a request to the user for details"), "{task}");
    }
}

#[test]
fn an_evidence_quote_may_carry_the_period_the_prompt_added_to_the_speech() {
    // The prompt shows the current speech with a closing "." when the transcript
    // had none, so a model that copies it verbatim must not be rejected for it.
    let mut spoken = plan("decision");
    spoken.human_sources = vec!["We agreed Sarah sends it Friday".into()];
    let result = |text: &str| focused_answer_is_valid(FocusedAnswerResult {
        text: text.into(),
        plan: spoken.clone(),
        profile: UserProfile::default(),
        question: "What next?".into(),
    });
    assert!(result("Decision: Sarah sends it Friday\nEvidence: \"We agreed Sarah sends it Friday.\""));
    assert!(!result("Decision: Sarah sends it Monday\nEvidence: \"We agreed Sarah sends it Monday.\""));
}
