//! One preference contract for both desktop adapters. Missing/unknown values
//! preserve legacy behavior; settings never grant permission to invent facts.
use crate::models::{ResponseTone, UserProfile};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, uniffi::Record)]
#[serde(default)]
pub struct AnswerPreferences {
    pub format: String,
    pub delivery: String,
    pub context_scope: String,
    pub missing_details: String,
}
impl Default for AnswerPreferences {
    fn default() -> Self { Self { format: "Full answer".into(), delivery: "Follow tone".into(), context_scope: "Conversation".into(), missing_details: "Editable cues".into() } }
}
impl UserProfile {
    pub(crate) fn current_question_only(&self) -> bool { self.answer_preferences.as_ref().is_some_and(|p| p.context_scope == "Current question") }
    pub(crate) fn talking_points(&self) -> bool { self.answer_preferences.as_ref().is_some_and(|p| p.format == "Talking points") }
    pub(crate) fn ask_for_details(&self) -> bool { self.answer_preferences.as_ref().is_some_and(|p| p.missing_details == "Ask me first") }
}

pub(crate) fn missing_details_policy(profile: &UserProfile) -> &'static str {
    if profile.ask_for_details() {
        "PERSONAL DETAILS POLICY: When an answer requires an unknown personal fact or past incident, return only a block headed **Your input needed**, followed by one concise question to the user for the missing information. This labeled block is addressed to the user being assisted, not the other speaker, and is not a spoken draft. Do not supply an editable scaffold, invented answer, generic habitual claim or refusal. Answer directly from any supplied facts. Hypothetical and technical questions do not require personal history."
    } else {
        "PERSONAL DETAILS POLICY: When an answer requires an unknown personal detail, use a neutral editable «your …» cue in the answer's language. For a missing past incident, give an editable story scaffold: When «your situation» happened, I «your actions». The result was «your outcome». Every unknown action, motive and outcome stays entirely within its cue. Do not add unsupported actions around cues. The scaffold is the whole reply: add no sentence before or after it that explains the missing information. Missing work figures need confirmation. For social participation that is unknown, a topical question is sufficient."
    }
}

/// One line repeated right before the reply cue. The voice section sits far above a
/// long evidence contract, and in testing the model followed the contract's
/// factual phrasing and ignored the voice. Recency restores it.
pub(crate) fn delivery_reminder(profile: &UserProfile) -> &'static str {
    if profile.answer_preferences.as_ref().is_some_and(|p| p.delivery == "Conversational") {
        "NATURAL TONE: this is speech, not writing. Contractions and everyday words; no résumé phrasing, no item-by-item recital (name only the two or three things that matter most from any list, skip the rest); no offer to elaborate and no neat closer. Register example: a person says \"Mostly I've done A, plus a bit of B. One project was C.\" rather than \"I have experience in A, B and C. One project involved C.\" Every fact stays exactly as supplied.\n"
    } else { "" }
}

pub(crate) fn voice(profile: &UserProfile) -> String {
    let tone = match profile.tone {
        ResponseTone::Formal => "Use professional, complete, precise sentences.",
        ResponseTone::Casual => "Be friendly and conversational.",
        ResponseTone::Technical => "Be technical and precise. Explain relevant mechanisms, constraints and trade-offs.",
        ResponseTone::Executive => "Lead with business impact, priorities and decisions, using supported facts.",
        ResponseTone::Balanced => "You adapt naturally to the conversation. Be clear, direct and appropriately warm.",
    };
    let delivery = match profile.answer_preferences.as_ref().map(|p| p.delivery.as_str()) {
        Some("Conversational") => "Write it the way the user would actually say it out loud to one person across the table, not the way an assistant would write it. Talk, don't list: use everyday words and contractions, fold the details you mention into one relaxed thought instead of reciting every item you know, and leave minor details out. Vary sentence length, with some very short ones. Start with the answer itself: no warm-up, no restating the question, no stock assistant phrases, no offer to elaborate and no tidy summarizing closer. Keep the selected tone's subject focus. Sounding natural never means adding facts, filler or claims the profile does not support.",
        Some("Polished") => "Use composed, complete sentences and no contractions. Keep the selected tone's subject focus without slang or filler.",
        _ if matches!(profile.tone, ResponseTone::Formal) => "You use no contractions whatsoever.",
        _ if matches!(profile.tone, ResponseTone::Casual) => "Contractions are natural.",
        _ => "Use natural spoken phrasing appropriate to the selected tone.",
    };
    format!("{tone} {delivery}")
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct AnswerPreferencePreview { pub question: String, pub answer: String, pub details: String, pub missing_example: String }

/// Deterministic illustration, never a paid generation or a claim about the user.
#[uniffi::export]
pub fn answer_preference_preview(profile: UserProfile) -> AnswerPreferencePreview {
    let sentences = preview_sentences(&profile);
    let answer = preview_answer(&profile, sentences);
    AnswerPreferencePreview {
        question: "Can you give us a launch update?".into(), answer,
        details: format!("Illustrative sample, not your profile. Same sample facts: checklist complete; testing next; update after testing; results inform the next launch decision. {}. Profile and current screen remain available.", if profile.current_question_only() { "Earlier conversation and pinned turns excluded" } else { "Earlier conversation and pinned turns included" }),
        missing_example: if profile.ask_for_details() { "**Your input needed**\nWhich real situation would you like to use, what did you do, and what was the outcome?".into() } else { "Missing past example: When «your situation» happened, I «your actions». The result was «your outcome».".into() },
    }
}

fn preview_sentences(profile: &UserProfile) -> Vec<&'static str> {
    let conversational = profile.answer_preferences.as_ref().is_some_and(|p| p.delivery == "Conversational")
        || (profile.answer_preferences.as_ref().is_none_or(|p| p.delivery == "Follow tone") && matches!(profile.tone, ResponseTone::Casual));
    let opening = match profile.tone {
        ResponseTone::Technical if conversational => "The checklist's done. Testing is the one thing left.",
        ResponseTone::Technical => "The launch checklist is complete; testing is the remaining dependency.",
        ResponseTone::Executive if conversational => "Launch is on track. Testing's next.",
        ResponseTone::Executive => "The launch is progressing, with testing as the next priority.",
        ResponseTone::Formal if conversational => "The checklist is done, and testing comes next.",
        ResponseTone::Formal => "The launch checklist is complete, and testing is next.",
        ResponseTone::Casual if conversational => "We've finished the launch checklist. Testing's next.",
        ResponseTone::Casual => "We have finished the launch checklist. Testing is next.",
        ResponseTone::Balanced if conversational => "We're done with the launch checklist. Testing's next.",
        ResponseTone::Balanced => "The launch checklist is done. Testing is next.",
    };
    let mut sentences = vec![opening, if conversational { "I'll send you an update once testing wraps up." } else { "I will share an update after testing." }];
    if !matches!(profile.length, crate::models::ResponseLength::Concise) { sentences.push(if conversational { "It'll have the test results in it." } else { "The update will cover the test results." }); }
    if matches!(profile.length, crate::models::ResponseLength::Comprehensive) { sentences.push(if conversational { "That's what we'll use to decide on launch." } else { "Testing will inform the next launch decision." }); }
    sentences
}

fn preview_answer(profile: &UserProfile, sentences: Vec<&str>) -> String {
     if profile.talking_points() {
        match profile.length {
            crate::models::ResponseLength::Concise => "• Checklist complete; testing next\n• Update after testing",
            crate::models::ResponseLength::Detailed => "• Checklist complete\n• Testing next\n• Update after testing",
            crate::models::ResponseLength::Comprehensive => "• Checklist complete\n• Testing next\n• Share test results afterward\n• Use results for the next launch decision",
        }.into()
    } else if profile.use_bullet_points && crate::adaptive_response_policy::meeting_group(profile.meeting_type) != crate::adaptive_response_policy::MeetingGroup::ClientCall {
        sentences.iter().map(|s| format!("• {s}")).collect::<Vec<_>>().join("\n")
    } else { sentences.join(" ") }
}
