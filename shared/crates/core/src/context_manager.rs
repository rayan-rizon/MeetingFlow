use crate::config::AppConfig;
use crate::models::{
    ConversationTurn, MeetingType, QuestionCategory, SpeakerLabel, UserProfile, UtteranceIntent,
};
use crate::question_classifier::classify_question;

use std::collections::HashSet;
use std::sync::Mutex;

mod context_adaptive;
mod context_history;
mod context_meeting;
mod context_system;
mod context_user_prompt;


// ─────────────────────────────────────────────
// MARK: - Prompt Meeting Type
// ─────────────────────────────────────────────
//
// The Swift `MeetingType` enum has exactly 7 cases that drive the prompt text
// (interview, meeting, clientCall, presentation, casual, brainstorming,
// unknown). The shared Rust `MeetingType` enum carries a larger product-facing
// set of variants. To reproduce the Swift prompts byte-for-byte we collapse the
// Rust variants onto these 7 prompt "buckets", and use the Swift display names
// (which differ from the Rust display names) for the bucket.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PromptMeetingType {
    Interview,
    Meeting,
    ClientCall,
    Presentation,
    Casual,
    Brainstorming,
    Unknown,
}

impl PromptMeetingType {
    /// Map a shared-core `MeetingType` onto the 7 Swift prompt buckets.
    fn from_meeting_type(meeting_type: MeetingType) -> Self {
        match meeting_type {
            MeetingType::Interview => PromptMeetingType::Interview,
            MeetingType::BusinessMeeting
            | MeetingType::TeamSync
            | MeetingType::OneOnOne
            | MeetingType::ProjectPlanning => PromptMeetingType::Meeting,
            MeetingType::SalesCall | MeetingType::CustomerSupport => PromptMeetingType::ClientCall,
            MeetingType::Presentation | MeetingType::Training => PromptMeetingType::Presentation,
            MeetingType::Casual | MeetingType::Networking => PromptMeetingType::Casual,
            MeetingType::Brainstorming => PromptMeetingType::Brainstorming,
            MeetingType::Unknown => PromptMeetingType::Unknown,
        }
    }

    /// Swift `MeetingType.displayName` (== rawValue) used verbatim in prompts.
    fn display_name(self) -> &'static str {
        match self {
            PromptMeetingType::Interview => "Interview",
            PromptMeetingType::Meeting => "Business Meeting",
            PromptMeetingType::ClientCall => "Client / Support Call",
            PromptMeetingType::Presentation => "Presentation / Workshop",
            PromptMeetingType::Casual => "Casual Conversation",
            PromptMeetingType::Brainstorming => "Brainstorming / Ideation",
            PromptMeetingType::Unknown => "General",
        }
    }
}

fn prompt_meeting_type(profile: &UserProfile) -> PromptMeetingType {
    PromptMeetingType::from_meeting_type(profile.meeting_type)
}

// MARK: - UtteranceIntent / QuestionCategory display helpers (Swift parity)
// ─────────────────────────────────────────────

fn intent_display_name(intent: UtteranceIntent) -> &'static str {
    match intent {
        UtteranceIntent::Question => "Question",
        UtteranceIntent::CheckIn => "Check-in",
        UtteranceIntent::Acknowledgement => "Acknowledgement",
        UtteranceIntent::Instruction => "Instruction",
        UtteranceIntent::Scheduling => "Scheduling",
        UtteranceIntent::Statement => "Statement",
        UtteranceIntent::Filler => "Filler",
        UtteranceIntent::Unknown => "General",
    }
}

// ─────────────────────────────────────────────
// MARK: - ContextManager
// ─────────────────────────────────────────────

/// Manages conversation history and builds context-aware prompts for Gemini.
/// Ported from the Swift `ConversationContextManager` — reproduces its prompt
/// output byte-for-byte. Uses `Mutex` for interior mutability (UniFFI `&self`).
#[derive(uniffi::Object)]
pub struct ContextManager {
    inner: Mutex<ContextState>,
    max_turns: usize,
}

struct ContextState {
    history: Vec<ConversationTurn>,
    detected_language: String,
    historical_summary: Option<String>,
    /// Last screen-context string seen, for the unchanged-since-last-turn dedup
    /// (mirrors Swift `previousScreenContextHash`; we compare the string directly).
    previous_screen_context: Option<String>,
}

// Matches the STT source-reconciliation window: a system-audio final can arrive
// several seconds after the mic-bleed final on a slow device or cloud engine.
const CROSS_SPEAKER_DEDUP_WINDOW_MS: i64 = 8_000;
const CROSS_SPEAKER_SIMILARITY_THRESHOLD: f64 = 0.65;
const CROSS_SPEAKER_CONTAINMENT_THRESHOLD: f64 = 0.60;
const CROSS_SPEAKER_SEQUENCE_THRESHOLD: f64 = 0.60;
/// Below this many words a turn carries too little signal to be judged across
/// the full reconciliation window.
const SHORT_TURN_TOKEN_COUNT: usize = 4;
const SHORT_TURN_DEDUP_WINDOW_MS: i64 = 1_500;

/// Negation words that flip a sentence's meaning while leaving its vocabulary
/// almost untouched — invisible to any set-based similarity measure.
const NEGATION_TOKENS: [&str; 20] = [
    "not", "no", "never", "dont", "doesnt", "didnt", "cant", "cannot", "wont", "shouldnt",
    "wouldnt", "isnt", "arent", "wasnt", "werent", "nothing", "nobody", "neither", "nor",
    "without",
];

#[uniffi::export]
impl ContextManager {
    /// Create a new ContextManager with default configuration.
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(ContextState {
                history: Vec::new(),
                detected_language: "en".to_string(),
                historical_summary: None,
                previous_screen_context: None,
            }),
            max_turns: AppConfig::MAX_HISTORY_TURNS,
        }
    }

    /// Add a new turn to the conversation history.
    pub fn add_turn(&self, turn: ConversationTurn) {
        let mut state = self.lock();

        match resolve_incoming_turn(&state.history, &turn) {
            TurnIngestDecision::Append => state.history.push(turn.clone()),
            TurnIngestDecision::Replace(index, replacement) => state.history[index] = replacement,
            TurnIngestDecision::Drop => return,
        }

        if turn.confidence > 0.7 {
            state.detected_language = turn.detected_language.clone();
        }

        self.prune_history_if_needed(&mut state);
    }

    /// Clear all conversation history (new session).
    pub fn clear_history(&self) {
        let mut state = self.lock();
        state.history.clear();
        state.historical_summary = None;
    }

    /// Build the system instruction for Gemini's `system_instruction` field.
    pub fn build_system_instruction(&self, profile: &UserProfile) -> String {
        build_system_prompt(profile)
    }

    /// Build the user prompt for a given turn + resolved policy.
    pub fn build_prompt_for_turn(
        &self,
        turn: ConversationTurn,
        profile: &UserProfile,
        pinned_turns: Vec<ConversationTurn>,
        screen_context: String,
    ) -> String {
        self.build_prompt_for_turn_with_references(turn, profile, pinned_turns, screen_context, None, None)
    }

    /// The text this turn searches the reference documents with — what the
    /// platform embeds for `reference_query_vector`.
    pub fn reference_query_for_turn(&self, turn: ConversationTurn) -> String {
        let state = self.lock();
        context_user_prompt::reference_query(&state, &turn)
    }

    /// [`Self::build_prompt_for_turn`] plus the passages of the profile's
    /// reference documents that this turn is about. `reference_query_vector`
    /// is [`Self::reference_query_for_turn`] embedded (base64 float32); None
    /// ranks by words alone.
    pub fn build_prompt_for_turn_with_references(
        &self,
        turn: ConversationTurn,
        profile: &UserProfile,
        pinned_turns: Vec<ConversationTurn>,
        screen_context: String,
        references: Option<std::sync::Arc<crate::reference_documents::ReferenceLibrary>>,
        reference_query_vector: Option<String>,
    ) -> String {
        let policy = crate::adaptive_response_policy::resolve_adaptive_policy(
            turn.clone(), profile.clone(), "en".to_string());
        let mut state = self.lock();
        context_user_prompt::build_user_prompt(context_user_prompt::UserPromptRequest {
            state: &mut state,
            turn: &turn,
            profile,
            policy: Some(&policy),
            pinned_turns: &pinned_turns,
            screen_context: &screen_context,
            references: references.as_deref(),
            reference_query_vector: reference_query_vector.as_deref(),
        })
    }

    /// Replace the prompt-history snapshot directly from the platform's already
    /// deduped + pruned history and its computed summary. No dedup/prune/
    /// summarize is re-run here — the platform stays the source of truth for
    /// history management, so prompt output exactly matches the platform inputs.
    pub fn set_history_snapshot(&self, mut history: Vec<ConversationTurn>, summary: Option<String>) {
        // The platform normally supplies an already-pruned history, but this
        // public FFI boundary must enforce the same hard cap as `add_turn`.
        // Keep the newest turns because they carry the active conversation.
        if history.len() > self.max_turns {
            let start = history.len() - self.max_turns;
            history.drain(..start);
        }
        let mut state = self.lock();
        state.history = history;
        state.historical_summary = summary;
    }

    /// Get the current number of turns in history.
    pub fn turn_count(&self) -> i32 {
        self.lock().history.len() as i32
    }

    /// Get the last N turns as a snapshot (for platform UI display).
    pub fn recent_turns(&self, n: i32) -> Vec<ConversationTurn> {
        let state = self.lock();
        let len = state.history.len();
        let start = if len as i32 > n { len - n as usize } else { 0 };
        state.history[start..].to_vec()
    }

    /// Classify a question into a category.
    pub fn classify(&self, text: &str) -> QuestionCategory {
        classify_question(text)
    }
}

impl Default for ContextManager {
    fn default() -> Self {
        Self::new()
    }
}

impl ContextManager {
    fn lock(&self) -> std::sync::MutexGuard<'_, ContextState> {
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn prune_history_if_needed(&self, state: &mut ContextState) {
        if state.history.len() > self.max_turns {
            let dropped_count = state.history.len() - self.max_turns;
            let dropped_turns: Vec<ConversationTurn> = state.history.drain(..dropped_count).collect();
            state.historical_summary = context_history::merge_history_summary(
                state.historical_summary.clone(),
                &dropped_turns,
            );
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Turn ingestion / dedup
// ─────────────────────────────────────────────

enum TurnIngestDecision {
    Append,
    Replace(usize, ConversationTurn),
    Drop,
}

fn resolve_incoming_turn(
    history: &[ConversationTurn],
    turn: &ConversationTurn,
) -> TurnIngestDecision {
    if !is_human_speaker(turn.speaker) {
        return TurnIngestDecision::Append;
    }

    let found = history
        .iter()
        .enumerate()
        .rev()
        .find(|(_, existing)| is_cross_speaker_duplicate(existing, turn));

    let (index, existing) = match found {
        Some((i, e)) => (i, e.clone()),
        None => return TurnIngestDecision::Append,
    };

    if existing.speaker == SpeakerLabel::Interviewer && turn.speaker == SpeakerLabel::Candidate {
        return TurnIngestDecision::Drop;
    }

    if existing.speaker == SpeakerLabel::Candidate && turn.speaker == SpeakerLabel::Interviewer {
        return TurnIngestDecision::Replace(index, merged_interviewer_turn(&existing, turn));
    }

    TurnIngestDecision::Append
}

fn is_human_speaker(speaker: SpeakerLabel) -> bool {
    matches!(speaker, SpeakerLabel::Candidate | SpeakerLabel::Interviewer)
}

/// Is this pair one utterance captured twice (mic + system audio), rather than
/// two people who happened to say similar things?
///
/// Word overlap alone cannot tell those apart. It is a set intersection, so it
/// sees neither negation nor word order, and it scored "I don't think we should
/// delay the launch" against "I think we should delay the launch" at 0.78 —
/// high enough to delete the speaker's actual disagreement before the model
/// ever saw it. Overlap is now necessary but not sufficient: a pair must also
/// clear three guards, each covering a way two turns share vocabulary while
/// meaning different things.
fn is_cross_speaker_duplicate(existing: &ConversationTurn, turn: &ConversationTurn) -> bool {
    if !is_human_speaker(existing.speaker) || existing.speaker == turn.speaker {
        return false;
    }
    let gap_ms = (existing.timestamp_ms - turn.timestamp_ms).abs();
    if gap_ms > CROSS_SPEAKER_DEDUP_WINDOW_MS {
        return false;
    }

    let overlaps = text_similarity(&existing.text, &turn.text) >= CROSS_SPEAKER_SIMILARITY_THRESHOLD
        || has_one_sided_containment(&existing.text, &turn.text);
    if !overlaps {
        return false;
    }

    // A disagreement is the most important thing in the meeting to keep.
    if polarity_differs(&existing.text, &turn.text) {
        return false;
    }

    // A figure the first turn did not have means the speaker added information,
    // whatever else they repeated.
    if adds_new_figure(&existing.text, &turn.text) {
        return false;
    }

    // "…delay the launch" and "…delay the launch too" differ by exactly the word
    // that makes the second one agreement rather than an echo. Concurrence
    // markers are the cheapest reliable tell that a speaker is responding to the
    // first turn rather than being a second transcription of it. A generic
    // new-vocabulary threshold cannot serve here: real bleed regularly adds
    // words, because one engine hears "Can you explain…" where the other caught
    // only "Explain…".
    if adds_concurrence_marker(&existing.text, &turn.text) {
        return false;
    }

    // The same audio transcribed twice comes back in the same order; a reply
    // that reuses the words in a different order is a new sentence.
    if sequence_similarity(&existing.text, &turn.text) < CROSS_SPEAKER_SEQUENCE_THRESHOLD {
        return false;
    }

    // Two people saying "yeah, exactly" in the same breath is real bleed. Saying
    // it seconds apart is two people agreeing, and must be kept.
    if word_count(&turn.text) < SHORT_TURN_TOKEN_COUNT {
        return gap_ms <= SHORT_TURN_DEDUP_WINDOW_MS;
    }
    true
}

fn word_count(text: &str) -> usize {
    normalized_token_sequence(text).len()
}

fn has_one_sided_containment(lhs: &str, rhs: &str) -> bool {
    let left = normalized_tokens(lhs);
    let right = normalized_tokens(rhs);
    let (shorter, longer) = if left.len() <= right.len() {
        (left, right)
    } else {
        (right, left)
    };
    if shorter.len() < 3 {
        return false;
    }
    shorter.intersection(&longer).count() as f64 / shorter.len() as f64
        >= CROSS_SPEAKER_CONTAINMENT_THRESHOLD
}

fn polarity_differs(lhs: &str, rhs: &str) -> bool {
    negations_in(lhs) != negations_in(rhs)
}

fn negations_in(text: &str) -> HashSet<String> {
    // Apostrophes must go before splitting, or "don't" tokenizes to "don" + "t"
    // and every contracted negation — the common way people disagree out loud —
    // slips past the guard.
    let flattened: String = text
        .chars()
        .filter(|c| !matches!(c, '\'' | '\u{2019}' | '\u{02BC}'))
        .collect();
    flattened
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|token| NEGATION_TOKENS.contains(token))
        .map(str::to_string)
        .collect()
}

/// Words a speaker adds when agreeing with what was just said. Their presence
/// in the second turn but not the first means someone is responding, not being
/// transcribed twice.
const CONCURRENCE_MARKERS: [&str; 8] = [
    "too", "also", "likewise", "agreed", "same", "seconded", "ditto", "similarly",
];

fn adds_concurrence_marker(existing: &str, incoming: &str) -> bool {
    let known = normalized_tokens(existing);
    normalized_tokens(incoming)
        .iter()
        .any(|token| CONCURRENCE_MARKERS.contains(&token.as_str()) && !known.contains(token))
}

fn adds_new_figure(existing: &str, incoming: &str) -> bool {
    let known = figure_tokens(existing);
    figure_tokens(incoming).difference(&known).count() > 0
}

fn figure_tokens(text: &str) -> HashSet<String> {
    normalized_tokens(text)
        .into_iter()
        .filter(|token| token.chars().any(|c| c.is_ascii_digit()))
        .collect()
}

/// Longest-common-subsequence ratio over the token *sequence*, which unlike a
/// set intersection is sensitive to order.
fn sequence_similarity(lhs: &str, rhs: &str) -> f64 {
    let left = normalized_token_sequence(lhs);
    let right = normalized_token_sequence(rhs);
    if left.is_empty() || right.is_empty() {
        return 0.0;
    }

    let mut previous = vec![0usize; right.len() + 1];
    let mut current = vec![0usize; right.len() + 1];
    for l in 1..=left.len() {
        for r in 1..=right.len() {
            current[r] = if left[l - 1] == right[r - 1] {
                previous[r - 1] + 1
            } else {
                previous[r].max(current[r - 1])
            };
        }
        std::mem::swap(&mut previous, &mut current);
    }
    previous[right.len()] as f64 / left.len().max(right.len()) as f64
}

fn normalized_token_sequence(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .collect()
}

/// Re-attribute a candidate turn to the interviewer, keeping the longer text
/// and the higher confidence.
fn merged_interviewer_turn(
    existing: &ConversationTurn,
    turn: &ConversationTurn,
) -> ConversationTurn {
    let chosen_text = if turn.text.chars().count() >= existing.text.chars().count() {
        turn.text.clone()
    } else {
        existing.text.clone()
    };
    ConversationTurn {
        id: existing.id.clone(),
        speaker: SpeakerLabel::Interviewer,
        text: chosen_text,
        timestamp_ms: turn.timestamp_ms,
        confidence: existing.confidence.max(turn.confidence),
        detected_language: turn.detected_language.clone(),
        question_category: turn.question_category,
        utterance_intent: turn.utterance_intent,
    }
}

fn text_similarity(lhs: &str, rhs: &str) -> f64 {
    let left = normalized_tokens(lhs);
    let right = normalized_tokens(rhs);
    if left.is_empty() && right.is_empty() {
        return 0.0;
    }
    let intersection = left.intersection(&right).count();
    let union = left.union(&right).count();
    if union == 0 {
        return 0.0;
    }
    intersection as f64 / union as f64
}

fn normalized_tokens(text: &str) -> HashSet<String> {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .collect()
}

/// Swift `clampProfileText`: split on newlines, trim each, drop empties, join
/// with a single space, then truncate by char index + "...".
fn clamp_profile_text(text: &str, limit: usize) -> String {
    let flattened = text
        .split('\n')
        .map(|line| line.trim())
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join(" ");

    if flattened.chars().count() <= limit {
        return flattened;
    }
    let truncated: String = flattened.chars().take(limit).collect();
    format!("{}...", truncated.trim_end())
}

// ─────────────────────────────────────────────
// MARK: - System Prompt Builder
// ─────────────────────────────────────────────

/// Build the system prompt based on user profile settings. Reproduces the Swift
/// `buildSystemPrompt()` byte-for-byte (main, non-lite path).
pub fn build_system_prompt(profile: &UserProfile) -> String {
    context_system::build_system_prompt(profile)
}

#[cfg(test)]
mod tests;
