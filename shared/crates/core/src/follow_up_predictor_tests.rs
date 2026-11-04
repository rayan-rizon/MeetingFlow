use super::*;
use crate::models::{ConversationTurn, SpeakerLabel};
use crate::follow_up_context::build_follow_up_snapshot;

#[test]
fn local_prediction_never_invents_suggestions_for_any_meeting_or_keyword() {
    for meeting in [MeetingType::Interview, MeetingType::BusinessMeeting] {
        for text in ["", "Can you hear me?", "What is the plan for tomorrow?", "We need to deploy the API.", "No, I cannot attend.", "আগামীকাল দেখা হবে"] {
            let snapshot = build_follow_up_snapshot(vec![ConversationTurn::new(SpeakerLabel::Candidate, text.into(), 0.9)], 0);
            assert!(predict_follow_ups(snapshot.clone(), Some(QuestionCategory::Technical), "Software Engineer".into(), meeting, 3).is_empty());
            assert!(predict_silence_suggestions(snapshot, "Software Engineer".into(), meeting, 3).is_empty());
        }
    }
}

#[test]
fn suggestion_kinds_round_trip() {
    for kind in [SilenceSuggestionKind::Question, SilenceSuggestionKind::Reply, SilenceSuggestionKind::Clarification] {
        assert_eq!(SilenceSuggestionKind::from_raw(kind.serialized_value()), Some(kind));
    }
    assert_eq!(SilenceSuggestionKind::from_raw("unknown"), None);
}
