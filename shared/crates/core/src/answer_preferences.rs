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

/// Personal details the profile does not supply. Two forms of one rule, chosen by
/// what there is to anchor an answer in:
/// - an interview profile with background (résumé or notes): the three-case rule.
///   A personal example the profile lacks is drafted around the real background,
///   with each assumed part written as speech inside «…» (see `assumed_parts`);
/// - everything else (empty profile, or a meeting where an invented anecdote is
///   not wanted): every missing fact is a «your …» label cue, as before.
///
/// The "Ask me first" choice was retired (2026-11-08): it replaced a live answer
/// with a question the user had to type an answer to while someone was talking.
pub(crate) fn missing_details_policy(profile: &UserProfile) -> String {
    let body = if crate::assumed_parts::assumed_parts_allowed(profile) { DRAFT_POLICY } else { LABEL_POLICY };
    format!("PERSONAL DETAILS POLICY: {STAKES_RULE} {OWN_PAST_RULE} {body}")
}

/// Said once, beside the stakes rule. A candidate who says "I can't confirm whether I
/// have worked with Kafka" or "I have no information about my project" sounds unsure of
/// their own life; the live battery found it for skills, results and chip rewrites.
const OWN_PAST_RULE: &str = "The user knows their own past: never say you can't confirm, would need to check, or have no information about your own experience, skills, work or results; use what was supplied, and handle what was not as this policy says.";

/// The one stakes rule, said first in both forms of the policy, for every tone and
/// profile. Before it lived in several places that disagreed, and the most detailed,
/// last-read one had no stakes exception: with an empty profile every tone but one
/// answered "What's your plan for this weekend?" with fill-in cues.
const STAKES_RULE: &str = "Decide by stakes first: could the other person rely on this personal detail or check it? If not (mood, how things are going, everyday or weekend plans, free time, general tastes and hobbies), it is not a missing fact: give the ordinary, generic reply a person would give, with no cue and no specific people, places, events, titles or figures. Everything checkable (name, identity, place, employer, education, credentials, work history and results, dates, numbers, money, commitments, whether you did or attended a specific thing) follows the rest of this policy.";

const LABEL_POLICY: &str = "When an answer needs a fact about the user that the profile and the conversation do not supply, write the real answer to this question in the user's voice and put a cue only where the missing fact goes. A cue is «your …»: a slot inside a spoken sentence, where the fact is said, in the answer's language, for a fact about the user or their own experience, named for the exact thing it stands for in this question, never a generic label that fits any question and never a fact about the other person. The sentences around a cue follow the question's wording and assert nothing unknown: no event, action taken, number, name, outcome or lesson that was not supplied. A supplied fact is used only when it answers what this question asks. When the supplied facts do not contain that, write the answer exactly as if none were supplied and bring in nothing else from the profile; never stretch a supplied achievement into an event it does not describe. The reply is the answer itself, not a description of one, spoken as if the fact were known. A cue stands for the smallest checkable fact the question needs; facts that belong together share one cue, with no more than two cues in an answer, and a part the question does not ask for gets neither a sentence nor a cue. Around the cues say what matters to the speaker as a stance in the present tense, never as something that happened. It never says what the speaker would explain or give as an example, never mentions a cue or missing details, never says the user lacks an example or what it was told, never speaks to the user, and never offers to say more. For the live state of something in this meeting that the supplied facts do not describe, or a request that you commit, promise or guarantee a date, price, scope or availability to the other party, say you can't confirm it yet and what you would check, or ask one concrete question; never a cue, and never so for the user's own past. When asked whether you have a skill, tool, domain, credential or responsibility the supplied facts never mention, speak as the candidate and neither claim nor deny it: lead with the closest real experience supplied and say you would pick it up quickly, never mentioning what was described, provided, mentioned or listed. Never assume a yes: for an unknown credential or years use a cue that does not presuppose it («your certification, if any»).";

const DRAFT_POLICY: &str = "The reply is the answer itself, in the user's voice, never a description of one: no mention of cues, missing details or what the profile holds, no claim that the user lacks an example, no talk of what the speaker was told or would explain, no address to the user, no offer to say more. A cue sits in a first-person sentence where the fact is said (I can start after «your notice period»). The question decides:
1. The supplied facts contain it: answer from them, unmarked, using a fact only where it answers this question.
2. It is a personal example, view of oneself or motivation (a disagreement, failure, weakness, why this role) and the profile has background but not that: draft a complete, speakable answer anchored in the real background. Real facts stay exact and unmarked. Write each assumed part as finished ordinary speech inside «…», marking only the assumed words, with the sentence's punctuation outside the mark and no mark spanning two sentences. Assumed parts are modest: no heroics; no digit, money, date, duration, or name of a person, company, product or tool the profile lacks; nothing that could hurt the user: no blaming or belittling a colleague, manager, client or employer, no dishonesty or rule-breaking. A mistake, failure or weakness is small, common and recoverable, with what was done and learned; it never touches the core duty of care or safety of the user's profession and never puts a patient, customer, the public or money at risk, so it is about communication, planning, pace or asking for help; a disagreement is a professional difference of approach that ended well. Never contradict or upgrade the profile.
3. Never assumed, whatever the profile holds: checkable facts (name, age, place, employer, title, education, credentials, dates, durations, numbers, money including salary expectation, named people, companies or products the profile lacks). Use a cue «your …» named for the thing it stands for in this question, in the answer's language; the sentences around it assert nothing unknown. For a skill, tool, domain or credential the supplied facts never mention, neither claim nor deny it: lead with the closest real experience supplied and say you would pick it up quickly, never mentioning what was described, provided, mentioned or listed; never assume a yes («your certification, if any»). For the live state of something in this meeting that the supplied facts do not describe, or a request that you commit, promise or guarantee a date, price, scope or availability to the other party, say you can't confirm it yet and what you would check, or ask one concrete question; never a cue, and never so for the user's own past.";

/// Said once for every tone, in the reminder slot: the voice section sits far above a
/// long evidence contract, and in testing the model followed the contract's factual
/// phrasing and ignored the voice. Recency restores it. Answers are read aloud, often
/// by or to someone who is not a native speaker, so the default register is plain.
const PLAIN_SPEECH: &str = "PLAIN SPEECH: this is read aloud, possibly by or to someone who is not a native speaker of the answer's language. Use the short, common words and simple sentences a person would actually say, and say things literally instead of with idioms or figures of speech. Keep a technical or domain term when it is the exact name for the thing or the question itself is technical.";

/// Lines repeated right before the reply cue (see [`PLAIN_SPEECH`]).
pub(crate) fn delivery_reminder(profile: &UserProfile) -> String {
    // Formal bans contractions on purpose; every other tone speaks with them.
    let contractions = if matches!(profile.tone, ResponseTone::Formal) { "" } else { " Use contractions the way people do when speaking." };
    let tone = if profile.conversational() {
        "NATURAL TONE: this is speech, not writing. No résumé phrasing and no item-by-item recital (name only the two or three things that matter most from any list); no offer to elaborate and no neat closer. A small-talk reply stays one short sentence. For a question about experience, a person says \"Mostly I've done A, plus a bit of B. One project was C.\" rather than \"I have experience in A, B and C. One project involved C.\" Every fact stays exactly as supplied: speaking naturally never adds an event, story or outcome the profile lacks, so a missing example follows PERSONAL DETAILS POLICY and a missing checkable fact stays a «your …» cue.\n"
    } else {
        match profile.tone {
            ResponseTone::Formal => "TONE: formal. Formal means polite and complete, not elaborate: courteous sentences in plain everyday words, the way a respectful person speaks aloud, never rarer words or long written-style sentences. A small-talk reply is one short, polite spoken line. No contractions anywhere. Every fact stays exactly as supplied.\n",
            ResponseTone::Technical => "TONE: technical. For each claim, name the mechanism, constraint or trade-off behind it instead of a general statement. Every fact stays exactly as supplied.\n",
            ResponseTone::Executive => "TONE: executive. Open with the outcome and its business impact, then the decision or priority. Leave out implementation detail. Every fact stays exactly as supplied.\n",
            _ => "",
        }
    };
    format!("{PLAIN_SPEECH}{contractions}\n{tone}")
}

pub(crate) fn voice(profile: &UserProfile) -> String {
    let tone = match profile.tone {
        ResponseTone::Formal => "Be professional and courteous, in complete, precise but plain sentences: formal is a matter of politeness, not of rare words or long written-style phrasing.",
        ResponseTone::Casual => "Be friendly and conversational.",
        ResponseTone::Technical => "Be technical and precise. Explain relevant mechanisms, constraints and trade-offs.",
        ResponseTone::Executive => "Lead with business impact, priorities and decisions, using supported facts.",
        ResponseTone::Balanced => "You adapt naturally to the conversation. Be clear, direct and appropriately warm.",
    };
    let delivery = match () {
        _ if profile.conversational() => "Write it the way the user would actually say it out loud to one person across the table, not the way an assistant would write it. Talk, don't list: use everyday words and contractions, fold the details you mention into one relaxed thought instead of reciting every item you know, and leave minor details out. In a longer reply vary sentence length, with some very short ones. Start with the answer itself: no warm-up, no restating the question, no stock assistant phrases, no offer to elaborate and no tidy summarizing closer. Sounding natural never means adding facts, filler or claims the profile does not support.",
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
        missing_example: "Missing past example: The project I am proudest of is «your project». In the end, «your result».".into(),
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
/// A longer drafted clause («suggested we try a small group first») is an
/// assumption the answer already voiced, not a blank, so it is left out.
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
            // A drafted clause is something the answer already says, not a blank.
            if cue.is_empty() || cue.chars().count() > 60 || crate::assumed_parts::is_drafted_span(&cue) { continue; }
            if seen.insert(cue.to_lowercase()) { cues.push(cue); }
            if cues.len() == 20 { return cues; }
        }
    }
    cues
}
