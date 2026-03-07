use crate::config::AppConfig;
use crate::models::{ConversationTurn, QuestionCategory, SpeakerLabel, UserProfile};
use crate::question_classifier::classify_question;

use std::sync::Mutex;

// ─────────────────────────────────────────────
// MARK: - ContextManager
// ─────────────────────────────────────────────

/// Manages conversation history and builds context-aware prompts for Gemini.
/// Uses `Mutex<Vec>` for interior mutability — UniFFI requires `&self`.
#[derive(uniffi::Object)]
pub struct ContextManager {
    history: Mutex<Vec<ConversationTurn>>,
    max_context_tokens: i32,
    #[allow(dead_code)]
    max_history_turns: usize,
}

#[uniffi::export]
impl ContextManager {
    /// Create a new ContextManager with default configuration.
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self {
            history: Mutex::new(Vec::new()),
            max_context_tokens: AppConfig::MAX_CONTEXT_TOKENS,
            max_history_turns: AppConfig::MAX_HISTORY_TURNS,
        }
    }

    /// Add a conversation turn to the history.
    pub fn add_turn(&self, turn: ConversationTurn) {
        let mut history = self.history.lock().expect("history lock poisoned");
        history.push(turn);
        // Trim to max history turns
        let max = self.max_history_turns;
        if history.len() > max {
            let excess = history.len() - max;
            history.drain(..excess);
        }
    }

    /// Build a complete prompt including system instructions, conversation
    /// history, and the current question.
    pub fn build_prompt(&self, question: &str, profile: &UserProfile) -> String {
        let system_prompt = build_system_prompt(profile);
        let history_text = self.format_history();
        let category = classify_question(question);

        let mut prompt = system_prompt;

        if !history_text.is_empty() {
            prompt.push_str("\n\n--- Conversation So Far ---\n");
            prompt.push_str(&history_text);
        }

        prompt.push_str(&format!("\n\n--- Current Question ({}) ---\n", category.display_name()));
        prompt.push_str(&format!("Interviewer: {}\n", question));
        prompt.push_str("\nProvide your answer:");

        prompt
    }

    /// Classify a question into a category.
    pub fn classify(&self, text: &str) -> QuestionCategory {
        classify_question(text)
    }

    /// Get the current number of turns in history.
    pub fn turn_count(&self) -> i32 {
        self.history.lock().expect("history lock poisoned").len() as i32
    }

    /// Clear all conversation history (new session).
    pub fn clear_history(&self) {
        self.history.lock().expect("history lock poisoned").clear();
    }

    /// Get the last N turns as a snapshot (for platform UI display).
    pub fn recent_turns(&self, n: i32) -> Vec<ConversationTurn> {
        let history = self.history.lock().expect("history lock poisoned");
        let start = if history.len() as i32 > n { history.len() - n as usize } else { 0 };
        history[start..].to_vec()
    }

    /// Get a summary of the conversation history for when it gets too long.
    pub fn summarize_history(&self) -> String {
        let history = self.history.lock().expect("history lock poisoned");
        if history.is_empty() {
            return String::new();
        }

        let total_turns = history.len();
        let interviewer_turns = history
            .iter()
            .filter(|t| matches!(t.speaker, SpeakerLabel::Interviewer))
            .count();
        let candidate_turns = history
            .iter()
            .filter(|t| matches!(t.speaker, SpeakerLabel::Candidate))
            .count();
        let topics = extract_topics_from(&history);

        format!(
            "Conversation summary: {} total turns ({} interviewer, {} candidate). Topics covered: {}",
            total_turns, interviewer_turns, candidate_turns, topics
        )
    }
}

impl ContextManager {
    /// Format the conversation history for inclusion in a prompt.
    fn format_history(&self) -> String {
        let history = self.history.lock().expect("history lock poisoned");
        let mut token_budget = self.max_context_tokens;
        let mut lines = Vec::new();

        // Build from most recent turns, respecting token budget
        for turn in history.iter().rev() {
            if !turn.is_usable() {
                continue;
            }
            let line = turn.prompt_representation();
            let tokens = turn.estimated_tokens() as i32;
            if token_budget - tokens < 0 {
                break;
            }
            token_budget -= tokens;
            lines.push(line);
        }

        lines.reverse();
        lines.join("\n")
    }
}

/// Extract topic keywords from the conversation for the summary.
fn extract_topics_from(history: &[ConversationTurn]) -> String {
    let mut categories = std::collections::HashSet::new();
    for turn in history {
        if matches!(turn.speaker, SpeakerLabel::Interviewer) {
            let cat = classify_question(&turn.text);
            if !matches!(cat, QuestionCategory::Unknown) {
                categories.insert(cat.display_name());
            }
        }
    }

    if categories.is_empty() {
        "general interview topics".to_string()
    } else {
        categories.into_iter().collect::<Vec<_>>().join(", ")
    }
}


// ─────────────────────────────────────────────
// MARK: - System Prompt Builder
// ─────────────────────────────────────────────

/// Build the system prompt based on user profile settings.
pub fn build_system_prompt(profile: &UserProfile) -> String {
    let tone_instruction = match profile.tone {
        crate::models::ResponseTone::Formal => "Use a formal, professional tone.",
        crate::models::ResponseTone::Casual => "Use a friendly, conversational tone.",
        crate::models::ResponseTone::Technical => "Use highly technical language with precise terminology.",
        crate::models::ResponseTone::Executive => "Use strategic, executive-level language.",
        crate::models::ResponseTone::Balanced => "Use a balanced, professional yet approachable tone.",
    };

    let length_instruction = match profile.length {
        crate::models::ResponseLength::Concise => "Keep answers concise: 2-3 sentences maximum.",
        crate::models::ResponseLength::Detailed => "Provide detailed answers: 3-5 sentences with supporting evidence.",
        crate::models::ResponseLength::Comprehensive => "Give comprehensive answers with examples, evidence, and structure.",
    };

    let format_instruction = if profile.use_bullet_points {
        "Use bullet points for structured responses when appropriate."
    } else {
        "Use paragraph format rather than bullet points."
    };

    let language_instruction = if profile.simple_language {
        "Use simple, clear language avoiding jargon."
    } else {
        "Use industry-appropriate vocabulary."
    };

    let mut prompt = format!(
        "You are an expert {} interview coach helping a {} {} in the {} industry.\n\
         {}\n{}\n{}\n{}\n\
         Format: [Direct answer] → [Supporting evidence/STAR story] → [Conclusion]\n\
         Answer as if you ARE the candidate — speak in first person.",
        profile.meeting_type.display_name().to_lowercase(),
        profile.experience_level,
        profile.role,
        profile.industry,
        tone_instruction,
        length_instruction,
        format_instruction,
        language_instruction,
    );

    if !profile.company_name.is_empty() {
        prompt.push_str(&format!("\nCompany: {}", profile.company_name));
    }
    if !profile.job_description.is_empty() {
        prompt.push_str(&format!("\nJob Description: {}", profile.job_description));
    }
    if !profile.extra_context.is_empty() {
        prompt.push_str(&format!("\nAdditional Context: {}", profile.extra_context));
    }

    prompt
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_system_prompt_contains_profile_info() {
        let profile = UserProfile::default();
        let prompt = build_system_prompt(&profile);
        assert!(prompt.contains("Software Engineer"));
        assert!(prompt.contains("Tech"));
        assert!(prompt.contains("Mid-Level"));
    }

    #[test]
    fn test_system_prompt_includes_company() {
        let mut profile = UserProfile::default();
        profile.company_name = "Google".to_string();
        let prompt = build_system_prompt(&profile);
        assert!(prompt.contains("Company: Google"));
    }
}
