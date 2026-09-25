use crate::live_interview_guidance::{
    build_question_checklist, classify_follow_up_recovery, update_question_checklist,
    FollowUpRecoveryMode,
};

#[test]
fn compound_question_becomes_a_three_part_checklist() {
    let items = build_question_checklist(
        "How would you design the API, scale it globally, and explain the trade-offs?".into(),
    );

    let labels: Vec<_> = items.iter().map(|item| item.text.as_str()).collect();
    assert_eq!(
        labels,
        vec![
            "Design the API",
            "Scale it globally",
            "Explain the trade-offs"
        ]
    );
    assert!(items.iter().all(|item| !item.is_covered));
}

#[test]
fn interruption_requests_a_short_bridge_into_the_new_focus() {
    let suggestion = classify_follow_up_recovery(
        "Tell me about the payment migration.".into(),
        "I led the migration from our legacy gateway and coordinated the rollout.".into(),
        "Let me stop you there—what was the measurable result?".into(),
    );

    assert_eq!(suggestion.mode, FollowUpRecoveryMode::InterruptedFollowUp);
    assert_eq!(suggestion.label, "Bridge to follow-up");
    assert!(suggestion.prompt_instruction.contains("one short bridge"));
}

#[test]
fn focused_follow_up_answers_only_the_missing_detail() {
    let suggestion = classify_follow_up_recovery(
        "How did you lead the migration?".into(),
        "I split the rollout into cohorts and added automated rollback checks.".into(),
        "What was the measurable result?".into(),
    );

    assert_eq!(suggestion.mode, FollowUpRecoveryMode::DirectFollowUp);
    assert_eq!(suggestion.label, "Answer the follow-up");
    assert!(suggestion.prompt_instruction.contains("do not retell"));
}

#[test]
fn explicit_elaboration_continues_the_same_answer() {
    let suggestion = classify_follow_up_recovery(
        "How did you make the rollout safe?".into(),
        "We used progressive cohorts and automatic rollback thresholds.".into(),
        "Could you elaborate on that?".into(),
    );

    assert_eq!(suggestion.mode, FollowUpRecoveryMode::ContinuePrevious);
    assert_eq!(suggestion.label, "Continue previous answer");
    assert!(suggestion.prompt_instruction.contains("same example"));
}

#[test]
fn challenged_assumption_corrects_before_answering() {
    let suggestion = classify_follow_up_recovery(
        "How would you scale the service?".into(),
        "I would add a cache before scaling the database.".into(),
        "But that assumes reads dominate—what if writes are the bottleneck?".into(),
    );

    assert_eq!(suggestion.mode, FollowUpRecoveryMode::CorrectPrevious);
    assert_eq!(suggestion.label, "Correct the assumption");
    assert!(suggestion.prompt_instruction.contains("acknowledge"));
}

#[test]
fn candidate_speech_marks_only_the_checklist_parts_it_covers() {
    let items = build_question_checklist(
        "How would you design the API, scale it globally, and explain the trade-offs?".into(),
    );

    let updated = update_question_checklist(
        items,
        "I would design a versioned REST API, then discuss the latency and consistency trade-offs."
            .into(),
    );

    assert!(updated[0].is_covered);
    assert!(!updated[1].is_covered);
    assert!(updated[2].is_covered);
}

#[test]
fn linked_behavioral_question_keeps_both_requested_parts() {
    let items = build_question_checklist(
        "Tell me about a time you disagreed with your manager and how you resolved it?".into(),
    );

    let labels: Vec<_> = items.iter().map(|item| item.text.as_str()).collect();
    assert_eq!(
        labels,
        vec![
            "Tell me about a time you disagreed with your manager",
            "How you resolved it"
        ]
    );
}

#[test]
fn spoken_openers_and_fragments_are_not_checklist_items() {
    let items = build_question_checklist(
        "Okay. So, next topic. I would like to understand how your team handled the migration, how you communicated with customers, and what you would do differently".into(),
    );
    let texts: Vec<&str> = items.iter().map(|i| i.text.as_str()).collect();
    assert_eq!(texts.len(), 3, "{texts:?}");
    assert!(texts.iter().all(|t| !t.to_lowercase().starts_with("okay")), "{texts:?}");

    let statement = build_question_checklist(
        "Very quickly, the fact that I am a people person, which means I will be a role model".into(),
    );
    assert!(statement.iter().all(|i| i.text != "Very quickly"), "{statement:?}");
}

#[test]
fn background_before_the_question_is_not_checklisted() {
    let turn = "Let me give you some background. We are twelve engineers, split across two time zones, and we run Go, Kafka, and Terraform. So with all of that context, here is my question. How would you reduce deployment time, keep risk flat, and measure the result?";
    let items = build_question_checklist(turn.into());
    let texts: Vec<&str> = items.iter().map(|i| i.text.as_str()).collect();
    assert_eq!(texts.len(), 3, "{texts:?}");
    assert!(texts.iter().all(|t| !t.contains("Kafka") && !t.contains("twelve")), "{texts:?}");
}

#[test]
fn statements_get_no_checklist_and_items_stay_short() {
    assert!(build_question_checklist("We use Go for most services, Kafka for events, and Terraform for infrastructure.".into()).is_empty());
    let long = build_question_checklist(
        "How would you design the ingestion layer so that it survives a full regional outage while keeping costs under control for the finance team, and how would you test it?".into(),
    );
    assert!(long.iter().all(|i| i.text.split_whitespace().count() <= 15), "{long:?}");
}

#[test]
fn a_question_spoken_as_two_sentences_splits_at_the_question_mark() {
    let items = build_question_checklist("How would you reduce deployment time? Keep risk flat, and measure the result?".into());
    let texts: Vec<&str> = items.iter().map(|i| i.text.as_str()).collect();
    assert_eq!(texts, vec!["Reduce deployment time", "Keep risk flat", "Measure the result"], "{texts:?}");
}
