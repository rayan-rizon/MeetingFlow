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
    /// Natural speech is the casual tone. The separate delivery switch was retired
    /// (2026-11-08); a stored delivery value no longer changes anything.
    pub(crate) fn conversational(&self) -> bool { matches!(self.tone, ResponseTone::Casual) }
}

/// Missing personal details always become editable «your …» cues. The "Ask me
/// first" choice was retired (2026-11-08): it replaced a live answer with a
/// question the user had to type an answer to while someone was talking.
pub(crate) fn missing_details_policy(_profile: &UserProfile) -> &'static str {
    "PERSONAL DETAILS POLICY: When an answer requires an unknown personal detail, use a neutral editable «your …» cue in the answer's language. Supplied facts come first: if the profile holds a relevant event, build the answer from it and put a cue only on the specific part that is missing. Only when the user is asked to recount their own past incident and nothing relevant is supplied, give an editable story scaffold: When «your situation» happened, I «your actions». The result was «your outcome». Every unknown action, motive and outcome stays entirely within its cue. Do not add unsupported actions around cues, and never stretch a supplied achievement into an event it does not describe (a disagreement, failure, conflict or lesson). Never narrate the gap (\"that isn't in my details\"): the cue itself is the answer. The scaffold is the whole reply: add no sentence before or after it that explains the missing information. When asked what happened in a current event, incident or project that the supplied facts do not describe, never use the scaffold and never invent an explanation: say briefly that you will confirm the details, or ask one concrete question. When asked about a skill, tool, domain, credential or responsibility that the supplied facts never mention, speak as the candidate and neither claim nor deny it: lead with the closest real experience from the supplied facts, then say you would get up to speed on it quickly, and ask what the work involves only if that helps. Never comment on what your background does or does not contain (\"not listed\", \"not described\", \"in my details\") and never say you need to confirm your own experience. Never assume a yes: a cue must not follow \"I have used\" or \"I have\"; for an unknown credential or number of years use a cue that does not presuppose it («your certification, if any», «your years with it, if any»). Missing work figures need confirmation. For social participation that is unknown, a topical question is sufficient."
}

/// One line repeated right before the reply cue. The voice section sits far above a
/// long evidence contract, and in testing the model followed the contract's
/// factual phrasing and ignored the voice. Recency restores it.
pub(crate) fn delivery_reminder(profile: &UserProfile) -> &'static str {
    if profile.conversational() {
        "NATURAL TONE: this is speech, not writing. Contractions and everyday words; no résumé phrasing, no item-by-item recital (name only the two or three things that matter most from any list, skip the rest); no offer to elaborate and no neat closer. Register example: a person says \"Mostly I've done A, plus a bit of B. One project was C.\" rather than \"I have experience in A, B and C. One project involved C.\" Every fact stays exactly as supplied: speaking naturally never adds an event, story or outcome the profile lacks, so a missing example stays a «your …» cue.\n"
    } else {
        match profile.tone {
            ResponseTone::Formal => "TONE: formal. Complete, precise sentences and no contractions anywhere. Every fact stays exactly as supplied.\n",
            ResponseTone::Technical => "TONE: technical. For each claim, name the mechanism, constraint or trade-off behind it instead of a general statement. Every fact stays exactly as supplied.\n",
            ResponseTone::Executive => "TONE: executive. Open with the outcome and its business impact, then the decision or priority. Leave out implementation detail. Every fact stays exactly as supplied.\n",
            _ => "",
        }
    }
}

pub(crate) fn voice(profile: &UserProfile) -> String {
    let tone = match profile.tone {
        ResponseTone::Formal => "Use professional, complete, precise sentences.",
        ResponseTone::Casual => "Be friendly and conversational.",
        ResponseTone::Technical => "Be technical and precise. Explain relevant mechanisms, constraints and trade-offs.",
        ResponseTone::Executive => "Lead with business impact, priorities and decisions, using supported facts.",
        ResponseTone::Balanced => "You adapt naturally to the conversation. Be clear, direct and appropriately warm.",
    };
    let delivery = match () {
        _ if profile.conversational() => "Write it the way the user would actually say it out loud to one person across the table, not the way an assistant would write it. Talk, don't list: use everyday words and contractions, fold the details you mention into one relaxed thought instead of reciting every item you know, and leave minor details out. Vary sentence length, with some very short ones. Start with the answer itself: no warm-up, no restating the question, no stock assistant phrases, no offer to elaborate and no tidy summarizing closer. Keep the selected tone's subject focus. Sounding natural never means adding facts, filler or claims the profile does not support.",
        _ if matches!(profile.tone, ResponseTone::Formal) => "You use no contractions whatsoever.",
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
        missing_example: "Missing past example: When «your situation» happened, I «your actions». The result was «your outcome».".into(),
    }
}

fn preview_sentences(profile: &UserProfile) -> Vec<&'static str> {
    let conversational = profile.conversational();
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
    } else { sentences.join(" ") }
}

/// The distinct «your …» fill-in cues across a meeting's answers, in order of
/// first appearance ("your hobbies", "your notice period"). After the meeting
/// the user fills these into Quick facts once instead of mid-conversation.
#[uniffi::export]
pub fn fill_in_cues(texts: Vec<String>) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    let mut cues = Vec::new();
    for text in &texts {
        let mut rest = text.as_str();
        while let Some(start) = rest.find('«') {
            let after = &rest[start + '«'.len_utf8()..];
            let Some(end) = after.find('»') else { break };
            let cue = after[..end].split_whitespace().collect::<Vec<_>>().join(" ");
            rest = &after[end + '»'.len_utf8()..];
            if cue.is_empty() || cue.chars().count() > 60 { continue; }
            if seen.insert(cue.to_lowercase()) { cues.push(cue); }
            if cues.len() == 20 { return cues; }
        }
    }
    cues
}
