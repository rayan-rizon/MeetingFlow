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
