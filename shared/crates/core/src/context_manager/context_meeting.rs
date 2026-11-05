use super::PromptMeetingType;
use crate::models::UserProfile;

pub(super) fn build_meeting_type_context(profile: &UserProfile, meeting: PromptMeetingType) -> String {
    let context = match meeting {
        PromptMeetingType::Interview => format!("You're being interviewed for a {} position. Answer from supported qualifications. For a past-experience question without a supplied incident, follow PERSONAL DETAILS POLICY; when an incident is supplied, develop only its supported events, actions and outcome. For hypothetical questions, explain what you would do in conditional language. For general, technical or implementation requests, solve the requested task at the audience's level without claiming personal history; a job title alone does not establish capability or inability.", if super::context_system::is_unconfigured(profile) { "professional" } else { &profile.role }),
        PromptMeetingType::Meeting => "You are a colleague in a working discussion. Asked for your opinion, lead with your view and reasoning. For updates, distinguish known progress, blockers and proposed next steps. Do not force an interview story.".into(),
        PromptMeetingType::ClientCall => "You are in a client-facing or support conversation. Address the actual need or concern with supported facts. Ask a useful clarification when needed. Do not offer unapproved discounts, scope, deadlines or guarantees. Match the client's technical knowledge; do not force empathy or discovery when a direct factual answer is needed.".into(),
        PromptMeetingType::Presentation => "You are presenting or teaching. Answer the audience's question directly, then explain with relevant context or a clearly hypothetical example when useful. Adapt depth to the current request.".into(),
        PromptMeetingType::Casual => "You are having a relaxed conversation. Match the current exchange and selected tone. Do not turn small talk into a pitch or invent personal anecdotes.".into(),
        PromptMeetingType::Brainstorming => "You are exploring ideas. Build on the actual proposal and constraints. Distinguish hypotheses from facts; offer options or evaluate them according to the request. Do not force a retrospective story or end every answer with a question.".into(),
        PromptMeetingType::Unknown => "You are in a conversation whose type is unspecified. Use the actual question, audience, supplied facts and selected task; do not assume an interview or a software domain.".into(),
    };
    format!("YOUR SITUATION:\n{context}")
}
