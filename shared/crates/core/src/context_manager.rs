use crate::config::AppConfig;
use crate::models::{
    ConversationTurn, MeetingType, QuestionCategory, SpeakerLabel, UserProfile, UtteranceIntent,
};
use crate::question_classifier::classify_question;
use crate::turn_admission;

use std::sync::Mutex;

pub(crate) use context_system::language_name;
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
    evidence: crate::conversation_evidence::ConversationEvidence,
}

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
                evidence: Default::default(),
            }),
            max_turns: AppConfig::MAX_HISTORY_TURNS,
        }
    }

    /// Add a new turn to the conversation history.
    pub fn add_turn(&self, turn: ConversationTurn) {
        let mut state = self.lock();

        let stored = match resolve_incoming_turn(&state.history, &turn) {
            TurnIngestDecision::Append => {
                state.history.push(turn.clone());
                turn.clone()
            }
            TurnIngestDecision::Replace(index, replacement) => {
                let replaced_id = state.history[index].id.clone();
                state.evidence.remove(&replaced_id);
                state.history[index] = replacement.clone();
                replacement
            }
            TurnIngestDecision::Drop => return,
        };

        if turn.confidence > 0.7 {
            state.detected_language = turn.detected_language.clone();
        }
        state.evidence.observe(&stored);
        self.prune_history_if_needed(&mut state);
    }

    /// Clear all conversation history (new session).
    pub fn clear_history(&self) {
        let mut state = self.lock();
        state.history.clear();
        state.historical_summary = None;
        state.evidence.clear();
    }

    /// Record admitted human evidence before the platform prunes display history.
    pub fn observe_turn(&self, turn: ConversationTurn) {
        self.lock().evidence.observe(&turn);
    }

    pub fn remove_evidence(&self, id: String) {
        self.lock().evidence.remove(&id);
    }

    pub fn conversation_snapshot(
        &self,
        turn: ConversationTurn,
        budget: u32,
    ) -> crate::conversation_evidence::ConversationSnapshot {
        self.lock().evidence.snapshot(&turn, budget.min(8_000))
    }

    pub fn snapshot_is_current(
        &self,
        turn: ConversationTurn,
        snapshot: crate::conversation_evidence::ConversationSnapshot,
    ) -> bool {
        self.lock().evidence.is_current(&turn, &snapshot)
    }

    pub fn evidence_key(&self, excluding_id: String) -> String {
        self.lock().evidence.context_key(&excluding_id)
    }

    pub fn complete_request(&self, turn: ConversationTurn) {
        self.lock().evidence.complete(&turn);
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
        self.build_prompt_for_turn_with_references(
            turn,
            profile,
            pinned_turns,
            screen_context,
            None,
            None,
        )
    }

    /// The text this turn searches the reference documents with — what the
    /// platform embeds for `reference_query_vector`.
    pub fn reference_query_for_turn(&self, turn: ConversationTurn) -> String {
        let state = self.lock();
        context_user_prompt::reference_query(&state, &turn)
    }

    /// Scope-aware reference query shared by both desktop adapters.
    pub fn reference_query_for_profile(&self, turn: ConversationTurn, profile: &UserProfile) -> String {
        if profile.current_question_only() { turn.text.clone() } else { self.reference_query_for_turn(turn) }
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
            turn.clone(),
            profile.clone(),
            "en".to_string(),
        );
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

    /// Build a focused control with the same evidence selection as a normal answer.
    pub fn build_focused_answer(
        &self,
        input: crate::focused_answer::FocusedAnswerInput,
        context: crate::focused_answer::FocusedAnswerContext,
    ) -> crate::focused_answer::FocusedAnswerPlan {
        let crate::focused_answer::FocusedAnswerContext { pinned_turns, screen_context, references, reference_query_vector, has_image } = context;
        let mut state = self.lock();
        let current_only = input.profile.current_question_only();
        let query = if current_only { input.turn.text.clone() } else { context_user_prompt::reference_query(&state, &input.turn) };
        let reference_text = references.as_ref().map(|library| library.prompt_section(
            &query, if current_only { None } else { reference_query_vector.as_deref() }, context_user_prompt::escape_prompt_data)).unwrap_or_default();
        let mut sources = vec![input.turn.clone()];
        if !current_only {
            sources.extend(state.evidence.snapshot(&input.turn, 4_000).turns);
            sources.extend(state.history.clone());
            sources.extend(pinned_turns.clone());
        }
        let human_sources: Vec<_> = sources.iter().filter(|turn|
            matches!(turn.speaker, SpeakerLabel::Candidate | SpeakerLabel::Interviewer))
            .map(|turn| turn.text.clone()).collect();
        let fact_context = [human_sources.join("\n"), screen_context.clone(), reference_text, input.note.clone()].join("\n");
        let prompt = context_user_prompt::build_user_prompt(context_user_prompt::UserPromptRequest {
            state: &mut state, turn: &input.turn, profile: &input.profile, policy: None,
            pinned_turns: &pinned_turns, screen_context: &screen_context,
            references: references.as_deref(), reference_query_vector: reference_query_vector.as_deref(),
        });
        crate::focused_answer::build_plan(input, crate::focused_answer::FocusedEvidence { prompt, human_sources, facts: fact_context, has_image })
    }

    /// Replace the prompt-history snapshot directly from the platform's already
    /// deduped + pruned history and its computed summary. No dedup/prune/
    /// summarize is re-run here — the platform stays the source of truth for
    /// history management, so prompt output exactly matches the platform inputs.
    pub fn set_history_snapshot(
        &self,
        mut history: Vec<ConversationTurn>,
        summary: Option<String>,
    ) {
        let mut state = self.lock();
        for turn in &history {
            state.evidence.observe(turn);
        }
        // The platform normally supplies an already-pruned history, but this
        // public FFI boundary must enforce the same hard cap as `add_turn`.
        // Keep the newest turns because they carry the active conversation.
        if history.len() > self.max_turns {
            let start = history.len() - self.max_turns;
            history.drain(..start);
        }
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
            let dropped_turns: Vec<ConversationTurn> =
                state.history.drain(..dropped_count).collect();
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

/// One utterance captured twice, by the mic and by system audio. The
/// predicate is shared with the platforms' turn admission.
fn is_cross_speaker_duplicate(existing: &ConversationTurn, turn: &ConversationTurn) -> bool {
    is_human_speaker(existing.speaker)
        && existing.speaker != turn.speaker
        && (existing.timestamp_ms - turn.timestamp_ms).abs() as f64 / 1_000.0
            <= turn_admission::CROSS_SPEAKER_DEDUP_WINDOW_S
        && turn_admission::is_mic_bleed(
            &existing.text,
            existing.timestamp_ms as f64 / 1_000.0,
            &turn.text,
            turn.timestamp_ms as f64 / 1_000.0,
        )
}

/// Re-attribute a candidate turn to the interviewer, keeping the longer text,
/// the earlier time and the higher confidence.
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
        timestamp_ms: existing.timestamp_ms.min(turn.timestamp_ms),
        confidence: existing.confidence.max(turn.confidence),
        detected_language: turn.detected_language.clone(),
        question_category: turn.question_category,
        utterance_intent: turn.utterance_intent,
    }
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
