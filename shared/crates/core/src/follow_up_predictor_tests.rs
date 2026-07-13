use super::*;
use crate::follow_up_context::build_follow_up_snapshot;
use crate::models::UtteranceIntent;

fn turn(speaker: SpeakerLabel, text: &str) -> ConversationTurn {
    let mut t = ConversationTurn::new(speaker, text.to_string(), 0.9);
    t.utterance_intent = UtteranceIntent::Question;
    t
}

fn snapshot_from(history: Vec<ConversationTurn>) -> FollowUpContextSnapshot {
    build_follow_up_snapshot(history, 0)
}

#[test]
fn empty_context_uses_category_fallbacks() {
    let suggestions = predict_follow_ups(
        snapshot_from(vec![]),
        Some(QuestionCategory::Technical),
        "Software Engineer".to_string(),
        MeetingType::Interview,
        3,
    );
    assert_eq!(suggestions.len(), 3);
    // Role-based engineering questions rank before category fallbacks.
    assert!(suggestions.contains(&"What does the code review process look like?".to_string()));
}

#[test]
fn interviewer_challenge_question_generates_contextual_follow_ups() {
    let history = vec![turn(
        SpeakerLabel::Interviewer,
        "Tell me about the biggest challenge your team faced during the migration",
    )];
    let suggestions = predict_follow_ups(
        snapshot_from(history),
        Some(QuestionCategory::Behavioral),
        "software engineer".to_string(),
        MeetingType::Interview,
        3,
    );
    assert!(suggestions
        .iter()
        .any(|s| s.contains("biggest challenge") || s.contains("setbacks")));
}

#[test]
fn role_template_substitutes_display_role() {
    let history = vec![turn(
        SpeakerLabel::Interviewer,
        "How do you usually collaborate and work with the team on hard problems?",
    )];
    let suggestions = predict_follow_ups(
        snapshot_from(history),
        None,
        "product manager".to_string(),
        MeetingType::Interview,
        5,
    );
    assert!(suggestions
        .iter()
        .any(|s| s.contains("Product Manager")));
}

#[test]
fn topic_questions_come_from_conversation_content() {
    let history = vec![
        turn(SpeakerLabel::Interviewer, "How would you scale our kubernetes cluster for the new workloads?"),
        turn(SpeakerLabel::Candidate, "I would review the autoscaling policies and node pools first."),
    ];
    let suggestions = predict_follow_ups(
        snapshot_from(history),
        Some(QuestionCategory::Technical),
        "devops engineer".to_string(),
        MeetingType::Interview,
        5,
    );
    assert!(suggestions
        .iter()
        .any(|s| s.contains("Kubernetes") || s.contains("kubernetes")));
}

#[test]
fn results_are_deduped_and_capped() {
    let history = vec![turn(
        SpeakerLabel::Interviewer,
        "Tell me about a challenge with your team and how you handled the difficult parts",
    )];
    let suggestions = predict_follow_ups(
        snapshot_from(history),
        Some(QuestionCategory::Behavioral),
        "software engineer".to_string(),
        MeetingType::Interview,
        2,
    );
    assert!(suggestions.len() <= 2);
    let unique: std::collections::HashSet<_> = suggestions.iter().collect();
    assert_eq!(unique.len(), suggestions.len());
}

#[test]
fn zero_max_results_uses_default() {
    let suggestions = predict_follow_ups(
        snapshot_from(vec![]),
        Some(QuestionCategory::Unknown),
        "engineer".to_string(),
        MeetingType::Interview,
        0,
    );
    assert!(suggestions.len() <= DEFAULT_MAX_SUGGESTIONS as usize);
    assert!(!suggestions.is_empty());
}

// ── Silence suggestions ─────────────────────────────────────────────

#[test]
fn silence_requires_candidate_participation() {
    let history = vec![turn(
        SpeakerLabel::Interviewer,
        "What is your plan for the deployment this week?",
    )];
    let suggestions = predict_silence_suggestions(
        snapshot_from(history),
        "engineer".to_string(),
        MeetingType::BusinessMeeting,
        3,
    );
    assert!(suggestions.is_empty());
}

#[test]
fn interview_silence_suggestions_are_questions() {
    let history = vec![
        turn(SpeakerLabel::Interviewer, "Tell me about your experience with the hiring team and this role"),
        turn(SpeakerLabel::Candidate, "I have led three platform teams over the last five years."),
    ];
    let suggestions = predict_silence_suggestions(
        snapshot_from(history),
        "engineering manager".to_string(),
        MeetingType::Interview,
        3,
    );
    assert!(!suggestions.is_empty());
    assert!(suggestions
        .iter()
        .all(|s| s.kind == SilenceSuggestionKind::Question));
}

#[test]
fn meeting_silence_replies_follow_interviewer_focus_turn() {
    let history = vec![
        turn(SpeakerLabel::Candidate, "I finished the first draft of the rollout plan yesterday evening."),
        turn(SpeakerLabel::Interviewer, "We need to plan the priority order for the rollout across the team."),
    ];
    let suggestions = predict_silence_suggestions(
        snapshot_from(history),
        "software engineer".to_string(),
        MeetingType::BusinessMeeting,
        4,
    );
    assert!(!suggestions.is_empty());
    // Planning/priority intent produces the priority reply + question pair.
    assert!(suggestions.iter().any(|s| s.kind == SilenceSuggestionKind::Reply));
    assert!(suggestions.iter().any(|s| s.kind == SilenceSuggestionKind::Question));
}

#[test]
fn candidate_focus_turn_produces_continuations() {
    let history = vec![
        turn(SpeakerLabel::Interviewer, "What is the current status of the migration project right now?"),
        turn(SpeakerLabel::Candidate, "The migration project status is that we finished the database phase."),
    ];
    let suggestions = predict_silence_suggestions(
        snapshot_from(history),
        "software engineer".to_string(),
        MeetingType::BusinessMeeting,
        3,
    );
    assert!(!suggestions.is_empty());
}

#[test]
fn silence_kind_serialization_round_trips() {
    for kind in [
        SilenceSuggestionKind::Question,
        SilenceSuggestionKind::Reply,
        SilenceSuggestionKind::Clarification,
    ] {
        assert_eq!(
            SilenceSuggestionKind::from_raw(kind.serialized_value()),
            Some(kind)
        );
    }
    assert_eq!(SilenceSuggestionKind::from_raw("bogus"), None);
}
