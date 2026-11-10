use super::{clamp_profile_text, prompt_meeting_type, ContextState, PromptMeetingType};
use crate::config::AppConfig;
use crate::live_facts::{extract_fact_statements, extract_live_facts};
use crate::models::{ConversationTurn, QuestionCategory, SpeakerLabel, UserProfile};
use std::collections::HashSet;

pub(super) fn build_history_section(
    state: &ContextState,
    profile: &UserProfile,
    turn: &ConversationTurn,
    reserved_tokens: i32,
) -> String {
    let evidence_budget = (AppConfig::MAX_CONTEXT_TOKENS
        - system_prompt_token_reserve(profile)
        - reserved_tokens
        - 512)
        .clamp(0, 4_000) as u32;
    let (evidence_section, archived_tokens) = archived_evidence(state, turn, evidence_budget);
    let summary_section = build_summary_section(state);
    let summary_tokens = summary_section
        .as_ref()
        .map(|s| estimate_tokens_in(s, &state.detected_language))
        .unwrap_or(0);
    let recent_turns = recent_history_within_budget(
        state,
        profile,
        summary_tokens + archived_tokens + reserved_tokens + 128,
    );

    let mut sections: Vec<String> = Vec::new();
    if !evidence_section.is_empty() {
        sections.push(evidence_section);
    }
    if let Some(summary) = summary_section {
        sections.push(format!("=== Earlier Conversation Summary ===\n{}", summary));
    }
    sections.extend(recent_history_sections(&recent_turns, prompt_meeting_type(profile)));
    if sections.is_empty() {
        return session_start_label(prompt_meeting_type(profile)).to_string();
    }
    sections.join("\n\n")
}

fn recent_history_sections(turns: &[ConversationTurn], mode: PromptMeetingType) -> Vec<String> {
    let human: Vec<_> = turns.iter().filter(|turn| turn.speaker != SpeakerLabel::Ai).cloned().collect();
    let mut sections = Vec::new();
    if !human.is_empty() {
        sections.push(format!("=== Conversation History ===\n{}", history_lines(&human, mode).join("\n")));
    }
    let mut drafts = turns.iter().rev().filter(|turn| turn.speaker == SpeakerLabel::Ai);
    if let Some(draft) = drafts.next() {
        let text = super::context_user_prompt::escape_prompt_data(&prompt_representation(draft));
        // Older drafts are shown only so their wording is not repeated, clipped to
        // a few words' worth so the block stays cheap.
        let earlier: String = drafts.take(2).map(|d| {
            let clipped: String = prompt_representation(d).chars().take(160).collect();
            format!("<earlier_ai_draft>{}</earlier_ai_draft>\n", super::context_user_prompt::escape_prompt_data(&clipped))
        }).collect();
        sections.push(format!("=== Prior AI Draft (not human evidence) ===\n<prior_ai_draft>{text}</prior_ai_draft>\n{earlier}Use this only to understand a reference or edit a draft. It does not establish events, decisions or facts about participants. Ground those in human speech, profile facts, screen or reference evidence. If none supports the requested continuation, ask what to expand or give a clearly hypothetical explanation. Do not reuse a phrase or sentence pattern from these drafts in a new reply; say it in different words."));
    }
    sections
}

fn archived_evidence(
    state: &ContextState,
    request: &ConversationTurn,
    budget: u32,
) -> (String, i32) {
    let snapshot = state.evidence.snapshot(request, budget);
    let archived: Vec<_> = snapshot
        .turns
        .iter()
        .filter(|turn| !state.history.iter().any(|recent| recent.id == turn.id))
        .collect();
    let tokens = archived
        .iter()
        .map(|turn| turn.estimated_tokens() as i32 + 8)
        .sum::<i32>();
    let mut sections = Vec::new();
    if let Some(pending) = pending_request_section(&snapshot) {
        sections.push(pending);
    }
    if !archived.is_empty() {
        let text = archived
            .iter()
            .map(|turn| {
                super::context_user_prompt::escape_prompt_data(&prompt_representation(turn))
            })
            .collect::<Vec<_>>()
            .join("\n");
        sections.push(format!("=== Earlier Human Evidence (same conversation; preserve attribution and corrections) ===\n{text}"));
    }
    if snapshot.incomplete {
        sections.push("CONTEXT INCOMPLETE: Some earlier evidence exceeded the local context budget. Do not invent missing constraints; qualify any answer that depends on them.".to_string());
    }
    (sections.join("\n\n"), tokens)
}

fn pending_request_section(
    snapshot: &crate::conversation_evidence::ConversationSnapshot,
) -> Option<String> {
    let id = snapshot.pending_request_id.as_ref()?;
    let turn = snapshot.turns.iter().find(|turn| &turn.id == id)?;
    let text = super::context_user_prompt::escape_prompt_data(&turn.text);
    Some(format!("EARLIER REQUEST TO CONSIDER: <earlier_request>{text}</earlier_request>\nIf the latest speech completes or qualifies this request's scenario, answer the complete request using those constraints. Do not answer it again if the dialogue already resolved it; do not attach an unrelated topic to it."))
}

/// Prefix of the summary's first line, which carries the recall-worthy items
/// pulled out of turns that have scrolled out of verbatim history.
pub(super) const SUMMARY_FACTS_PREFIX: &str = "Key facts mentioned earlier: ";
/// Prefix of each verbatim fact-bearing sentence carried in the summary.
pub(super) const SUMMARY_STATEMENT_PREFIX: &str = "Said earlier — ";

/// Fold newly dropped turns into the rolled-up summary.
///
/// Two bounded parts, so the summary costs the same at turn 1,000 as at turn 30:
///
/// 1. one `Key facts mentioned earlier:` line — figures, dates and names
///    extracted verbatim from the dropped turns and carried forward, capped at
///    `HISTORY_SUMMARY_MAX_FACTS`. These are what recall questions ask about
///    once the sentence containing them is gone.
/// 2. at most `HISTORY_SUMMARY_MAX_STATEMENTS` `Said earlier —` lines: the
///    sentence each fact came from, with its speaker. Without them the facts
///    line is a bag of tokens and a careful model will not say which date was
///    the renewal date (qa-eval `cm-03`).
/// 3. at most `HISTORY_SUMMARY_MAX_ITEMS` narrative lines, newest kept.
///
/// The previous version passed the whole accumulated summary back in as a single
/// segment, so the item cap never applied to it and the summary grew by a line
/// per dropped turn until it crowded the live conversation out of the prompt
/// entirely. Splitting it back into lines here is what makes the cap real.
pub(super) fn merge_history_summary(
    existing: Option<String>,
    dropped_turns: &[ConversationTurn],
) -> Option<String> {
    let human_turns: Vec<_> = dropped_turns
        .iter()
        .filter(|turn| turn.speaker != SpeakerLabel::Ai)
        .cloned()
        .collect();
    let dropped_turns = human_turns.as_slice();
    let (existing_facts, existing_statements, existing_lines) = split_summary(existing.as_deref());

    let facts = cap_facts(
        merge_unique(existing_facts, facts_from_turns(dropped_turns)),
        AppConfig::HISTORY_SUMMARY_MAX_FACTS,
    );
    let statements = cap_facts(
        merge_unique(existing_statements, statements_from_turns(dropped_turns)),
        AppConfig::HISTORY_SUMMARY_MAX_STATEMENTS,
    );

    let mut lines = existing_lines;
    lines.extend(
        summarize_turns(dropped_turns)
            .lines()
            .map(str::trim)
            .filter(|line| !line.is_empty())
            .map(str::to_string),
    );
    let lines = suffix_owned(dedupe_lines(lines), AppConfig::HISTORY_SUMMARY_MAX_ITEMS);

    render_summary(&facts, &statements, &lines)
}

/// Split a stored summary back into (facts, statements, narrative lines).
fn split_summary(existing: Option<&str>) -> (Vec<String>, Vec<String>, Vec<String>) {
    let Some(text) = existing else {
        return (Vec::new(), Vec::new(), Vec::new());
    };
    let mut facts = Vec::new();
    let mut statements = Vec::new();
    let mut lines = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        match trimmed.strip_prefix(SUMMARY_FACTS_PREFIX) {
            Some(rest) => facts.extend(
                rest.split(", ")
                    .map(str::trim)
                    .filter(|f| !f.is_empty())
                    .map(str::to_string),
            ),
            None => match trimmed.strip_prefix(SUMMARY_STATEMENT_PREFIX) {
                Some(rest) => statements.push(rest.trim().to_string()),
                None => lines.push(trimmed.to_string()),
            },
        }
    }
    (facts, statements, lines)
}

/// Every prune re-emits the same "Earlier topics:" line, and a repeated line
/// buys nothing but tokens.
fn dedupe_lines(lines: Vec<String>) -> Vec<String> {
    let mut seen: HashSet<String> = HashSet::new();
    lines
        .into_iter()
        .filter(|line| seen.insert(line.to_lowercase()))
        .collect()
}

fn render_summary(facts: &[String], statements: &[String], lines: &[String]) -> Option<String> {
    let mut out: Vec<String> = Vec::new();
    if !facts.is_empty() {
        out.push(format!("{}{}", SUMMARY_FACTS_PREFIX, facts.join(", ")));
    }
    out.extend(
        statements
            .iter()
            .map(|s| format!("{}{}", SUMMARY_STATEMENT_PREFIX, s)),
    );
    out.extend(lines.iter().cloned());
    if out.is_empty() {
        None
    } else {
        Some(out.join("\n"))
    }
}

/// Extractive and instant — the same regex pass the live-facts strip uses, so a
/// long meeting costs no extra model call to stay recallable.
fn facts_from_turns(turns: &[ConversationTurn]) -> Vec<String> {
    turns
        .iter()
        .flat_map(|turn| {
            extract_live_facts(
                turn.text.clone(),
                AppConfig::HISTORY_SUMMARY_MAX_FACTS as u32,
            )
        })
        .map(|fact| fact.text)
        .collect()
}

fn statements_from_turns(turns: &[ConversationTurn]) -> Vec<String> {
    turns
        .iter()
        .flat_map(|turn| {
            extract_fact_statements(
                turn.text.clone(),
                summary_speaker(turn.speaker).to_string(),
                AppConfig::HISTORY_SUMMARY_MAX_STATEMENTS as u32,
            )
        })
        .collect()
}

/// Must match `summarySpeaker` in ConversationContextManager.swift.
fn summary_speaker(speaker: SpeakerLabel) -> &'static str {
    match speaker {
        SpeakerLabel::Interviewer => "Other speaker",
        SpeakerLabel::Candidate => "You",
        SpeakerLabel::Ai => "AI draft (not human evidence)",
        SpeakerLabel::Unknown => "Unknown speaker",
    }
}

fn merge_unique(existing: Vec<String>, incoming: Vec<String>) -> Vec<String> {
    let mut seen: HashSet<String> = HashSet::new();
    let mut out: Vec<String> = Vec::new();
    for value in existing.into_iter().chain(incoming) {
        let trimmed = value.trim().to_string();
        if trimmed.is_empty() {
            continue;
        }
        if seen.insert(trimmed.to_lowercase()) {
            out.push(trimmed);
        }
    }
    out
}

/// Keep both ends of the meeting. The opening — a contract value, a deadline —
/// is the most likely thing to be asked about and the least likely to still be
/// in verbatim history, but the most recent facts matter too, so a full list is
/// trimmed from the middle rather than from either end.
fn cap_facts(facts: Vec<String>, max: usize) -> Vec<String> {
    if facts.len() <= max {
        return facts;
    }
    let head = max / 2;
    let tail = max - head;
    let mut out: Vec<String> = facts[..head].to_vec();
    out.extend_from_slice(&facts[facts.len() - tail..]);
    out
}

fn history_lines(
    recent_turns: &[ConversationTurn],
    meeting_type: PromptMeetingType,
) -> Vec<String> {
    let verbatim_count = AppConfig::VERBATIM_HISTORY_TURNS;
    recent_turns
        .iter()
        .enumerate()
        .map(|(index, turn)| {
            let distance_from_end = recent_turns.len() - 1 - index;
            if distance_from_end < verbatim_count {
                prompt_representation(turn)
            } else {
                compress_turn_for_prompt(turn, meeting_type)
            }
        })
        .collect()
}

fn recent_history_within_budget(
    state: &ContextState,
    profile: &UserProfile,
    reserved_tokens: i32,
) -> Vec<ConversationTurn> {
    let system_prompt_reserve = system_prompt_token_reserve(profile);
    let budget = (AppConfig::MAX_CONTEXT_TOKENS - system_prompt_reserve - reserved_tokens).max(0);
    let mut token_count = 0;
    let mut result: Vec<ConversationTurn> = Vec::new();

    for turn in state.history.iter().rev() {
        let turn_tokens = estimated_tokens(turn);
        if token_count + turn_tokens > budget {
            break;
        }
        token_count += turn_tokens;
        result.insert(0, turn.clone());
    }
    result
}

fn build_summary_section(state: &ContextState) -> Option<String> {
    match &state.historical_summary {
        Some(s) if !s.trim().is_empty() => Some(s.clone()),
        _ => None,
    }
}

fn prompt_representation(turn: &ConversationTurn) -> String {
    let role = match turn.speaker {
        SpeakerLabel::Interviewer => "Interviewer",
        SpeakerLabel::Candidate => "You",
        SpeakerLabel::Ai => "AI draft (not human evidence)",
        SpeakerLabel::Unknown => "Unknown",
    };
    format!(
        "{}: {}",
        role,
        crate::answer_diagram::without_diagram(&turn.text)
    )
}

fn compress_turn_for_prompt(turn: &ConversationTurn, meeting_type: PromptMeetingType) -> String {
    if turn.speaker == SpeakerLabel::Interviewer {
        return prompt_representation(turn);
    }

    // A diagram is for the screen; the history only needs what was said.
    let compressed = compress_turn_text(
        &crate::answer_diagram::without_diagram(&turn.text),
        AppConfig::COMPRESSED_HISTORY_MAX_SENTENCES,
    );
    let role = match turn.speaker {
        SpeakerLabel::Interviewer => interviewer_name(meeting_type),
        SpeakerLabel::Candidate => "You",
        SpeakerLabel::Ai => "AI draft (not human evidence)",
        SpeakerLabel::Unknown => "Unknown",
    };
    format!("[{}] {}", role, compressed)
}

fn interviewer_name(meeting_type: PromptMeetingType) -> &'static str {
    match meeting_type {
        PromptMeetingType::Interview => "Interviewer",
        PromptMeetingType::Meeting => "Colleague",
        PromptMeetingType::ClientCall => "Client",
        PromptMeetingType::Casual => "Person",
        PromptMeetingType::Brainstorming => "Facilitator",
        PromptMeetingType::Presentation => "Audience",
        PromptMeetingType::Unknown => "Speaker",
    }
}

fn compress_turn_text(text: &str, max_sentences: usize) -> String {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return trimmed.to_string();
    }

    let sentences = split_into_sentences(trimmed);
    if sentences.len() <= max_sentences {
        return trimmed.to_string();
    }
    sentences
        .into_iter()
        .take(max_sentences)
        .collect::<Vec<_>>()
        .join(" ")
}

fn split_into_sentences(text: &str) -> Vec<String> {
    let mut sentences: Vec<String> = Vec::new();
    let mut current = String::new();
    for ch in text.chars() {
        current.push(ch);
        if matches!(ch, '.' | '!' | '?') {
            let sentence = current.trim();
            if !sentence.is_empty() {
                sentences.push(sentence.to_string());
            }
            current.clear();
        }
    }
    let remainder = current.trim();
    if !remainder.is_empty() {
        sentences.push(remainder.to_string());
    }
    sentences
}

fn session_start_label(meeting_type: PromptMeetingType) -> &'static str {
    match meeting_type {
        PromptMeetingType::Interview => "=== Start of Interview ===",
        PromptMeetingType::Meeting => "=== Start of Meeting ===",
        PromptMeetingType::ClientCall => "=== Start of Client Call ===",
        PromptMeetingType::Casual => "=== Start of Conversation ===",
        PromptMeetingType::Brainstorming => "=== Start of Brainstorming Session ===",
        PromptMeetingType::Presentation => "=== Start of Presentation ===",
        PromptMeetingType::Unknown => "=== Start of Conversation ===",
    }
}

fn summarize_turns(turns: &[ConversationTurn]) -> String {
    if turns.is_empty() {
        return String::new();
    }

    let mut segments = topic_segments(turns);
    let qa_segments = summarize_question_answer_pairs(turns);
    if !qa_segments.is_empty() {
        segments.extend(qa_segments);
        return summarize_summary_segments(&segments);
    }

    segments.extend(single_speaker_summary_segments(turns));
    summarize_summary_segments(&segments)
}

fn topic_segments(turns: &[ConversationTurn]) -> Vec<String> {
    let categories: Vec<String> = turns
        .iter()
        .filter(|t| t.speaker == SpeakerLabel::Interviewer)
        .map(|t| t.question_category.serialized_value().to_string())
        .filter(|v| v != QuestionCategory::Unknown.serialized_value())
        .collect();

    if categories.is_empty() {
        return Vec::new();
    }

    let mut seen: Vec<String> = Vec::new();
    for category in &categories {
        if !seen.contains(category) {
            seen.push(category.clone());
        }
    }
    let topic_text = seen.into_iter().take(3).collect::<Vec<_>>().join(", ");
    vec![format!("Earlier topics: {}.", topic_text)]
}

fn single_speaker_summary_segments(turns: &[ConversationTurn]) -> Vec<String> {
    let mut segments: Vec<String> = turns
        .iter()
        .filter(|t| t.speaker == SpeakerLabel::Interviewer)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .take(3)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .map(|turn| format!("Q: {}", clamp_summary_text(&turn.text)))
        .collect();

    segments.extend(
        turns
            .iter()
            .filter(|t| t.speaker == SpeakerLabel::Candidate)
            .collect::<Vec<_>>()
            .into_iter()
            .rev()
            .take(3)
            .collect::<Vec<_>>()
            .into_iter()
            .rev()
            .map(|turn| format!("-> A: {}", clamp_summary_text(&turn.text))),
    );
    segments
}

fn summarize_question_answer_pairs(turns: &[ConversationTurn]) -> Vec<String> {
    let mut pending_question: Option<String> = None;
    let mut pairs: Vec<String> = Vec::new();

    for turn in turns {
        match turn.speaker {
            SpeakerLabel::Interviewer => {
                pending_question = Some(clamp_summary_text(&turn.text));
            }
            SpeakerLabel::Candidate | SpeakerLabel::Ai => {
                if let Some(question) = pending_question.take() {
                    pairs.push(format!(
                        "Q: {}\n-> A: {}",
                        question,
                        clamp_summary_text(&crate::answer_diagram::without_diagram(&turn.text))
                    ));
                }
            }
            SpeakerLabel::Unknown => {}
        }
    }

    suffix_owned(pairs, 3)
}

fn summarize_summary_segments(segments: &[String]) -> String {
    let lines: Vec<String> = segments
        .iter()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    suffix_owned(lines, AppConfig::HISTORY_SUMMARY_MAX_ITEMS).join("\n")
}

fn suffix_owned<T: Clone>(items: Vec<T>, n: usize) -> Vec<T> {
    let len = items.len();
    items[len.saturating_sub(n)..].to_vec()
}

fn clamp_summary_text(text: &str) -> String {
    clamp_profile_text(text, 140)
}

fn estimated_tokens(turn: &ConversationTurn) -> i32 {
    ((turn.text.chars().count() as i32) / 4).max(1)
}

fn estimate_tokens_in(text: &str, language_code: &str) -> i32 {
    if text.trim().is_empty() {
        return 0;
    }
    let normalized = language_code.to_lowercase();
    let cjk = ["zh", "ja", "ko", "zh-hans", "zh-hant"];
    let dense = ["ar", "bn", "hi", "ru", "th", "he", "fa", "ur", "ka", "my"];

    let divisor = if cjk.contains(&normalized.as_str()) {
        1.5
    } else if dense.contains(&normalized.as_str()) {
        2.2
    } else {
        4.0
    };

    let count = text.chars().count() as f64;
    (count / divisor).ceil().max(1.0) as i32
}

fn system_prompt_token_reserve(profile: &UserProfile) -> i32 {
    let mut reserve: i32 = 1_800;
    if !profile.resume_text.is_empty() {
        let n = AppConfig::PROMPT_RESUME_MAX_CHARACTERS.min(profile.resume_text.chars().count());
        reserve += (n / 4) as i32;
    }
    if !profile.job_description.is_empty() {
        let n = AppConfig::PROMPT_JOB_DESCRIPTION_MAX_CHARACTERS
            .min(profile.job_description.chars().count());
        reserve += (n / 4) as i32;
    }
    if !profile.extra_context.is_empty() {
        let n = AppConfig::PROMPT_EXTRA_CONTEXT_MAX_CHARACTERS
            .min(profile.extra_context.chars().count());
        reserve += (n / 4) as i32;
    }
    reserve + 300
}
