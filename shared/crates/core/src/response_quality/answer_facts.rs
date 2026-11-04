//! Select authoritative facts by meeting mode before applying numeric guards.
use crate::models::{MeetingType, UserProfile};

#[derive(Clone, Debug, uniffi::Record)]
pub struct AnswerFactInput {
    pub text: String,
    pub question: String,
    pub profile: UserProfile,
    pub meeting_text: String,
}

#[uniffi::export]
pub fn answer_has_fact_conflict(input: AnswerFactInput) -> bool {
    let interview = input.profile.meeting_type == MeetingType::Interview;
    let resume = if interview {
        input.profile.resume_text
    } else {
        String::new()
    };
    // Only interviews ask for a candidate's personal history. In a meeting,
    // "What was the result?" can be grounded in the human transcript itself.
    let question = if interview {
        input.question
    } else {
        String::new()
    };
    super::has_profile_fact_conflict_in_meeting(
        input.text,
        question,
        resume,
        input.profile.extra_context,
        input.meeting_text,
    )
}
