use crate::context_manager::ContextManager;
use crate::models::{ConversationTurn, SpeakerLabel, UserProfile, UtteranceIntent};

#[test]
fn equal_speech_times_keep_the_original_evidence_order() {
    let manager = ContextManager::new();
    for (id, text) in [
        ("first", "The first constraint."),
        ("second", "The second constraint."),
    ] {
        let mut turn = ConversationTurn::new(SpeakerLabel::Interviewer, text.into(), 0.95);
        turn.id = id.into();
        turn.timestamp_ms = 0;
        manager.observe_turn(turn);
    }
    let mut request = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "How would you proceed?".into(),
        0.95,
    );
    request.timestamp_ms = 10;
    let snapshot = manager.conversation_snapshot(request, 4_000);
    assert_eq!(
        snapshot
            .turns
            .iter()
            .map(|turn| turn.id.as_str())
            .collect::<Vec<_>>(),
        vec!["first", "second"]
    );
}

#[test]
fn question_before_a_long_scenario_remains_available_until_answered() {
    let manager = ContextManager::new();
    let mut request = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "How would you approach this situation?".into(),
        0.95,
    );
    request.timestamp_ms = 1;
    request.utterance_intent = UtteranceIntent::Question;
    manager.observe_turn(request.clone());
    for index in 2..40 {
        let mut detail = ConversationTurn::new(
            SpeakerLabel::Interviewer,
            format!("Additional scenario detail {index}: the team needs a practical approach."),
            0.95,
        );
        detail.timestamp_ms = index;
        manager.observe_turn(detail);
    }
    let mut last = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "Those are the constraints.".into(),
        0.95,
    );
    last.timestamp_ms = 40;
    let snapshot = manager.conversation_snapshot(last.clone(), 100);
    assert!(
        snapshot.turns.iter().any(|turn| turn.id == request.id),
        "The earlier unanswered request takes priority over ordinary history"
    );
    manager.complete_request(request.clone());
    let completed = manager.conversation_snapshot(last, 100);
    assert!(
        !completed.turns.iter().any(|turn| turn.id == request.id),
        "An answered request no longer takes priority over newer evidence"
    );
}

#[test]
fn routing_a_scenario_statement_as_an_answer_keeps_the_original_question() {
    let manager = ContextManager::new();
    let mut request = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "How would you organize the event?".into(),
        0.95,
    );
    request.timestamp_ms = 1;
    request.utterance_intent = UtteranceIntent::Question;
    manager.observe_turn(request.clone());
    let mut statement = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "The venue has no lifts and closes before sunset.".into(),
        0.95,
    );
    statement.timestamp_ms = 2;
    manager.observe_turn(statement.clone());
    // The routing policy uses a request copy to start generation, without
    // changing what was originally captured in the evidence ledger.
    statement.utterance_intent = UtteranceIntent::Question;
    let snapshot = manager.conversation_snapshot(statement, 4_000);
    assert_eq!(snapshot.pending_request_id, Some(request.id));
}

#[test]
fn reclaimed_microphone_echo_does_not_remain_in_archived_candidate_evidence() {
    let manager = ContextManager::new();
    let mut captured = ConversationTurn::new(
        SpeakerLabel::Candidate,
        "Can you explain how the caching layer handles invalidation across regions?".into(),
        0.95,
    );
    captured.timestamp_ms = 1_000;
    manager.add_turn(captured.clone());
    captured.id = "direct-system-capture".into();
    captured.speaker = SpeakerLabel::Interviewer;
    captured.timestamp_ms = 1_200;
    manager.add_turn(captured);
    let mut question = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "What are the tradeoffs?".into(),
        0.95,
    );
    question.timestamp_ms = 3_000;
    let snapshot = manager.conversation_snapshot(question, 4_000);
    assert_eq!(snapshot.turns.len(), 1);
    assert_eq!(snapshot.turns[0].speaker, SpeakerLabel::Interviewer);
}

#[test]
fn clarification_during_the_question_is_context_but_a_later_answer_is_not_a_cancellation() {
    let manager = ContextManager::new();
    let mut question = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "How would you solve this?".into(),
        0.95,
    );
    question.timestamp_ms = 1_000;
    manager.observe_turn(question.clone());
    let mut clarification = ConversationTurn::new(
        SpeakerLabel::Candidate,
        "Does the device need to work offline?".into(),
        0.95,
    );
    clarification.timestamp_ms = 2_000;
    manager.observe_turn(clarification.clone());
    let snapshot = manager.conversation_snapshot(question.clone(), 4_000);
    assert_eq!(
        snapshot.turns.len(),
        1,
        "The candidate started after the question began, but was heard before the answer snapshot"
    );
    clarification.text = "Does the device need to work without a battery?".into();
    manager.observe_turn(clarification);
    assert!(
        !manager.snapshot_is_current(question, snapshot),
        "A correction to captured clarification changes the evidence"
    );
}

#[test]
fn ongoing_scenario_survives_display_history_pruning() {
    let manager = ContextManager::new();
    let opening = format!(
        "{} The prototype must operate without an internet connection.",
        "Background detail. ".repeat(14)
    );
    for index in 0..32 {
        let mut turn = ConversationTurn::new(
            SpeakerLabel::Interviewer,
            if index == 0 {
                opening.clone()
            } else {
                format!("Scenario detail {index}: consider the effect on the people using it.")
            },
            0.95,
        );
        turn.timestamp_ms = index * 1_000;
        manager.add_turn(turn);
    }
    let mut question = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "What approach would you recommend?".into(),
        0.95,
    );
    question.timestamp_ms = 40_000;
    question.utterance_intent = UtteranceIntent::Question;
    let prompt =
        manager.build_prompt_for_turn(question, &UserProfile::default(), vec![], String::new());
    assert!(
        prompt.contains("The prototype must operate without an internet connection."),
        "The exact unresolved constraint must survive, not just the first 140 summary characters"
    );
}

#[test]
fn answer_snapshot_rejects_changed_evidence_but_keeps_candidate_answer() {
    let manager = ContextManager::new();
    let mut question = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "What approach would you recommend?".into(),
        0.95,
    );
    question.timestamp_ms = 1_000;
    manager.observe_turn(question.clone());
    let snapshot = manager.conversation_snapshot(question.clone(), 2_000);
    let mut candidate = ConversationTurn::new(
        SpeakerLabel::Candidate,
        "I would start with an experiment.".into(),
        0.9,
    );
    candidate.timestamp_ms = 2_000;
    manager.observe_turn(candidate);
    assert!(manager.snapshot_is_current(question.clone(), snapshot.clone()));
    let mut correction = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "Assume the team cannot run experiments.".into(),
        0.9,
    );
    correction.timestamp_ms = 3_000;
    manager.observe_turn(correction);
    assert!(!manager.snapshot_is_current(question.clone(), snapshot.clone()));
    manager.clear_history();
    manager.observe_turn(question.clone());
    assert!(!manager.snapshot_is_current(question, snapshot));
}

#[test]
fn duplicate_confidence_updates_do_not_invalidate_an_answer_snapshot() {
    let manager = ContextManager::new();
    let question = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "What approach would you recommend?".into(),
        0.95,
    );
    manager.observe_turn(question.clone());
    let snapshot = manager.conversation_snapshot(question.clone(), 2_000);
    let mut replay = question.clone();
    replay.confidence = 0.99;
    manager.observe_turn(replay);
    assert!(manager.snapshot_is_current(question, snapshot));
}

#[test]
fn budget_overflow_is_explicit_and_never_turns_ai_suggestions_into_evidence() {
    let manager = ContextManager::new();
    let mut context =
        ConversationTurn::new(SpeakerLabel::Interviewer, "constraint ".repeat(2_000), 0.95);
    context.timestamp_ms = 1;
    manager.observe_turn(context);
    let mut ai = ConversationTurn::new(SpeakerLabel::Ai, "Invented agreement".into(), 1.0);
    ai.timestamp_ms = 2;
    manager.observe_turn(ai);
    let mut question =
        ConversationTurn::new(SpeakerLabel::Interviewer, "What should we do?".into(), 0.95);
    question.timestamp_ms = 3;
    let snapshot = manager.conversation_snapshot(question, 80);
    assert!(snapshot.incomplete);
    assert!(snapshot.turns.is_empty());
}

#[test]
fn corrected_or_removed_archived_evidence_does_not_return_in_a_prompt() {
    let manager = ContextManager::new();
    let mut original = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "The limit is 100 requests per day.".into(),
        0.95,
    );
    original.timestamp_ms = 1;
    manager.observe_turn(original.clone());
    original.text = "The limit is 10 requests per minute.".into();
    manager.observe_turn(original.clone());
    let mut question = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "How should we handle the limit?".into(),
        0.95,
    );
    question.timestamp_ms = 2;
    let snapshot = manager.conversation_snapshot(question.clone(), 1_000);
    assert_eq!(
        snapshot.turns[0].text,
        "The limit is 10 requests per minute."
    );
    manager.remove_evidence(original.id);
    assert!(manager
        .conversation_snapshot(question, 1_000)
        .turns
        .is_empty());
}

#[test]
fn assistant_suggestions_are_not_summarized_as_accepted_meeting_facts() {
    let manager = ContextManager::new();
    let mut assistant = ConversationTurn::new(
        SpeakerLabel::Ai,
        "The customer approved a budget of $987654.".into(),
        1.0,
    );
    assistant.timestamp_ms = 0;
    manager.add_turn(assistant);
    for index in 1..24 {
        let mut turn = ConversationTurn::new(
            SpeakerLabel::Interviewer,
            format!("Scenario detail {index}: discuss the options."),
            0.95,
        );
        turn.timestamp_ms = index;
        manager.add_turn(turn);
    }
    let mut question = ConversationTurn::new(
        SpeakerLabel::Interviewer,
        "What was actually approved?".into(),
        0.95,
    );
    question.timestamp_ms = 25;
    let prompt =
        manager.build_prompt_for_turn(question, &UserProfile::default(), vec![], String::new());
    assert!(
        !prompt.contains("987654"),
        "An unsaid assistant suggestion must not become human evidence in the summary"
    );
}
